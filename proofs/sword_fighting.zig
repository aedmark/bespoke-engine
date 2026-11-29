const std = @import("std");
const ListWriter = @import("bespoke").ListWriter;
const bespoke = @import("bespoke");
const golden = @import("golden_digest.zig");
const art = @import("art.zig");

/// Keys this proof binds through its theme (P32-02c); the engine returns them as
/// `UserAction.custom`.
const SwordKey = enum(u16) { duel_pike, duel_vell, talk_barkeep, wait_50, duel_gannet, duel_dory };

const sword_theme = art.with_keys(&.{
    .{ .key = bespoke.display.renderer.c.SDLK_d, .action = @intFromEnum(SwordKey.duel_pike), .sfx = art.sfx(.sword_clash) },
    .{ .key = bespoke.display.renderer.c.SDLK_c, .action = @intFromEnum(SwordKey.duel_vell), .sfx = art.sfx(.sword_clash) },
    .{ .key = bespoke.display.renderer.c.SDLK_t, .action = @intFromEnum(SwordKey.talk_barkeep) },
    .{ .key = bespoke.display.renderer.c.SDLK_w, .action = @intFromEnum(SwordKey.wait_50) },
    .{ .key = bespoke.display.renderer.c.SDLK_g, .action = @intFromEnum(SwordKey.duel_gannet), .sfx = art.sfx(.sword_clash) },
    .{ .key = bespoke.display.renderer.c.SDLK_h, .action = @intFromEnum(SwordKey.duel_dory), .sfx = art.sfx(.sword_clash) },
});

/// The Brackwater Barbs script: a fencing duel of barbs and comebacks, and a barkeep who
/// tires of repeated questions (P35-02 replaced the borrowed duel with this original).
pub const SWORD_FIGHTING_SCRIPT = @embedFile("scripts/sword_fighting.bespoke");

const duel_mod = bespoke.duel;
const ANNOYED: usize = 0;
const FURIOUS: usize = 1;

/// Runs the Brackwater Barbs duel and the barkeep's patience headlessly, with checks.
pub fn run_headless(allocator: std.mem.Allocator, writer: anytype) !void {
    try writer.print("===================================================================\n", .{});
    try writer.print("            BeSpoke Engine: Brackwater Barbs Scenario              \n", .{});
    try writer.print(" (Combinatorial Queries * Target Invariants * Repetition Fatigue) \n", .{});
    try writer.print("===================================================================\n\n", .{});

    var world = try bespoke.World.init(allocator, bespoke.world.DEFAULT_ARENA_SIZE);
    defer world.deinit();

    var spatial = bespoke.SpatialSystem.init(allocator);
    defer spatial.deinit();

    try writer.print("[Compiler] Lowering Brackwater stageplay script to bytecode...\n", .{});
    var compiled = try bespoke.compile_source(allocator, &world, &spatial, SWORD_FIGHTING_SCRIPT);
    defer compiled.deinit();

    if (compiled.duels.items.len != 1) return error.MissingSwordDuel;
    const duel_decl = &compiled.duels.items[0];
    var duel = try duel_mod.Duel.init(&world, duel_decl.config);
    var fatigue = try duel_mod.InquiryFatigue.init(&world, duel_decl.fatigue);
    const swagger_rel = try world.intern_relation("Swagger", .property);
    const path_chosen_rel = try world.intern_relation("PathChosen", .property);

    const tamsin = try world.intern_entity("Tamsin");
    const bosun_pike = try world.intern_entity("BosunPike");
    const old_gannet = try world.intern_entity("OldGannet");
    const vell = try world.intern_entity("Vell");
    const barkeep = try world.intern_entity("Barkeep");
    const citizen = try world.intern_entity("Citizen");
    _ = citizen;

    try duel_decl.apply_tiers(&duel);

    var timeline = bespoke.host.Timeline.init(allocator);
    defer timeline.deinit();

    var vm = bespoke.VM.init(allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    // The script's top-level lines teach Vell every comeback; the console run walks a known
    // path, so it uses the fixed deal rather than a random one (D-082).
    // The proof deals by its own rules, so the engine's tick never deals (D-226); marked
    // before the opening lines run, since they run in ticks.
    try bespoke.bout.mark_dealt(&world, duel_decl);
    try bespoke.host.run_initial_statements(&world, &vm, &compiled);
    try fixed_knowledge(&duel, bosun_pike, old_gannet);

    // Snapshot 0: Baseline state
    try timeline.record(&world);

    // -------------------------------------------------------------------------
    // Step 1: Epistemological Zero Baseline: a lost round teaches only the barb
    // -------------------------------------------------------------------------
    try writer.print("[Step 1: Epistemological Zero Baseline]\n", .{});
    try writer.print("   -> Tamsin arrives in Brackwater with 0 known barbs and 0 mastered comebacks.\n", .{});

    const barb_1 = duel.challenge(0, 0);
    const reply_1 = duel.reply(0);
    const barb_5 = duel.challenge(4, 0);
    const reply_5 = duel.reply(4);

    var candidate_replies: [8]duel_mod.Candidate = undefined;
    var reply_count = duel.replies(&vm, tamsin, barb_1, &candidate_replies);

    try writer.print("   -> Bosun Pike blocks the Tidewalk and draws a rapier!\n", .{});
    try writer.print("   -> Pike throws Barb 1: \"{s}\"\n", .{duel.config.pairs[0].challenge});
    try writer.print("   -> Active Choices Available to Tamsin ({d}):\n", .{reply_count});
    for (candidate_replies[0..reply_count], 0..) |cand, i| {
        try writer.print("      [{d}] \"{s}\"\n", .{ i + 1, cand.text });
    }
    try std.testing.expectEqual(@as(usize, 1), reply_count);
    try std.testing.expectEqualStrings(duel.config.fallbacks[0], candidate_replies[0].text);

    // Tamsin knows no comeback, so the first fallback line is her only reply.
    try writer.print("   -> Tamsin stammers: \"{s}\"\n", .{candidate_replies[0].text});
    const round_step1 = try duel.resolve_round(bosun_pike, tamsin, barb_1, candidate_replies[0].entity);
    try std.testing.expect(!round_step1.parried);
    // The fumble count is a fact, and it picks her next fallback line (D-076).
    try std.testing.expectEqual(@as(u32, 1), duel.fumbles(tamsin));
    const next_fallback = duel.config.fallbacks[duel.fumbles(tamsin) % duel.config.fallbacks.len];
    try writer.print("   -> DuelFumbles(Tamsin, 1): her next fallback line is \"{s}\"\n", .{next_fallback});
    // Pike presses on with his next barb; he does not answer his own (D-078).
    const pike_next = duel.next_challenge(barb_1, bosun_pike);
    try writer.print("   -> Pike presses on: \"{s}\"\n", .{duel.challenge_text(pike_next).?});
    try writer.print("   -> Relational Learning: HeardBarb(Tamsin, 1); no comeback learned from a lost round.\n\n", .{});

    try std.testing.expect(world.has_fact(tamsin, duel.heard_rel, barb_1.to_int()));
    try std.testing.expect(!world.has_fact(tamsin, duel.mastered_rel, null));

    // -------------------------------------------------------------------------
    // Step 2: Initiative: throwing heard barbs teaches the comebacks heard back
    // -------------------------------------------------------------------------
    try writer.print("[Step 2: Offensive Initiative with Learned Barbs]\n", .{});
    var candidate_barbs: [8]duel_mod.Candidate = undefined;
    const barb_count = duel.challenges(&vm, tamsin, old_gannet, &candidate_barbs);

    try writer.print("   -> Tamsin confronts Old Gannet!\n", .{});
    try writer.print("   -> Available Offensive Barbs for Tamsin ({d}):\n", .{barb_count});
    for (candidate_barbs[0..barb_count], 0..) |cand, i| {
        try writer.print("      [{d}] \"{s}\"\n", .{ i + 1, cand.text });
    }
    try std.testing.expectEqual(@as(usize, 1), barb_count);
    try std.testing.expectEqualStrings(duel.config.pairs[0].challenge, candidate_barbs[0].text);

    // Gannet knows Comeback 1 (the script says so); answering teaches it to Tamsin.
    try writer.print("   -> Tamsin throws Barb 1: \"{s}\"\n", .{duel.config.pairs[0].challenge});
    const gannet_answer = duel.answer(old_gannet, barb_1);
    try std.testing.expectEqual(reply_1, gannet_answer);
    const round_gannet = try duel.resolve_round(tamsin, old_gannet, barb_1, gannet_answer);
    try std.testing.expect(round_gannet.parried);
    try writer.print("   -> Gannet parries: \"{s}\"\n", .{duel.config.pairs[0].reply});
    try std.testing.expect(world.has_fact(tamsin, duel.mastered_rel, reply_1.to_int()));
    try writer.print("   -> Tamsin heard it: MasteredComeback(Tamsin, 1)\n", .{});

    // Gannet takes the initiative with Barb 5, which Tamsin cannot answer yet.
    try writer.print("   -> Gannet attacks with Barb 5: \"{s}\"\n", .{duel.config.pairs[4].challenge});
    _ = try duel.resolve_round(old_gannet, tamsin, barb_5, .none);
    try std.testing.expect(world.has_fact(tamsin, duel.heard_rel, barb_5.to_int()));
    try std.testing.expect(!world.has_fact(tamsin, duel.mastered_rel, reply_5.to_int()));

    // She tries Barb 5 on Bosun Pike, who knows Comebacks 1 to 8.
    try writer.print("   -> Later, Tamsin throws Barb 5 at Bosun Pike.\n", .{});
    const pike_answer = duel.answer(bosun_pike, barb_5);
    _ = try duel.resolve_round(tamsin, bosun_pike, barb_5, pike_answer);
    try std.testing.expect(world.has_fact(tamsin, duel.mastered_rel, reply_5.to_int()));
    try writer.print("   -> Pike parries: \"{s}\"\n", .{duel.config.pairs[4].reply});
    try writer.print("   -> Tamsin commits Comeback 5 to memory!\n\n", .{});

    // -------------------------------------------------------------------------
    // Step 3: Dynamic Relational Counter-Strike & Advantage Progression
    // -------------------------------------------------------------------------
    try writer.print("[Step 3: Relational Query Pruning & Duel Victory]\n", .{});
    try writer.print("   -> Bosun Pike challenges Tamsin again!\n", .{});
    try writer.print("   -> Pike throws Barb 1: \"{s}\"\n", .{duel.config.pairs[0].challenge});

    reply_count = duel.replies(&vm, tamsin, barb_1, &candidate_replies);
    try writer.print("   -> Tamsin's Mastered Comebacks ({d}):\n", .{reply_count});
    var correct_choice_idx: ?usize = null;
    for (candidate_replies[0..reply_count], 0..) |cand, i| {
        try writer.print("      [{d}] \"{s}\" (Counters Barb? {s})\n", .{
            i + 1,
            cand.text,
            if (cand.counters) "YES!" else "no",
        });
        if (cand.counters) correct_choice_idx = i;
    }
    try std.testing.expect(reply_count >= 2);
    try std.testing.expect(correct_choice_idx != null);

    const chosen = candidate_replies[correct_choice_idx.?];
    try writer.print("   -> Tamsin parries with Choice {d}: \"{s}\"\n", .{ correct_choice_idx.? + 1, chosen.text });
    const round_step3 = try duel.resolve_round(bosun_pike, tamsin, barb_1, chosen.entity);
    try std.testing.expect(round_step3.parried);

    // Score advantage to 3 to win duel
    try world.remember(tamsin, duel.advantage_rel, 3, 0);
    try world.remember(tamsin, duel.wins_rel, 1, 0);
    try world.remember(tamsin, swagger_rel, 2, 0);

    try writer.print("   -> Clang! Pike's rapier skids across the cobbles! Tamsin wins the duel!\n", .{});
    try writer.print("   -> Facts asserted: Advantage(Tamsin, 3), DuelsWon(Tamsin, 1), Swagger(Tamsin, 2)\n\n", .{});

    // -------------------------------------------------------------------------
    // Step 4: Mistress Vell & the Tier Invariant
    // -------------------------------------------------------------------------
    try writer.print("[Step 4: Mistress Vell & Tier Invariant Verification]\n", .{});
    try writer.print("   -> Tamsin climbs the lighthouse steps to Mistress Vell's fencing yard.\n", .{});

    // Vell throws her own variant of Barb 5.
    const vell_barb = duel.challenge(4, 1);
    const vell_barb_text = duel.config.pairs[4].variants[0];
    try writer.print("   -> Vell sneers: \"{s}\"\n", .{vell_barb_text});

    reply_count = duel.replies(&vm, tamsin, vell_barb, &candidate_replies);
    try writer.print("   -> Relational Query maps Vell's variant to base Barb 5:\n", .{});
    for (candidate_replies[0..reply_count], 0..) |cand, i| {
        try writer.print("      [{d}] \"{s}\" (Counters Vell? {s})\n", .{
            i + 1,
            cand.text,
            if (cand.counters) "YES!" else "no",
        });
    }
    try std.testing.expect(duel.counters(reply_5, vell_barb));

    // Tamsin parries Vell's variant with the same comeback.
    const round_vell = try duel.resolve_round(vell, tamsin, vell_barb, reply_5);
    try std.testing.expect(round_vell.parried);
    try writer.print("   -> Tamsin parries Vell: \"{s}\"\n", .{duel.config.pairs[4].reply});
    try writer.print("   -> Vell lowers her blade: \"A tongue as quick as your wrist!\"\n", .{});

    // Tier invariant: Tamsin has heard Vell's variant (the round above taught it), but a
    // master's barb is offered only against an opponent of that tier, so not against Pike.
    try std.testing.expect(world.has_fact(tamsin, duel.heard_rel, vell_barb.to_int()));

    var pike_barbs: [8]duel_mod.Candidate = undefined;
    const pike_barb_count = duel.challenges(&vm, tamsin, bosun_pike, &pike_barbs);
    try std.testing.expectEqual(@as(usize, 2), pike_barb_count);

    try writer.print("\n   [Tier Invariant Check]\n", .{});
    try writer.print("   -> Tamsin tries Vell's master barb against Bosun Pike:\n", .{});
    var saw_vell_barb = false;
    for (pike_barbs[0..pike_barb_count]) |cand| {
        if (cand.entity == vell_barb) saw_vell_barb = true;
    }
    try std.testing.expect(!saw_vell_barb);
    try writer.print("   -> Engine Pruning Verified: the master barb is filtered out against a tier 0 opponent.\n\n", .{});

    // -------------------------------------------------------------------------
    // Step 5: Organic Conversational Repetition Fatigue
    // -------------------------------------------------------------------------
    try writer.print("[Step 5: Organic Conversational Repetition Fatigue with the Barkeep]\n", .{});
    // Inquiry 1: Welcoming
    const mood1 = try fatigue.record(tamsin, barkeep);
    try writer.print("   -> [Inquiry 1] Tamsin: \"Tell me about Harbourmaster Odell.\"\n", .{});
    try writer.print("      Barkeep Mood: {s}\n", .{fatigue.label(mood1)});
    try writer.print("      Barkeep: \"Odell? Counts every barrel twice and trusts nobody once.\"\n", .{});
    try std.testing.expectEqual(@as(?usize, null), mood1);
    try std.testing.expect(!world.has_fact(barkeep, fatigue.stage_rels[ANNOYED], null));

    // Inquiry 2: Annoyed (expires after 100 ticks)
    const mood2 = try fatigue.record(tamsin, barkeep);
    try writer.print("   -> [Inquiry 2] Tamsin: \"Tell me more about Harbourmaster Odell.\"\n", .{});
    try writer.print("      Barkeep Mood: {s} (AnnoyedWith asserted for 100 ticks)\n", .{fatigue.label(mood2)});
    try writer.print("      Barkeep: \"I've told you already. His office is above the customs shed.\"\n", .{});
    try std.testing.expectEqual(@as(?usize, ANNOYED), mood2);
    try std.testing.expect(world.has_fact(barkeep, fatigue.stage_rels[ANNOYED], tamsin.to_int()));

    // Inquiry 3: Furious (expires after 250 ticks)
    const mood3 = try fatigue.record(tamsin, barkeep);
    try writer.print("   -> [Inquiry 3] Tamsin: \"About Harbourmaster Odell...\"\n", .{});
    try writer.print("      Barkeep Mood: {s} (FuriousWith asserted for 250 ticks)\n", .{fatigue.label(mood3)});
    try writer.print("      Barkeep: \"Ask me once more and you'll be drinking from the canal!\"\n", .{});
    try std.testing.expectEqual(@as(?usize, FURIOUS), mood3);
    try std.testing.expect(world.has_fact(barkeep, fatigue.stage_rels[FURIOUS], tamsin.to_int()));

    // Inquiry 4 while furious: NPC refuses to talk
    const mood4 = fatigue.mood(barkeep, tamsin);
    try writer.print("   -> [Inquiry 4 while Furious] The barkeep sets down a mug, hard, and turns away.\n", .{});
    try std.testing.expectEqual(@as(?usize, FURIOUS), mood4);

    // Save snapshot before temporal cool-off
    try timeline.record(&world);

    // -------------------------------------------------------------------------
    // Step 6: Temporal Mood Decay via Tick Expiration
    // -------------------------------------------------------------------------
    try writer.print("\n[Step 6: Temporal Mood Decay via Master Simulation Ticks]\n", .{});
    try writer.print("   -> Simulating 260 ticks on BeSpoke spine...\n", .{});
    var tick_i: usize = 0;
    while (tick_i < 260) : (tick_i += 1) {
        _ = try bespoke.host.tick(&vm, &compiled);
    }

    try writer.print("   -> Current Tick: {d}\n", .{world.current_tick});
    const mood_after_wait = fatigue.mood(barkeep, tamsin);
    try writer.print("   -> Barkeep Mood after 260 ticks: {s}\n", .{fatigue.label(mood_after_wait)});
    try std.testing.expectEqual(@as(?usize, null), mood_after_wait);
    try std.testing.expect(!world.has_fact(barkeep, fatigue.stage_rels[FURIOUS], tamsin.to_int()));
    try std.testing.expect(!world.has_fact(barkeep, fatigue.stage_rels[ANNOYED], tamsin.to_int()));
    try writer.print("   -> AnnoyedWith and FuriousWith reached their expiry ticks and left the world.\n", .{});
    try writer.print("   -> Barkeep: \"Back again? The cider's still cold.\"\n\n", .{});

    // -------------------------------------------------------------------------
    // Step 7: Tangled World State Dialogue & Time-Travel Rewind
    // -------------------------------------------------------------------------
    try writer.print("[Step 7: Tangled World State Dialogue & Time-Travel Rewind]\n", .{});

    // Three approaches: 1 = Wits, 2 = Fists, 3 = Teamwork.
    try world.remember(tamsin, path_chosen_rel, 1, 0); // Wits path
    try writer.print("   -> PathChosen(Tamsin, Wits) active.\n", .{});
    try writer.print("   -> Talking to a Brackwater citizen...\n", .{});

    const is_wits = (world.get_property(tamsin, path_chosen_rel) orelse 0) == 1;
    const swagger_lvl = world.get_property(tamsin, swagger_rel) orelse 0;

    if (is_wits and swagger_lvl >= 2) {
        try writer.print("   -> Unlocked Tangled Option: \"I won with my wits, and I matched Mistress Vell herself!\"\n", .{});
        try writer.print("   -> Citizen: \"Then you've earned this. The harbour's tide chart, with every sandbar marked!\"\n", .{});
        const chart_ent = try world.intern_entity("TideChart");
        const carries_rel = try world.intern_relation("Carries", .set);
        try world.remember(tamsin, carries_rel, chart_ent.to_int(), 0);
    }
    try std.testing.expect(world.has_fact(tamsin, try world.intern_relation("Carries", .set), null));

    // Time-Travel Rewind to Snapshot 0 (Epistemological zero state)
    try writer.print("\n   [Deterministic Time-Travel Rewind Verification]\n", .{});
    _ = try timeline.restore(&world, 0);

    try writer.print("   -> Restored Snapshot 0 (Tick {d}).\n", .{world.current_tick});
    try writer.print("   -> Tamsin HeardBarb Count: {s}\n", .{
        if (!world.has_fact(tamsin, duel.heard_rel, null)) "0 (Clean)" else "Leaked!",
    });
    try writer.print("   -> Tamsin MasteredComeback Count: {s}\n", .{
        if (!world.has_fact(tamsin, duel.mastered_rel, null)) "0 (Clean)" else "Leaked!",
    });
    try writer.print("   -> Tamsin DuelFumbles: {d}\n", .{duel.fumbles(tamsin)});
    try std.testing.expect(!world.has_fact(tamsin, duel.heard_rel, null));
    try std.testing.expect(!world.has_fact(tamsin, duel.mastered_rel, null));
    try std.testing.expectEqual(@as(u32, 0), duel.fumbles(tamsin));

    try writer.print("\n>>> ALL BRACKWATER BARBS DUEL & REPETITION TESTS PASSED! <<<\n", .{});
    try golden.final_facts(allocator, writer, &world);
}

/// One duel in progress, shared by the desktop window, the browser deck, and the tests. The
/// state is facts on the player (opponent, the barb in play, who attacks), so a rewind restores
/// the round with its generated choice set (D-046). Turns follow the round (D-078): whoever wins
/// a round attacks next. A fencing master (tier 1 or above) always attacks, because she knows
/// every comeback and a parried attack would only hand the lead back and forth.
/// The Tidewalk fencers, in key order: D, G, and H start their duels.
pub const FENCERS = [_][]const u8{ "BosunPike", "OldGannet", "DoryQuill" };

/// Where the cast starts, the desktop host and the browser deck alike: Tamsin mid-Tidewalk,
/// the fencers spread along it, Vell in her yard, the barkeep at his counter. `start_script`
/// alone would stand everyone on each scene's first mark.
pub const Start = struct { who: []const u8, scene: []const u8, mark: []const u8, speed: u32 };
pub const STARTS = [_]Start{
    .{ .who = "Tamsin", .scene = "Tidewalk", .mark = "TidewalkMid", .speed = 10 },
    .{ .who = "BosunPike", .scene = "Tidewalk", .mark = "TidewalkEast", .speed = 11 },
    .{ .who = "OldGannet", .scene = "Tidewalk", .mark = "TidewalkEast", .speed = 11 },
    .{ .who = "DoryQuill", .scene = "Tidewalk", .mark = "TidewalkWest", .speed = 11 },
    .{ .who = "Vell", .scene = "Fencing Yard", .mark = "YardCircle", .speed = 12 },
    .{ .who = "Barkeep", .scene = "Drowned Lantern", .mark = "CounterMark", .speed = 13 },
};

/// The doorways off the Tidewalk (D-100), the desktop window and the browser alike: a lane at
/// its east end to Vell's Fencing Yard, one at its west end to the Drowned Lantern, and each
/// room's door back.
pub const EXITS = [_]bespoke.host.Exit{
    .{ .scene = "Tidewalk", .mark = "ToFencingYard", .to_scene = "Fencing Yard", .to_mark = "YardGate", .add_at = .{ .x = 50, .y = 0 } },
    .{ .scene = "Fencing Yard", .mark = "YardGate", .to_scene = "Tidewalk", .to_mark = "ToFencingYard" },
    .{ .scene = "Tidewalk", .mark = "ToDrownedLantern", .to_scene = "Drowned Lantern", .to_mark = "LanternDoor", .add_at = .{ .x = -10, .y = 0 } },
    .{ .scene = "Drowned Lantern", .mark = "LanternDoor", .to_scene = "Tidewalk", .to_mark = "ToDrownedLantern" },
};

/// Puts the cast on their starting marks: registered before `start_script` on desktop, moved
/// after it in the browser, where the deck's script has already placed them.
pub fn place_cast(world: *bespoke.World, spatial: *bespoke.SpatialSystem, registered: bool) !void {
    try bespoke.host.add_exit_marks(world, spatial, &EXITS);
    for (STARTS) |start| {
        const scene = try world.intern_entity(start.scene);
        const wp = spatial.graph.find_waypoint_in_room(scene, start.mark) orelse return error.MissingMark;
        const who = try world.intern_entity(start.who);
        if (registered) {
            _ = try spatial.transition_actor(who, scene, wp);
        } else try spatial.register_entity(who, wp, start.speed);
    }
}

/// Deals the Tidewalk fencers' knowledge at random (D-082), now the engine's deal (D-226).
pub const deal_knowledge = bespoke.bout.deal_knowledge;

/// A fixed deal for the console run and the tests that walk a known path: Bosun Pike throws
/// and answers barbs 1 to 8, Old Gannet barb 1 and 9 to 15 (the split D-078 fixed in the
/// script before D-082 dealt it at random).
pub fn fixed_knowledge(duel: *duel_mod.Duel, pike: bespoke.EntityId, gannet: bespoke.EntityId) !void {
    for (0..duel.config.pairs.len) |p| {
        const fencer = if (p < 8) pike else gannet;
        try duel.hear(fencer, duel.challenge(p, 0));
        try duel.master(fencer, duel.reply(p));
    }
    try duel.hear(gannet, duel.challenge(0, 0));
    try duel.master(gannet, duel.reply(0));
}

/// The duel's turns are engine code since D-226 (`bespoke.bout`); the proof plays them.
pub const Bout = bespoke.bout.Bout;

fn start_bout(session: *bespoke.host.Session, vm: *bespoke.VM, bout: *Bout, foe: bespoke.EntityId, opening: bespoke.EntityId) !void {
    try bout.start(vm, foe, opening);
    try bout.open(vm);
    try session.record_now();
}

/// Plays the chosen barb or comeback. When the duel ends, the script's `WinsDuel` handler
/// speaks the opponent's line, which the banner shows after the tick that runs it.
fn play_choice(
    session: *bespoke.host.Session,
    vm: *bespoke.VM,
    compiled: *const bespoke.CompiledProgram,
    bout: *Bout,
    index: usize,
    window: *bespoke.display.DisplayWindow,
) !void {
    const selection = (try session.choose_dialogue(index)) orelse return;
    var buf: [320]u8 = undefined;
    const result = try bout.choose(vm, selection.action, &buf);
    // Each line waits for a click (D-080); the next round's choices show once all are read.
    for (result.slice()) |line| window.queue_message(line.speaker, line.text);
    if (result.winner) |winner| {
        _ = try vm.fire_cue(compiled, "WinsDuel", winner, result.loser, null);
        _ = try session.advance();
        var spoken: [4]bespoke.host.SpeechLine = undefined;
        const n = bespoke.host.speech_lines(vm.world, vm, &spoken);
        for (spoken[0..n]) |line| window.queue_message(line.speaker, line.text);
        try session.record_now();
        return;
    }
    try bout.open(vm);
    try session.record_now();
}

/// Executes interactive 60 Hz playability with graphical display or falls back to headless simulation
pub fn run_interactive(allocator: std.mem.Allocator, io: std.Io, stdout: anytype) !void {
    var world = try bespoke.World.init(allocator, bespoke.world.DEFAULT_ARENA_SIZE);
    defer world.deinit();

    var spatial = bespoke.SpatialSystem.init(allocator);
    defer spatial.deinit();

    var compiled = try bespoke.compile_source(allocator, &world, &spatial, SWORD_FIGHTING_SCRIPT);
    defer compiled.deinit();

    if (compiled.duels.items.len != 1) return error.MissingSwordDuel;
    const duel_decl = &compiled.duels.items[0];
    var duel = try duel_mod.Duel.init(&world, duel_decl.config);
    var fatigue = try duel_mod.InquiryFatigue.init(&world, duel_decl.fatigue);

    const tidewalk_scene = try world.intern_entity("Tidewalk");
    const yard_scene = try world.intern_entity("Fencing Yard");
    const lantern_scene = try world.intern_entity("Drowned Lantern");

    const tamsin = try world.intern_entity("Tamsin");
    const bosun_pike = try world.intern_entity("BosunPike");
    const old_gannet = try world.intern_entity("OldGannet");
    const dory_quill = try world.intern_entity("DoryQuill");
    const vell = try world.intern_entity("Vell");
    const barkeep = try world.intern_entity("Barkeep");

    try duel_decl.apply_tiers(&duel);
    var bout = try Bout.init(&world, &duel, &compiled.duels.items[0], tamsin);

    // The script's `marks:` lines already created and chained each scene's waypoints; a host
    // that adds its own copies gets duplicate marks with no path between the two sets.
    const walk_m = spatial.graph.find_waypoint_in_room(tidewalk_scene, "TidewalkMid") orelse return error.MissingMark;
    const circle_wp = spatial.graph.find_waypoint_in_room(yard_scene, "YardCircle") orelse return error.MissingMark;
    const door_wp = spatial.graph.find_waypoint_in_room(lantern_scene, "LanternDoor") orelse return error.MissingMark;

    try place_cast(&world, &spatial, false);

    var vm = bespoke.VM.init(allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    // The script's top-level lines declare what each opponent knows (D-078); its routines walk
    // Pike and Gannet along the Tidewalk and the barkeep behind the counter. Actors placed above
    // keep their marks.
    // The proof deals at launch by its own clock seed, so the engine's tick never deals (D-226).
    try bespoke.bout.mark_dealt(&world, duel_decl);
    _ = try bespoke.host.start_script(&world, &spatial, &vm, &compiled);
    // A fresh deal of the fencers' barbs and comebacks each launch (D-082), before the first
    // snapshot, so rewinding keeps it.
    const launch_seed: u64 = @bitCast(std.Io.Timestamp.now(io, .real).toMilliseconds());
    try deal_knowledge(&duel, &.{ bosun_pike, old_gannet, dory_quill }, launch_seed);
    // The same launch seeds every pick of barbs and offered lines (D-083).
    try bout.set_seed(@truncate(launch_seed));
    try vm.transition_to_scene(tidewalk_scene);

    var window = try bespoke.display.DisplayWindow.init(io, "BeSpoke Engine - Brackwater Barbs", 1280, 720);
    defer window.deinit();
    window.set_theme(&sword_theme);

    if (window.is_headless) {
        try stdout.print("Warning: Graphical display unavailable (headless fallback). Running console simulation.\n", .{});
        try run_headless(allocator, stdout);
        return;
    }

    try stdout.print("\n>>> OPENED GRAPHICAL DISPLAY WINDOW (1280x720) <<<\n", .{});
    try stdout.print("Brackwater Barbs Controls:\n", .{});
    try stdout.print("   - [Click a mark]:         Walk Tamsin there\n", .{});
    try stdout.print("   - [1] - [9]:              Pick a barb, comeback, or joke\n", .{});
    try stdout.print("   - [D]:                    Duel Bosun Pike on the Tidewalk\n", .{});
    try stdout.print("   - [G]:                    Duel Old Gannet on the Tidewalk\n", .{});
    try stdout.print("   - [H]:                    Duel Dory Quill on the Tidewalk\n", .{});
    try stdout.print("   - [C]:                    Challenge Mistress Vell\n", .{});
    try stdout.print("   - [T]:                    Talk to Barkeep (Repetition Fatigue)\n", .{});
    try stdout.print("   - [W]:                    Wait 50 Simulation Ticks (Cool off mood)\n", .{});
    try stdout.print("   - [Timeline Scrubber]:    Click or drag timeline bar\n", .{});
    try stdout.print("   - [F1 / Tab]:             Toggle Debug Fact Overlay & REPL\n", .{});

    var display_bridge = bespoke.DisplayBridge.init();
    display_bridge.set_status_hook(art.capture_status);
    // The player whose inventory the tray shows.
    if (world.lookup_entity("Tamsin")) |player| display_bridge.set_active_character(player);
    display_bridge.attach_audio_bridge(window.audio_bridge);
    // The clock now runs at the shared tick interval (D-028) instead of once per display frame.
    var session = try bespoke.host.Session.init(allocator, &world, &spatial, &vm, &compiled, &display_bridge, &window);
    session.exits = &EXITS;
    session.player = tamsin;
    defer session.deinit();

    window.set_cue_banner("Brackwater: draw your blade and trade barbs!", 180);

    var is_running = true;
    while (is_running) {
        const action = window.poll_events(session.frame());
        if (action == .quit) {
            is_running = false;
        } else if (!try session.handle_common(action)) {
            switch (action) {
                .walk_player => |wp_id| {
                    if (bout.opponent() != null) {
                        window.set_cue_banner("Finish the duel first.", 90);
                    } else if (!try session.walk_player(wp_id)) {
                        window.set_cue_banner("Tamsin can't get there from here.", 60);
                    }
                },
                .dialogue_choice => |choice_idx| {
                    try play_choice(&session, &vm, &compiled, &bout, choice_idx, &window);
                },
                .custom => |id| if (std.enums.fromInt(SwordKey, id)) |key| switch (key) {
                    .duel_pike => {
                        try vm.transition_to_scene(tidewalk_scene);
                        _ = try spatial.transition_actor(tamsin, tidewalk_scene, walk_m);
                        try start_bout(&session, &vm, &bout, bosun_pike, .none);
                        window.set_cue_banner("Bosun Pike draws a rapier.", 120);
                    },
                    .duel_gannet => {
                        try vm.transition_to_scene(tidewalk_scene);
                        _ = try spatial.transition_actor(tamsin, tidewalk_scene, walk_m);
                        try start_bout(&session, &vm, &bout, old_gannet, .none);
                        window.set_cue_banner("Old Gannet squares up.", 120);
                    },
                    .duel_dory => {
                        try vm.transition_to_scene(tidewalk_scene);
                        _ = try spatial.transition_actor(tamsin, tidewalk_scene, walk_m);
                        try start_bout(&session, &vm, &bout, dory_quill, .none);
                        window.set_cue_banner("Dory Quill levels her boathook.", 120);
                    },
                    .duel_vell => {
                        try vm.transition_to_scene(yard_scene);
                        _ = try spatial.transition_actor(tamsin, yard_scene, circle_wp);
                        try start_bout(&session, &vm, &bout, vell, .none);
                        window.set_cue_banner("Mistress Vell raises her blade.", 120);
                    },
                    .talk_barkeep => {
                        if (bout.opponent() != null) {
                            window.set_cue_banner("Finish the duel first.", 90);
                        } else {
                            try vm.transition_to_scene(lantern_scene);
                            _ = try spatial.transition_actor(tamsin, lantern_scene, door_wp);
                            const mood = try fatigue.record(tamsin, barkeep);
                            const line = if (mood) |stage|
                                (if (stage == ANNOYED)
                                    "I've told you already. His office is above the customs shed."
                                else
                                    "Ask me once more and you'll be drinking from the canal!")
                            else
                                "Odell? Counts every barrel twice and trusts nobody once.";
                            var buf: [192]u8 = undefined;
                            const msg = std.fmt.bufPrint(&buf, "Barkeep [{s}]: \"{s}\"", .{ fatigue.label(mood), line }) catch "Barkeep";
                            try session.record_now();
                            window.set_cue_banner(msg, 150);
                        }
                    },
                    .wait_50 => {
                        if (bout.opponent() != null) {
                            window.set_cue_banner("Finish the duel first.", 90);
                        } else {
                            var waited: usize = 0;
                            while (waited < 50) : (waited += 1) _ = try session.advance();
                            var buf: [128]u8 = undefined;
                            const msg = std.fmt.bufPrint(&buf, "Waited 50 ticks. Barkeep mood: {s}.", .{fatigue.label(fatigue.mood(barkeep, tamsin))}) catch "Waited 50 ticks.";
                            window.set_cue_banner(msg, 120);
                        }
                    },
                } else {},
                else => {},
            }
        }

        if (session.tick_due()) _ = try session.advance();

        session.render();
        io.sleep(.fromMilliseconds(16), .awake) catch {};
    }
}

// -----------------------------------------------------------------------------
// Unit Tests
// -----------------------------------------------------------------------------

test "P15-01: every Brackwater comeback counters its barb and Vell's variant" {
    const testing = std.testing;
    var world = try bespoke.World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var spatial = bespoke.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try bespoke.compile_source(testing.allocator, &world, &spatial, SWORD_FIGHTING_SCRIPT);
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 1), compiled.duels.items.len);

    var duel = try duel_mod.Duel.init(&world, compiled.duels.items[0].config);
    try compiled.duels.items[0].apply_tiers(&duel);

    try testing.expectEqual(@as(usize, 15), duel.config.pairs.len);
    try testing.expectEqual(@as(usize, 8), duel.config.fallbacks.len);
    for (duel.config.pairs, 0..) |_, i| {
        const variant = duel.challenge(i, 1);
        try testing.expect(duel.counters(duel.reply(i), duel.challenge(i, 0)));
        try testing.expectEqual(duel.challenge(i, 0), duel.base_of(variant));
        try testing.expect(duel.counters(duel.reply(i), variant));
    }
}

test "P15-02: tier invariant keeps Vell's master barbs off tier 0 opponents" {
    const testing = std.testing;
    var world = try bespoke.World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var chunk = bespoke.BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = bespoke.VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    var spatial = bespoke.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try bespoke.compile_source(testing.allocator, &world, &spatial, SWORD_FIGHTING_SCRIPT);
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 1), compiled.duels.items.len);

    var duel = try duel_mod.Duel.init(&world, compiled.duels.items[0].config);
    try compiled.duels.items[0].apply_tiers(&duel);
    const tamsin = try world.intern_entity("Tamsin");
    const bosun_pike = try world.intern_entity("BosunPike");
    const vell = try world.intern_entity("Vell");

    // Tamsin learns base barb 4 and Vell's variant of it.
    try duel.hear(tamsin, duel.challenge(3, 0));
    try duel.hear(tamsin, duel.challenge(3, 1));

    // Against Bosun Pike (tier 0) only the base barb is offered.
    var pike_candidates: [4]duel_mod.Candidate = undefined;
    const pike_count = duel.challenges(&vm, tamsin, bosun_pike, &pike_candidates);
    try testing.expectEqual(@as(usize, 1), pike_count);
    try testing.expectEqual(duel.challenge(3, 0), pike_candidates[0].entity);

    // Against Vell (tier 1) both are offered.
    var vell_candidates: [4]duel_mod.Candidate = undefined;
    const vell_count = duel.challenges(&vm, tamsin, vell, &vell_candidates);
    try testing.expectEqual(@as(usize, 2), vell_count);
}

test "P15-03: conversational repetition fatigue asserts decaying mood facts" {
    const testing = std.testing;
    var world = try bespoke.World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var spatial = bespoke.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try bespoke.compile_source(testing.allocator, &world, &spatial, SWORD_FIGHTING_SCRIPT);
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 1), compiled.duels.items.len);

    var fatigue = try duel_mod.InquiryFatigue.init(&world, compiled.duels.items[0].fatigue);
    const tamsin = try world.intern_entity("Tamsin");
    const barkeep = try world.intern_entity("Barkeep");

    try testing.expectEqual(@as(?usize, null), try fatigue.record(tamsin, barkeep));
    try testing.expectEqual(@as(?usize, null), fatigue.mood(barkeep, tamsin));

    // Inquiry 2: Annoyed (100 ticks)
    try testing.expectEqual(@as(?usize, ANNOYED), try fatigue.record(tamsin, barkeep));
    try testing.expectEqual(@as(?usize, ANNOYED), fatigue.mood(barkeep, tamsin));

    // Inquiry 3: Furious (250 ticks)
    try testing.expectEqual(@as(?usize, FURIOUS), try fatigue.record(tamsin, barkeep));
    try testing.expectEqual(@as(?usize, FURIOUS), fatigue.mood(barkeep, tamsin));

    // Annoyance expires first, fury later
    var tick: usize = 0;
    while (tick < 100) : (tick += 1) _ = world.step_tick();
    try testing.expect(!world.has_fact(barkeep, fatigue.stage_rels[ANNOYED], tamsin.to_int()));
    try testing.expectEqual(@as(?usize, FURIOUS), fatigue.mood(barkeep, tamsin));
    while (tick < 250) : (tick += 1) _ = world.step_tick();
    try testing.expectEqual(@as(?usize, null), fatigue.mood(barkeep, tamsin));
}

test "P32-23/D-078: turns follow the round, opponents press on, and hearing teaches" {
    const testing = std.testing;
    var world = try bespoke.World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = bespoke.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try bespoke.compile_source(testing.allocator, &world, &spatial, SWORD_FIGHTING_SCRIPT);
    defer compiled.deinit();

    var duel = try duel_mod.Duel.init(&world, compiled.duels.items[0].config);
    try compiled.duels.items[0].apply_tiers(&duel);
    try testing.expectEqual(@as(?u32, 3), duel.config.win_at);
    var vm = bespoke.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    try bespoke.bout.mark_dealt(&world, &compiled.duels.items[0]);
    try bespoke.host.run_initial_statements(&world, &vm, &compiled);
    try fixed_knowledge(&duel, try world.intern_entity("BosunPike"), try world.intern_entity("OldGannet"));
    try bespoke.bout.mark_dealt(&world, &compiled.duels.items[0]);

    const tamsin = try world.intern_entity("Tamsin");
    const pike = try world.intern_entity("BosunPike");
    const vell = try world.intern_entity("Vell");
    var bout = try Bout.init(&world, &duel, &compiled.duels.items[0], tamsin);
    var buf: [320]u8 = undefined;

    // Duel 1: Tamsin knows nothing, so Pike leads. Each fumble loses a point, teaches no
    // comeback, and Pike presses on with a different barb from his repertoire, drawn at
    // random (D-083), never the answer to the last.
    try bout.start(&vm, pike, duel.challenge(0, 0));
    try testing.expect(!bout.player_attacks());
    var result: Bout.Result = undefined;
    var seen: [3]u32 = .{ 0, 0, 0 };
    for (0..3) |round| {
        try bout.open(&vm);
        const open = vm.dialogue_view().?;
        const thrown = world.get_property(tamsin, bout.challenge_rel).?;
        if (round == 0) try testing.expectEqual(duel.challenge(0, 0).to_int(), thrown);
        try testing.expect(world.has_fact(pike, duel.heard_rel, thrown));
        for (seen[0..round]) |earlier| try testing.expect(earlier != thrown);
        seen[round] = thrown;
        try testing.expectEqualStrings(duel.challenge_text(bespoke.EntityId.from_int(thrown)).?, open.prompt);
        // She knows no comeback, so two jokes are her answers, a new pair each round.
        try testing.expectEqual(@as(usize, Bout.JOKES_OFFERED), open.count);
        try testing.expectEqualStrings(duel.config.fallbacks[2 * round], open.text(0));
        try testing.expectEqualStrings(duel.config.fallbacks[2 * round + 1], open.text(1));
        result = try bout.choose(&vm, open.actions[1], &buf);
        try testing.expectEqualStrings(duel.config.fallbacks[2 * round + 1], result.lines[0].text);
        if (result.winner == null) try testing.expectEqualStrings("Their point.", result.lines[1].text);
        try testing.expect(!world.has_fact(tamsin, duel.mastered_rel, null));
        try testing.expect(!result.says(duel.reply_text(bespoke.EntityId.from_int(thrown)).?));
    }
    try testing.expectEqual(pike, result.winner.?);
    try testing.expect(bout.opponent() == null);

    // The script speaks the victory line from its WinsDuel handler.
    _ = (try vm.fire_cue(&compiled, "WinsDuel", pike, tamsin, null)).?;
    _ = try bespoke.host.tick(&vm, &compiled);
    var speech: [256]u8 = undefined;
    try testing.expect(std.mem.indexOf(u8, bespoke.host.speech_this_tick(&world, &vm, &speech).?, "Go back to your mop") != null);

    // Duel 2: she has heard three barbs, so she leads, with a flub after them (D-082). Pike
    // knows Comeback 1, parries, and she learns it by hearing it; then Pike attacks with a
    // barb from his repertoire.
    try bout.start(&vm, pike, .none);
    try testing.expect(bout.player_attacks());
    try bout.open(&vm);
    try testing.expectEqual(@as(usize, 3 + Bout.FLUBS_OFFERED), vm.dialogue_view().?.count);
    try testing.expect(vm.dialogue_view().?.actions[3] >= Bout.JOKE_ACTION);
    result = try bout.choose(&vm, duel.challenge(0, 0).to_int(), &buf);
    try testing.expect(world.has_fact(tamsin, duel.mastered_rel, duel.reply(0).to_int()));
    try testing.expect(result.says(duel.config.pairs[0].reply));
    try testing.expect(!bout.player_attacks());
    try bout.open(&vm);
    try testing.expect(world.has_fact(pike, duel.heard_rel, world.get_property(tamsin, bout.challenge_rel).?));

    // A master always attacks, even when the player has barbs to throw.
    try bout.start(&vm, vell, duel.challenge(4, 1));
    try testing.expect(!bout.player_attacks());
}

test "D-079: each barb is thrown once per duel, points add up, and distinct barbs win" {
    const testing = std.testing;
    var world = try bespoke.World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = bespoke.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try bespoke.compile_source(testing.allocator, &world, &spatial, SWORD_FIGHTING_SCRIPT);
    defer compiled.deinit();
    var duel = try duel_mod.Duel.init(&world, compiled.duels.items[0].config);
    try compiled.duels.items[0].apply_tiers(&duel);
    var vm = bespoke.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    try bespoke.bout.mark_dealt(&world, &compiled.duels.items[0]);
    try bespoke.host.run_initial_statements(&world, &vm, &compiled);
    try fixed_knowledge(&duel, try world.intern_entity("BosunPike"), try world.intern_entity("OldGannet"));
    try bespoke.bout.mark_dealt(&world, &compiled.duels.items[0]);

    const tamsin = try world.intern_entity("Tamsin");
    const gannet = try world.intern_entity("OldGannet");
    var bout = try Bout.init(&world, &duel, &compiled.duels.items[0], tamsin);
    var buf: [320]u8 = undefined;
    var barbs: [9]duel_mod.Candidate = undefined;

    // Tamsin has heard one barb Gannet cannot answer. It wins a round, but it cannot be thrown
    // again, so Gannet attacks next instead of losing to the same line three times.
    try world.remember(tamsin, duel.heard_rel, duel.challenge(1, 0).to_int(), 0);
    try bout.start(&vm, gannet, duel.challenge(8, 0));
    try testing.expect(bout.player_attacks());
    var result = try bout.choose(&vm, duel.challenge(1, 0).to_int(), &buf);
    try testing.expect(result.winner == null);
    // Four messages, each shown on its own (D-080): Tamsin's barb in her voice, Gannet's own
    // stumped line (D-085), the outcome, the points.
    try testing.expectEqual(@as(usize, 4), result.line_count);
    try testing.expectEqualStrings("Tamsin", result.lines[0].speaker);
    try testing.expectEqualStrings(duel.config.pairs[1].challenge, result.lines[0].text);
    try testing.expectEqualStrings("OldGannet", result.lines[1].speaker);
    try testing.expectEqualStrings(compiled.duels.items[0].stumped[1].lines[0], result.lines[1].text);
    try testing.expectEqualStrings("Your point.", result.lines[2].text);
    try testing.expectEqualStrings("Points: you 1, Old Gannet 0.", result.lines[3].text);
    try testing.expectEqual(@as(usize, 0), bout.usable_barbs(&vm, &barbs));
    try testing.expect(!bout.player_attacks());

    // Gannet's barb lands; Tamsin keeps the point she scored (D-079). Her fumble is echoed in
    // her voice, and Gannet says nothing in reply. Knowing a comeback, she still sees two jokes
    // after it, so the jokes never give away whether she knows the answer.
    try duel.master(tamsin, duel.reply(0));
    try bout.open(&vm);
    const defence = vm.dialogue_view().?;
    try testing.expectEqual(@as(usize, 1 + Bout.JOKES_OFFERED), defence.count);
    try testing.expectEqualStrings(duel.config.pairs[0].reply, defence.text(0));
    try testing.expect(defence.actions[1] >= Bout.JOKE_ACTION);
    result = try bout.choose(&vm, 0, &buf);
    try testing.expectEqualStrings("Tamsin", result.lines[0].speaker);
    try testing.expectEqualStrings(duel.config.fallbacks[0], result.lines[0].text);
    try testing.expectEqualStrings("Their point.", result.lines[1].text);
    try testing.expectEqual(@as(u32, 1), duel.advantage(tamsin));
    try testing.expectEqual(@as(u32, 1), duel.advantage(gannet));

    // A new duel lets every barb be thrown again: the three she learned plus Gannet's own
    // barb 10, which she heard him throw. Three barbs Gannet cannot answer win it.
    try world.remember(tamsin, duel.heard_rel, duel.challenge(2, 0).to_int(), 0);
    try world.remember(tamsin, duel.heard_rel, duel.challenge(3, 0).to_int(), 0);
    try bout.start(&vm, gannet, duel.challenge(8, 0));
    try testing.expectEqual(@as(usize, 4), bout.usable_barbs(&vm, &barbs));
    for (1..4) |p| result = try bout.choose(&vm, duel.challenge(p, 0).to_int(), &buf);
    try testing.expectEqual(tamsin, result.winner.?);
}

test "D-082: the deal leaves every barb thrown and every comeback known, with some exclusive" {
    const testing = std.testing;
    var world = try bespoke.World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = bespoke.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try bespoke.compile_source(testing.allocator, &world, &spatial, SWORD_FIGHTING_SCRIPT);
    defer compiled.deinit();
    var duel = try duel_mod.Duel.init(&world, compiled.duels.items[0].config);
    var fencers: [FENCERS.len]bespoke.EntityId = undefined;
    for (FENCERS, 0..) |name, i| fencers[i] = try world.intern_entity(name);

    var deals: [2]u64 = .{ 0, 0 };
    for (1..41) |seed| {
        for (fencers) |f| {
            _ = world.forget(f, duel.heard_rel, null);
            _ = world.forget(f, duel.mastered_rel, null);
        }
        try deal_knowledge(&duel, &fencers, seed);
        var exclusive: usize = 0;
        var shape = std.hash.Wyhash.init(0);
        for (0..duel.config.pairs.len) |p| {
            var throwers: usize = 0;
            var knowers: usize = 0;
            for (fencers) |f| {
                if (world.has_fact(f, duel.heard_rel, duel.challenge(p, 0).to_int())) throwers += 1;
                if (world.has_fact(f, duel.mastered_rel, duel.reply(p).to_int())) knowers += 1;
                shape.update(&.{ @intFromBool(world.has_fact(f, duel.heard_rel, duel.challenge(p, 0).to_int())), @intFromBool(world.has_fact(f, duel.mastered_rel, duel.reply(p).to_int())) });
            }
            try testing.expect(throwers >= 1);
            try testing.expect(knowers >= 1);
            if (throwers == 1) exclusive += 1;
        }
        try testing.expect(exclusive >= 1);
        if (seed <= 2) deals[seed - 1] = shape.final();
    }
    // Different seeds deal differently.
    try testing.expect(deals[0] != deals[1]);
}

test "D-082: a flub hands the fencer the round and a new barb from its own repertoire" {
    const testing = std.testing;
    var world = try bespoke.World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = bespoke.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try bespoke.compile_source(testing.allocator, &world, &spatial, SWORD_FIGHTING_SCRIPT);
    defer compiled.deinit();
    var duel = try duel_mod.Duel.init(&world, compiled.duels.items[0].config);
    try compiled.duels.items[0].apply_tiers(&duel);
    var vm = bespoke.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    try bespoke.bout.mark_dealt(&world, &compiled.duels.items[0]);
    try bespoke.host.run_initial_statements(&world, &vm, &compiled);

    const tamsin = try world.intern_entity("Tamsin");
    const dory = try world.intern_entity("DoryQuill");
    // Dory throws only barbs 4 and 11; Tamsin knows barb 1.
    try duel.hear(dory, duel.challenge(3, 0));
    try duel.hear(dory, duel.challenge(10, 0));
    try duel.hear(tamsin, duel.challenge(0, 0));
    var bout = try Bout.init(&world, &duel, &compiled.duels.items[0], tamsin);
    var buf: [320]u8 = undefined;

    try bout.start(&vm, dory, .none);
    try testing.expect(bout.player_attacks());
    try bout.open(&vm);
    const offer = vm.dialogue_view().?;
    try testing.expectEqual(@as(usize, 2), offer.count);
    const flub = offer.actions[1];
    try testing.expect(flub >= Bout.JOKE_ACTION);

    const result = try bout.choose(&vm, flub, &buf);
    try testing.expectEqualStrings("Tamsin", result.lines[0].speaker);
    try testing.expectEqualStrings(offer.text(1), result.lines[0].text);
    try testing.expectEqualStrings("Their point.", result.lines[1].text);
    try testing.expectEqual(@as(u32, 1), duel.advantage(dory));
    try testing.expect(!bout.player_attacks());
    // Dory attacks from her own repertoire, and never repeats a barb within the duel while she
    // has another (D-083).
    try bout.open(&vm);
    const first = world.get_property(tamsin, bout.challenge_rel).?;
    try testing.expect(first == duel.challenge(3, 0).to_int() or first == duel.challenge(10, 0).to_int());
    _ = try bout.choose(&vm, 0, &buf);
    try bout.open(&vm);
    const second = world.get_property(tamsin, bout.challenge_rel).?;
    try testing.expect(second != first);
    try testing.expect(second == duel.challenge(3, 0).to_int() or second == duel.challenge(10, 0).to_int());
}

test "D-083: offers rotate past nine, a known counter is always offered, and picks rewind" {
    const testing = std.testing;
    var world = try bespoke.World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = bespoke.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try bespoke.compile_source(testing.allocator, &world, &spatial, SWORD_FIGHTING_SCRIPT);
    defer compiled.deinit();
    var duel = try duel_mod.Duel.init(&world, compiled.duels.items[0].config);
    try compiled.duels.items[0].apply_tiers(&duel);
    var vm = bespoke.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    try bespoke.bout.mark_dealt(&world, &compiled.duels.items[0]);
    try bespoke.host.run_initial_statements(&world, &vm, &compiled);

    const tamsin = try world.intern_entity("Tamsin");
    const gannet = try world.intern_entity("OldGannet");
    var bout = try Bout.init(&world, &duel, &compiled.duels.items[0], tamsin);
    try bout.set_seed(42);
    // Tamsin knows every barb and every comeback: more lines than the panel's nine.
    for (0..duel.config.pairs.len) |p| {
        try duel.hear(tamsin, duel.challenge(p, 0));
        try duel.master(tamsin, duel.reply(p));
    }

    // Attacking: eight barbs and the flub per turn, a different handful each time, and every
    // barb turns up within a few turns.
    var offered = @as([15]bool, @splat(false));
    try bout.start(&vm, gannet, .none);
    for (0..12) |_| {
        _ = world.forget(tamsin, bout.thrown_rel, null);
        try bout.open(&vm);
        const v = vm.dialogue_view().?;
        try testing.expectEqual(@as(usize, 9), v.count);
        try testing.expect(v.actions[8] >= Bout.JOKE_ACTION);
        for (v.actions[0..8]) |a| offered[duel.pair_index_of(bespoke.EntityId.from_int(a)).?] = true;
    }
    for (offered) |seen| try testing.expect(seen);

    // Defending: seven comebacks and two jokes, and the counter is always among them.
    _ = world.forget(tamsin, bout.attacking_rel, null);
    for (0..duel.config.pairs.len) |p| {
        try world.remember(tamsin, bout.challenge_rel, duel.challenge(p, 0).to_int(), 0);
        try bout.open(&vm);
        const v = vm.dialogue_view().?;
        try testing.expectEqual(@as(usize, 9), v.count);
        var has_counter = false;
        for (v.actions[0..7]) |a| {
            if (a == duel.reply(p).to_int()) has_counter = true;
        }
        try testing.expect(has_counter);
    }

    // The picks come from facts, so restoring a snapshot replays them.
    var snapshot = std.array_list.Managed(u8).init(testing.allocator);
    defer snapshot.deinit();
    var lw1 = ListWriter.init(&snapshot);
    try world.save_state(&lw1.writer);
    const before = try bout.next_barb(gannet);
    var stream: std.Io.Reader = .fixed(snapshot.items);
    try world.restore_state(&stream);
    try testing.expectEqual(before, try bout.next_barb(gannet));
}

test "D-085: each fencer rotates through its own three stumped lines" {
    const testing = std.testing;
    var world = try bespoke.World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = bespoke.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try bespoke.compile_source(testing.allocator, &world, &spatial, SWORD_FIGHTING_SCRIPT);
    defer compiled.deinit();
    var duel = try duel_mod.Duel.init(&world, compiled.duels.items[0].config);
    try compiled.duels.items[0].apply_tiers(&duel);
    var vm = bespoke.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    try bespoke.bout.mark_dealt(&world, &compiled.duels.items[0]);
    try bespoke.host.run_initial_statements(&world, &vm, &compiled);

    const tamsin = try world.intern_entity("Tamsin");
    var bout = try Bout.init(&world, &duel, &compiled.duels.items[0], tamsin);
    var buf: [320]u8 = undefined;
    // Tamsin knows four barbs; no fencer knows a comeback.
    for (0..4) |p| try duel.hear(tamsin, duel.challenge(p, 0));

    for (FENCERS, 0..) |name, f| {
        const fencer = try world.intern_entity(name);
        try bout.start(&vm, fencer, .none);
        // Three unanswerable barbs win the duel, and the fencer says its three lines in order.
        for (0..3) |p| {
            const result = try bout.choose(&vm, duel.challenge(p, 0).to_int(), &buf);
            try testing.expectEqualStrings(name, result.lines[1].speaker);
            try testing.expectEqualStrings(compiled.duels.items[0].stumped[f].lines[p], result.lines[1].text);
        }
        try testing.expect(bout.opponent() == null);
        // The next duel starts the rotation over.
        try bout.start(&vm, fencer, .none);
        const again = try bout.choose(&vm, duel.challenge(3, 0).to_int(), &buf);
        try testing.expectEqualStrings(compiled.duels.items[0].stumped[f].lines[0], again.lines[1].text);
        bout.clear();
    }
}

test "P35-02: the Tidewalk fencers patrol once the script's routines start" {
    const testing = std.testing;
    var world = try bespoke.World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = bespoke.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try bespoke.compile_source(testing.allocator, &world, &spatial, SWORD_FIGHTING_SCRIPT);
    defer compiled.deinit();

    const tidewalk = try world.intern_entity("Tidewalk");
    const east = spatial.graph.find_waypoint_in_room(tidewalk, "TidewalkEast").?;
    const pike = try world.intern_entity("BosunPike");
    const gannet = try world.intern_entity("OldGannet");
    try spatial.register_entity(pike, east, 11);
    try spatial.register_entity(gannet, east, 11);

    var vm = bespoke.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    _ = try bespoke.host.start_script(&world, &spatial, &vm, &compiled);

    // The desktop window once skipped `start_script`, so both fencers stood on TidewalkEast.
    var pike_left = false;
    var gannet_left = false;
    for (0..60) |_| {
        _ = try bespoke.host.tick(&vm, &compiled);
        if (spatial.agents.get(pike).?.current_wp != east) pike_left = true;
        if (spatial.agents.get(gannet).?.current_wp != east) gannet_left = true;
    }
    try testing.expect(pike_left);
    try testing.expect(gannet_left);
}

test "P15-04: headless simulation of Brackwater Barbs passes cleanly" {
    const testing = std.testing;
    var buf = std.array_list.Managed(u8).init(testing.allocator);
    defer buf.deinit();

    var lw2 = ListWriter.init(&buf);
    try run_headless(testing.allocator, &lw2.writer);
    try testing.expect(buf.items.len > 0);
}
