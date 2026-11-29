//! The turns of a duel (P50-11, D-226): who attacks, each round offered as a generated choice
//! set, the opponent's answer, the points, and the end. Moved from The Brackwater Barbs proof
//! (D-078, D-082, D-083), so a script's `duel <Player> with <Foe>` plays the same duel on every
//! host. Everything a bout changes is a World fact, so saves, rewinds, and branches keep it.
//! The bout holds pointers to its World and Duel; the host re-points them before each use,
//! since a runtime may move or switch worlds between calls.

const std = @import("std");
const world_mod = @import("world.zig");
const duel_mod = @import("duel.zig");
const dialogue_mod = @import("dialogue.zig");
const vm_mod = @import("vm.zig");
const dialogue_panel = @import("display/dialogue_panel.zig");

const World = world_mod.World;
const EntityId = world_mod.EntityId;
const RelationKind = world_mod.RelationKind;
const VM = vm_mod.VM;

/// Chance, in percent, that a fighter other than a barb's dealt owner also throws it (D-082).
pub const SHARED_BARB_PERCENT: u8 = 35;
/// Chance, in percent, that a fighter knows any one comeback (D-082).
pub const COMEBACK_PERCENT: u8 = 45;

/// The bookkeeping fact that says a declaration's deal is done, on its first dealt fighter, so
/// a restored save is never dealt again.
pub const DEALT_RELATION = "#DuelDealt";

/// Deals barbs and comebacks among `fighters` (D-082): each barb goes to one fighter, and each
/// other fighter also throws it at `SHARED_BARB_PERCENT`; each fighter knows each comeback at
/// `COMEBACK_PERCENT`, and a comeback no one drew goes to a random fighter. Every barb is thrown
/// and every comeback known by someone, so all stay learnable.
pub fn deal_knowledge(duel: *duel_mod.Duel, fighters: []const EntityId, seed: u64) !void {
    if (fighters.len == 0) return;
    var prng = std.Random.DefaultPrng.init(seed);
    const rnd = prng.random();
    for (0..duel.config.pairs.len) |p| {
        const owner = rnd.uintLessThan(usize, fighters.len);
        for (fighters, 0..) |fighter, i| {
            if (i == owner or rnd.uintLessThan(u8, 100) < SHARED_BARB_PERCENT) try duel.hear(fighter, duel.challenge(p, 0));
        }
        var known = false;
        for (fighters) |fighter| {
            if (rnd.uintLessThan(u8, 100) < COMEBACK_PERCENT) {
                try duel.master(fighter, duel.reply(p));
                known = true;
            }
        }
        if (!known) try duel.master(fighters[rnd.uintLessThan(usize, fighters.len)], duel.reply(p));
    }
}

/// True once `decl`'s deal and tiers are in the world (`mark_dealt`).
pub fn is_dealt(world: *const World, decl: *const duel_mod.Declaration) bool {
    const first = marker_subject(decl) orelse return true;
    const rel = world.lookup_relation(DEALT_RELATION) orelse return false;
    return world.has_fact(first, rel, null);
}

/// Records that `decl`'s deal and tiers are in the world. A host that deals by its own rules
/// (a proof's fixed deal) calls this so the engine does not deal again.
pub fn mark_dealt(world: *World, decl: *const duel_mod.Declaration) !void {
    const first = marker_subject(decl) orelse return;
    try world.remember(first, try world.intern_relation(DEALT_RELATION, .set), 1, 0);
}

fn marker_subject(decl: *const duel_mod.Declaration) ?EntityId {
    if (decl.deal.len > 0) return decl.deal[0];
    if (decl.tiers.len > 0) return decl.tiers[0].opponent;
    return null;
}

pub const Bout = struct {
    world: *World,
    duel: *duel_mod.Duel,
    decl: *const duel_mod.Declaration,
    player: EntityId,
    opponent_rel: RelationKind,
    challenge_rel: RelationKind,
    /// 1 while the player attacks; absent while the opponent does.
    attacking_rel: RelationKind,
    /// Barbs the player has thrown in this duel. Each barb is thrown once per duel, so one
    /// barb the opponent cannot answer does not win three rounds by itself.
    thrown_rel: RelationKind,
    /// Barbs the opponent has thrown in this duel; it draws the next from the rest (D-083).
    foe_thrown_rel: RelationKind,
    /// The seed and the count of draws made from it (D-083). Every random pick hashes the
    /// seed with the count, and both are facts, so a rewind replays the same picks.
    seed_rel: RelationKind,
    draws_rel: RelationKind,

    /// One line for the host to show (D-080): who said it, if anyone, and what.
    pub const Line = struct {
        /// An entity name, or empty for narration such as the round's outcome.
        speaker: []const u8 = "",
        text: []const u8,
    };

    pub const Result = struct {
        /// What happened, in order: the player's chosen line in her own voice, the opponent's
        /// reply, the round's outcome, the points.
        lines: [4]Line = undefined,
        line_count: usize = 0,
        /// Set when the duel ended this round.
        winner: ?EntityId = null,
        loser: ?EntityId = null,

        pub fn slice(self: *const Result) []const Line {
            return self.lines[0..self.line_count];
        }

        /// True when any line contains `needle`.
        pub fn says(self: *const Result, needle: []const u8) bool {
            for (self.slice()) |line| if (std.mem.indexOf(u8, line.text, needle) != null) return true;
            return false;
        }

        fn add(self: *Result, speaker: []const u8, text: []const u8) void {
            if (text.len == 0 or self.line_count == self.lines.len) return;
            self.lines[self.line_count] = .{ .speaker = speaker, .text = text };
            self.line_count += 1;
        }
    };

    pub fn init(world: *World, duel: *duel_mod.Duel, decl: *const duel_mod.Declaration, player: EntityId) !Bout {
        return .{
            .world = world,
            .duel = duel,
            .decl = decl,
            .player = player,
            .opponent_rel = try world.intern_relation("ActiveDuelOpponent", .property),
            .challenge_rel = try world.intern_relation("ActiveDuelChallenge", .property),
            .attacking_rel = try world.intern_relation("PlayerAttacks", .property),
            .thrown_rel = try world.intern_relation("ThrownThisDuel", .set),
            .foe_thrown_rel = try world.intern_relation("OpponentThrewThisDuel", .set),
            .seed_rel = try world.intern_relation("DuelSeed", .property),
            .draws_rel = try world.intern_relation("DuelDraws", .property),
        };
    }

    /// Sets the seed for every random pick (D-083). Without it the seed is 0, which is still
    /// deterministic.
    pub fn set_seed(self: *Bout, seed: u32) !void {
        try self.world.remember(self.player, self.seed_rel, seed, 0);
    }

    /// A pick below `n`, from the seed and the draw count, which it advances.
    fn draw(self: *Bout, n: usize) !usize {
        if (n <= 1) return 0;
        const seed = self.world.get_property(self.player, self.seed_rel) orelse 0;
        const k = self.world.get_property(self.player, self.draws_rel) orelse 0;
        try self.world.remember(self.player, self.draws_rel, k +% 1, 0);
        const word = [2]u32{ seed, k };
        return @intCast(std.hash.Wyhash.hash(0x5EA5, std.mem.asBytes(&word)) % n);
    }

    /// Shuffles `items` in place with `draw` (Fisher-Yates).
    fn shuffle(self: *Bout, comptime T: type, items: []T) !void {
        var i = items.len;
        while (i > 1) {
            i -= 1;
            const j = try self.draw(i + 1);
            std.mem.swap(T, &items[i], &items[j]);
        }
    }

    pub fn opponent(self: *const Bout) ?EntityId {
        const raw = self.world.get_property(self.player, self.opponent_rel) orelse return null;
        return EntityId.from_int(raw);
    }

    pub fn player_attacks(self: *const Bout) bool {
        return self.world.get_property(self.player, self.attacking_rel) != null;
    }

    fn is_master(self: *const Bout, who: EntityId) bool {
        return (self.world.get_property(who, self.duel.tier_rel) orelse 0) > 0;
    }

    /// The barbs the player may still throw at the current opponent: heard, usable at its
    /// tier, and not yet thrown in this duel, in table order. `open` offers a random handful.
    pub fn usable_barbs(self: *const Bout, vm: *VM, out: []duel_mod.Candidate) usize {
        const foe = self.opponent() orelse return 0;
        var all: [64]duel_mod.Candidate = undefined;
        const n = self.duel.challenges(vm, self.player, foe, &all);
        var count: usize = 0;
        for (all[0..n]) |cand| {
            if (count == out.len) break;
            if (self.world.has_fact(self.player, self.thrown_rel, cand.entity.to_int())) continue;
            out[count] = cand;
            count += 1;
        }
        return count;
    }

    /// The barb `foe` throws next (D-082, D-083): a random draw from the barbs it may throw that
    /// it has not thrown this duel, or from all of them once it has thrown every one. A fighter
    /// throws only barbs it knows (has heard), so each has its own repertoire and learns the
    /// player's barbs by hearing them; a master throws every barb at its tier. A fighter that
    /// knows none throws from the whole table.
    pub fn next_barb(self: *Bout, foe: EntityId) !EntityId {
        const tier = self.world.get_property(foe, self.duel.tier_rel) orelse 0;
        var pool: [64]EntityId = undefined;
        var fresh: [64]EntityId = undefined;
        var pool_n: usize = 0;
        var fresh_n: usize = 0;
        for (0..@min(self.duel.config.pairs.len, pool.len)) |p| {
            var barb = self.duel.challenge(p, 0);
            if (self.is_master(foe)) {
                const variant = self.duel.challenge(p, tier);
                if (variant != .none) barb = variant;
            } else if (!self.world.has_fact(foe, self.duel.heard_rel, barb.to_int())) continue;
            pool[pool_n] = barb;
            pool_n += 1;
            if (!self.world.has_fact(self.player, self.foe_thrown_rel, barb.to_int())) {
                fresh[fresh_n] = barb;
                fresh_n += 1;
            }
        }
        if (fresh_n > 0) return fresh[try self.draw(fresh_n)];
        if (pool_n > 0) return pool[try self.draw(pool_n)];
        return self.duel.challenge(try self.draw(self.duel.config.pairs.len), 0);
    }

    /// Sets the barb the opponent throws next and marks it thrown this duel.
    fn attack_with(self: *Bout, barb: EntityId) !void {
        try self.world.remember(self.player, self.challenge_rel, barb.to_int(), 0);
        try self.world.remember(self.player, self.foe_thrown_rel, barb.to_int(), 0);
    }

    /// Starts a duel. The player leads if she has a barb to throw at this opponent and the
    /// opponent is not a master; otherwise the opponent opens with `opening`, or with its next
    /// barb (`next_barb`) when `opening` is `.none`.
    pub fn start(self: *Bout, vm: *VM, foe: EntityId, opening: EntityId) !void {
        self.clear();
        try self.world.remember(self.player, self.opponent_rel, foe.to_int(), 0);
        try self.world.remember(self.player, self.duel.advantage_rel, 0, 0);
        try self.world.remember(foe, self.duel.advantage_rel, 0, 0);
        var barbs: [64]duel_mod.Candidate = undefined;
        if (!self.is_master(foe) and self.usable_barbs(vm, &barbs) > 0) {
            try self.world.remember(self.player, self.attacking_rel, 1, 0);
        } else {
            try self.attack_with(if (opening == .none) try self.next_barb(foe) else opening);
        }
    }

    /// Ends the duel and closes its choice set.
    pub fn clear(self: *Bout) void {
        if (self.opponent()) |foe| dialogue_mod.clear_open(self.world, foe) catch {};
        _ = self.world.forget(self.player, self.opponent_rel, null);
        _ = self.world.forget(self.player, self.challenge_rel, null);
        _ = self.world.forget(self.player, self.attacking_rel, null);
        _ = self.world.forget(self.player, self.thrown_rel, null);
        _ = self.world.forget(self.player, self.foe_thrown_rel, null);
    }

    /// Action ids at and above this are joke answers: `JOKE_ACTION + i` is fallback line `i`.
    /// Entity ids stay far below it.
    pub const JOKE_ACTION: u32 = 0x8000_0000;
    /// Joke answers offered in every defence, after the player's known comebacks.
    pub const JOKES_OFFERED: usize = 2;
    /// Jokes offered while the player attacks, after her barbs: picking one concedes the round.
    pub const FLUBS_OFFERED: usize = 1;

    /// Opens the round's choices as a generated dialogue set: the barbs the player may throw
    /// while she attacks, else her comebacks to the opponent's barb followed by two joke
    /// answers. Jokes show in every defence, not only when she lacks the counter, so their
    /// presence never gives away what she knows; a joke always loses the round. Each action id
    /// is the chosen barb or comeback entity, or `JOKE_ACTION` plus the joke's line index.
    pub fn open(self: *Bout, vm: *VM) !void {
        const foe = self.opponent() orelse return;
        // The panel holds nine choices, so a player who knows more lines than fit is offered
        // a fresh random handful each turn (D-083): every line she knows turns up in time, and
        // the order never hints at which one is right.
        var all: [64]duel_mod.Candidate = undefined;
        var candidates: [9]duel_mod.Candidate = undefined;
        var prompt: []const u8 = "";
        var count: usize = 0;
        if (self.player_attacks()) {
            const n = self.usable_barbs(vm, &all);
            try self.shuffle(duel_mod.Candidate, all[0..n]);
            // Leave a slot for the flub (D-082).
            count = @min(n, candidates.len - FLUBS_OFFERED);
            @memcpy(candidates[0..count], all[0..count]);
            prompt = "Your turn: throw a barb.";
        } else {
            const raw = self.world.get_property(self.player, self.challenge_rel) orelse return;
            const barb = EntityId.from_int(raw);
            // The engine's lone fallback is dropped; the jokes replace it.
            var n: usize = 0;
            const listed = self.duel.replies(vm, self.player, barb, &all);
            for (all[0..listed]) |cand| {
                if (cand.entity == .none) continue;
                all[n] = cand;
                n += 1;
            }
            try self.shuffle(duel_mod.Candidate, all[0..n]);
            count = @min(n, candidates.len - JOKES_OFFERED);
            // A countering comeback she knows is always among those offered, at a random place.
            for (all[count..n]) |cand| if (cand.counters) {
                all[try self.draw(count)] = cand;
            };
            @memcpy(candidates[0..count], all[0..count]);
            prompt = self.duel.challenge_text(barb) orelse "";
        }
        var choices: [9]dialogue_mod.Choice = undefined;
        for (0..count) |i| choices[i] = .{ .text = candidates[i].text, .action = candidates[i].entity.to_int() };
        const lines = self.duel.config.fallbacks;
        if (lines.len > 0) {
            // The fumble count rotates the jokes, so successive rounds offer new ones and the
            // rotation rewinds with the world (D-076). An attacker gets one: a flub that hands
            // the opponent the round and the next attack, so the player can hear a new barb.
            const offered: usize = if (self.player_attacks()) FLUBS_OFFERED else JOKES_OFFERED;
            const first = self.duel.fumbles(self.player) * JOKES_OFFERED;
            for (0..@min(offered, lines.len)) |k| {
                const index = (first + k) % lines.len;
                choices[count] = .{ .text = lines[index], .action = JOKE_ACTION + @as(u32, @intCast(index)) };
                count += 1;
            }
        }
        if (count == 0) return;
        _ = try vm.open_generated_dialogue(foe, prompt, choices[0..count]);
    }

    /// The text of a comeback, by its entity.
    fn reply_line(self: *const Bout, reply_ent: EntityId) []const u8 {
        for (self.duel.config.pairs, 0..) |pair, p| {
            if (self.duel.reply(p) == reply_ent) return pair.reply;
        }
        return "";
    }

    /// What `foe` says with no comeback: its own `stumped` line, picked by its fumble count
    /// (raised by the round, so it rewinds with the world), or a shared fallback line.
    fn stumped_line(self: *const Bout, foe: EntityId) []const u8 {
        for (self.decl.stumped) |st| {
            if (st.fighter != foe or st.lines.len == 0) continue;
            return st.lines[(self.duel.fumbles(foe) + st.lines.len - 1) % st.lines.len];
        }
        return self.spoken_fallback(foe);
    }

    fn spoken_fallback(self: *const Bout, foe: EntityId) []const u8 {
        const lines = self.duel.config.fallbacks;
        if (lines.len == 0) return "...";
        return lines[(self.duel.fumbles(foe) + lines.len - 1) % lines.len];
    }

    /// Resolves the player's choice and sets up the next round. `buf` holds the points line.
    pub fn choose(self: *Bout, vm: *VM, action: u32, buf: []u8) !Result {
        const foe = self.opponent() orelse return .{};
        const foe_name = self.world.get_entity_name(foe) orelse "";
        var name_buf: [48]u8 = undefined;
        const name = dialogue_panel.entity_name(self.world, foe, &name_buf) orelse "The opponent";
        const joke: ?[]const u8 = if (action >= JOKE_ACTION and action - JOKE_ACTION < self.duel.config.fallbacks.len)
            self.duel.config.fallbacks[action - JOKE_ACTION]
        else
            null;
        const picked = if (action == 0 or joke != null) EntityId.none else EntityId.from_int(action);
        const player_led = self.player_attacks();

        var said: []const u8 = "";
        var player_said: []const u8 = "";
        var barb: EntityId = undefined;
        var round: duel_mod.Round = undefined;
        if (player_led and joke != null) {
            // A flub concedes the round (D-082): the opponent scores and attacks next.
            barb = .none;
            player_said = joke.?;
            round = try self.duel.concede(self.player, foe);
        } else if (player_led) {
            // The opponent answers the player's barb with what it knows; a real answer teaches
            // the player that comeback (D-078).
            barb = picked;
            player_said = self.duel.challenge_text(barb) orelse "";
            try self.world.remember(self.player, self.thrown_rel, barb.to_int(), 0);
            const reply = self.duel.answer(foe, barb);
            round = try self.duel.resolve_round(self.player, foe, barb, reply);
            said = if (reply != .none) (self.duel.reply_text(barb) orelse "") else self.stumped_line(foe);
        } else {
            const raw = self.world.get_property(self.player, self.challenge_rel) orelse return .{};
            barb = EntityId.from_int(raw);
            round = try self.duel.resolve_round(foe, self.player, barb, picked);
            player_said = if (joke) |line| line else if (picked == .none) self.spoken_fallback(self.player) else self.reply_line(picked);
        }
        const player_won_round = if (player_led) joke == null and !round.parried else round.parried;

        var result = Result{};
        result.add(self.world.get_entity_name(self.player) orelse "", player_said);
        result.add(foe_name, said);
        if (round.winner) |winner| {
            self.clear();
            result.winner = winner;
            result.loser = if (winner == self.player) foe else self.player;
            return result;
        }

        // The round's winner attacks next, except that a master always attacks and a player
        // with no barb left to throw must defend. An opponent who attacks presses on with its
        // next barb, never the answer to the last one.
        var left: [64]duel_mod.Candidate = undefined;
        if (player_won_round and !self.is_master(foe) and self.usable_barbs(vm, &left) > 0) {
            try self.world.remember(self.player, self.attacking_rel, 1, 0);
        } else {
            _ = self.world.forget(self.player, self.attacking_rel, null);
            try self.attack_with(try self.next_barb(foe));
        }

        result.add("", if (player_won_round) "Your point." else "Their point.");
        result.add("", std.fmt.bufPrint(buf, "Points: you {d}, {s} {d}.", .{ self.duel.advantage(self.player), name, self.duel.advantage(foe) }) catch "");
        return result;
    }
};
