//! The Lamplighter's Round (P46-05): an original proof drawn entirely from imported PNG art.
//!
//! At dusk Nell lights the lamps of Tallow Lane and Market Steps before Constable Pike walks his
//! round. Hobb the chandler gives her a taper, the oil cask fills her can, and one fill lights
//! one lamp, so she returns to the cask before crossing to the market.
//!
//! The script and its PNG files live in `proofs/scripts/lamplighter/`. The build compiles them with
//! `bespoke compile` into the package embedded here (D-156), so the desktop window, the headless
//! golden, and the browser deck all load the same package, and nothing at run time decodes PNG
//! (D-151). Backdrops, people, and the oil cask are declared sprites the engine draws; the
//! lamps change art when lit, which declared sprites do not do, so this proof's theme picks the
//! lamp sheet's dark or lit frame from the shared status (D-041). That choice lives here, not in
//! the engine (D-031).
const std = @import("std");
const bespoke = @import("bespoke");
const golden = @import("golden_digest.zig");
const art = @import("art.zig");
const host = bespoke.host;
const image = bespoke.image;
const r = bespoke.display.renderer;

/// The compiled package: script, palette, images, and sprites.
pub const PACKAGE = @embedFile("lamplighter_bspk");
/// The script as written, for tools that read scene headers from text (the render golden).
pub const SCRIPT = @embedFile("scripts/lamplighter/lamplighter.bespoke");

pub const LANE = "Tallow Lane";
pub const STEPS = "Market Steps";

/// The archway at the lane's end and the foot of the market steps join the two streets.

/// The streets' layout, doorways, starts, and LOOK texts are the script's room blocks
/// (P50-18, D-214, D-215); the proof starts it as every host does.

// --- Presentation -------------------------------------------------------------------------

// The lamps are sprites whose looks the script picks (D-181); the theme only adds a footer.

fn footer(frame: *const bespoke.RenderFrame) ?r.FooterHint {
    _ = frame;
    return .{ .text = "TALK to Hobb | USE the cask, then a lamp | walk through the archway" };
}

pub const theme = r.Theme{ .footer = footer, .soundtrack = &art.soundtrack };

// --- The round, as a list of moves ---------------------------------------------------------

pub const Move = union(enum) {
    /// A heading in the transcript: the story's beginning, middle, and end.
    chapter: []const u8,
    walk: []const u8,
    cue: struct { name: []const u8, target: []const u8 },
    /// Ticks with nothing done, for lines that come on their own.
    wait: u8,
};

/// The round from dusk to nightfall, with the refusals a first-time player meets: the oil before
/// asking Hobb, a jackdaw in the market lamp, and a can that needs filling twice.
pub const ROUND = [_]Move{
    .{ .chapter = "Dusk" },
    .{ .wait = 4 },
    .{ .walk = "Doorstep" },
    .{ .cue = .{ .name = "LooksAt", .target = "OilCan" } },
    .{ .cue = .{ .name = "Uses", .target = "OilCask" } },
    .{ .cue = .{ .name = "TalksTo", .target = "Hobb" } },
    .{ .cue = .{ .name = "Uses", .target = "OilCask" } },
    .{ .cue = .{ .name = "LooksAt", .target = "OilCan" } },
    .{ .walk = "LanePost" },
    .{ .cue = .{ .name = "Uses", .target = "LaneLamp" } },
    .{ .cue = .{ .name = "LooksAt", .target = "OilCan" } },
    .{ .chapter = "Mrs Jessop" },
    .{ .walk = "Doorstep" },
    .{ .cue = .{ .name = "Uses", .target = "OilCask" } },
    .{ .walk = "LaneEnd" },
    .{ .walk = "StepsPost" },
    .{ .cue = .{ .name = "Uses", .target = "StepsLamp" } },
    .{ .walk = "FountainSide" },
    .{ .cue = .{ .name = "TalksTo", .target = "Pike" } },
    .{ .walk = "StepsFoot" },
    .{ .walk = "Doorstep" },
    .{ .cue = .{ .name = "TalksTo", .target = "Hobb" } },
    .{ .walk = "LaneEnd" },
    .{ .walk = "StepsPost" },
    .{ .cue = .{ .name = "Uses", .target = "StepsLamp" } },
    .{ .chapter = "Nightfall" },
    .{ .cue = .{ .name = "Uses", .target = "StepsLamp" } },
    .{ .wait = 12 },
    .{ .cue = .{ .name = "TalksTo", .target = "Pike" } },
};

/// A world loaded from the package, staged, and started.
const Round = struct {
    world: bespoke.World,
    spatial: bespoke.SpatialSystem,
    compiled: bespoke.CompiledProgram,
    vm: bespoke.VM,
    nell: bespoke.EntityId,

    fn init(self: *Round, allocator: std.mem.Allocator) !void {
        self.world = try bespoke.World.init(allocator, bespoke.world.DEFAULT_ARENA_SIZE);
        errdefer self.world.deinit();
        self.spatial = bespoke.SpatialSystem.init(allocator);
        errdefer self.spatial.deinit();
        var stream: std.Io.Reader = .fixed(PACKAGE);
        self.compiled = try bespoke.load_package(allocator, &stream, &self.world, &self.spatial);
        errdefer self.compiled.deinit();
        self.vm = try host.init_vm(allocator, &self.world, &self.spatial, &self.compiled);
        errdefer self.vm.deinit();
        try host.initialize_subsystems(&self.world, &self.compiled);
        self.nell = try host.start_script(&self.world, &self.spatial, &self.vm, &self.compiled);
    }

    fn deinit(self: *Round) void {
        self.vm.deinit();
        self.compiled.deinit();
        self.spatial.deinit();
        self.world.deinit();
    }

    fn tick(self: *Round, writer: anytype) !void {
        _ = try host.tick(&self.vm, &self.compiled);
        var buf: [512]u8 = undefined;
        if (host.speech_this_tick(&self.world, &self.vm, &buf)) |line| try writer.print("  {s}\n", .{line});
    }

    /// Walks Nell to a mark in her room, ticking until she arrives, then takes a doorway there.
    fn walk(self: *Round, writer: anytype, mark: []const u8) !void {
        const here = self.spatial.get_current_waypoint(self.nell) orelse return error.NellOffStage;
        const room = self.spatial.graph.get_waypoint(here).?.room;
        const wp = self.spatial.graph.find_waypoint_in_room(room, mark) orelse return error.MarkMissing;
        try writer.print("> walk to {s}\n", .{mark});
        _ = try self.spatial.walk_to(self.nell, wp);
        var guard: usize = 0;
        while (self.spatial.is_moving(self.nell)) : (guard += 1) {
            if (guard > 60) return error.WalkStalled;
            try self.tick(writer);
        }
        if (try host.take_any_exit_here(&self.world, &self.spatial, &self.vm, &.{}, &self.compiled, self.nell)) |exit| {
            try writer.print("  (Nell goes through to {s}.)\n", .{exit.to_scene});
        }
    }

    fn act(self: *Round, writer: anytype, cue: []const u8, target: []const u8) !void {
        try writer.print("> {s} {s}\n", .{ cue, target });
        _ = try self.vm.fire_cue(&self.compiled, cue, self.nell, self.world.lookup_entity(target).?, null);
        try self.tick(writer);
        try self.tick(writer);
    }
};

/// Deterministic proof: the round from the first refusal to Pike's good night.
/// How many opaque colours the round's art uses; the transcript reports it as the palette
/// count did before art became true colour (D-166).
fn distinct_colours(allocator: std.mem.Allocator, of: bespoke.image.Art) !usize {
    var seen = std.AutoArrayHashMapUnmanaged(bespoke.image.Pixel, void).empty;
    defer seen.deinit(allocator);
    for (of.images) |img| for (img.pixels) |p| {
        if (p.a != 0) try seen.put(allocator, p, {});
    };
    return seen.count();
}

pub fn run_headless(allocator: std.mem.Allocator, writer: anytype) !void {
    try writer.writeAll("===================================================================\n");
    try writer.writeAll("          BeSpoke Engine: The Lamplighter's Round (Pixel Art)       \n");
    try writer.writeAll("  (PNG Import * Backdrops * Animated Sprites * Areas * Art by State) \n");
    try writer.writeAll("===================================================================\n\n");
    var round: Round = undefined;
    try round.init(allocator);
    defer round.deinit();
    const art_of = round.compiled.art;
    try writer.print("  (Art: {d} images, {d} colours, {d} backdrops, {d} sprites, all imported from PNG.)\n\n", .{
        art_of.images.len, try distinct_colours(allocator, art_of), art_of.backdrops.len, art_of.sprites.len,
    });
    for (ROUND) |move| switch (move) {
        .chapter => |title| try writer.print("\n[{s}]\n", .{title}),
        .walk => |mark| try round.walk(writer, mark),
        .cue => |c| try round.act(writer, c.name, c.target),
        .wait => |n| for (0..n) |_| try round.tick(writer),
    };
    var guard: usize = 0;
    const pike = round.world.lookup_entity("Pike").?;
    while (round.spatial.is_moving(pike) and guard < 60) : (guard += 1) try round.tick(writer);
    if (!round.world.has_fact(round.nell, round.world.lookup_relation("RoundDone").?, null)) return error.RoundUnfinished;
    try writer.writeAll("\n");
    try golden.final_facts(allocator, writer, &round.world);
    try writer.writeAll("\n===================================================================\n");
    try writer.writeAll("  VERIFICATION COMPLETE: dusk to nightfall, drawn from imported art. \n");
    try writer.writeAll("===================================================================\n");
}

pub const INTRO = "Dusk on Tallow Lane, and Nell Brindle is late: light both lamps before Pike walks his round. LOOK at your items to see how they stand.";

fn cue_for(verb: r.AdventureVerb) ?[]const u8 {
    return switch (verb) {
        .look_at => "LooksAt",
        .talk_to => "TalksTo",
        .use_with, .pick_up => "Uses",
        .walk => null,
    };
}

/// One window session's game logic, apart from the event loop so tests drive it as clicks do.
/// Every advance of the world, by the clock or by a click, puts what was said on the banner:
/// a click's tick is the tick its reply is spoken in.
const Play = struct {
    world: *bespoke.World,
    vm: *bespoke.VM,
    compiled: *const bespoke.CompiledProgram,
    session: *host.Session,
    window: *bespoke.display.DisplayWindow,
    nell: bespoke.EntityId,

    fn advance(self: Play) !void {
        _ = try self.session.advance();
        var buf: [512]u8 = undefined;
        if (host.speech_this_tick(self.world, self.vm, &buf)) |line| self.window.set_cue_banner(line, 300);
    }

    fn act(self: Play, cue: []const u8, target: bespoke.EntityId) !void {
        _ = try self.vm.fire_cue(self.compiled, cue, self.nell, target, null);
        try self.advance();
    }

    fn handle(self: Play, action: r.UserAction) !void {
        const frame = self.session.frame();
        switch (action) {
            .walk_player => |wp| _ = try self.session.walk_player(wp),
            .interact_actor => |a| if (cue_for(a.verb)) |cue| {
                if (a.actor_index < frame.entity_count) {
                    const who = frame.entities[a.actor_index].entity;
                    // Nell and the person she reaches face each other (D-284).
                    if (a.verb != .look_at) try host.face_each_other(self.world, self.session.spatial, self.nell, who);
                    try self.act(cue, who);
                }
            },
            .interact_hotspot => |h| if (cue_for(h.verb)) |cue| {
                if (h.hotspot_index < frame.hotspot_count) try self.act(cue, frame.hotspots[h.hotspot_index].entity);
            },
            .examine_hotspot => |i| if (i < frame.hotspot_count) try self.act("LooksAt", frame.hotspots[i].entity),
            // LOOK on a carried item: the can says whether it is full (the window already sends
            // this, and the browser fires the same cue itself).
            .interact_inventory => |it| if (it.verb == .look_at and it.item_index < frame.inventory_count) {
                try self.act("LooksAt", frame.inventory[it.item_index].entity);
            },
            else => {},
        }
    }

    fn banner(self: Play) []const u8 {
        return self.window.cue_banner_text[0..self.window.cue_banner_len];
    }
};

/// Loads the package into a world staged for play: the window and its tests start here.
const Stage = struct {
    world: bespoke.World,
    spatial: bespoke.SpatialSystem,
    compiled: bespoke.CompiledProgram,
    vm: bespoke.VM,

    fn init(self: *Stage, allocator: std.mem.Allocator) !void {
        self.world = try bespoke.World.init(allocator, bespoke.world.DEFAULT_ARENA_SIZE);
        errdefer self.world.deinit();
        self.spatial = bespoke.SpatialSystem.init(allocator);
        errdefer self.spatial.deinit();
        var stream: std.Io.Reader = .fixed(PACKAGE);
        self.compiled = try bespoke.load_package(allocator, &stream, &self.world, &self.spatial);
        errdefer self.compiled.deinit();
        self.vm = try host.init_vm(allocator, &self.world, &self.spatial, &self.compiled);
        errdefer self.vm.deinit();
        try host.initialize_subsystems(&self.world, &self.compiled);
        _ = try host.start_script(&self.world, &self.spatial, &self.vm, &self.compiled);
    }

    fn deinit(self: *Stage) void {
        self.vm.deinit();
        self.compiled.deinit();
        self.spatial.deinit();
        self.world.deinit();
    }
};

/// Native window proof. The ordinary Session supplies walking, doorways, pause, save, and rewind.
pub fn run_interactive(allocator: std.mem.Allocator, io: std.Io, stdout: anytype) !void {
    var stage: Stage = undefined;
    try stage.init(allocator);
    defer stage.deinit();
    const nell = stage.world.lookup_entity("Nell").?;

    var window = try bespoke.display.DisplayWindow.init(io, "BeSpoke Engine - The Lamplighter's Round", 1280, 720);
    defer window.deinit();
    window.set_theme(&theme);
    if (window.is_headless) return run_headless(allocator, stdout);
    try stdout.writeAll("\nThe Lamplighter's Round: click to walk; TALK to Hobb for a taper, USE the oil cask, then USE a lamp. The archway at the lane's end leads to Market Steps.\n");
    try stdout.writeAll("Pause/save/load, single-step, scrub, rewind, debug, and console use the standard engine controls.\n\n");

    var bridge = bespoke.DisplayBridge.init();
    bridge.set_status_hook(art.capture_status);
    bridge.attach_audio_bridge(window.audio_bridge);
    bridge.set_active_character(nell);
    var session = try host.Session.init(allocator, &stage.world, &stage.spatial, &stage.vm, &stage.compiled, &bridge, &window);
    defer session.deinit();
    session.player = nell;
    window.set_cue_banner(INTRO, 300);
    const p = Play{ .world = &stage.world, .vm = &stage.vm, .compiled = &stage.compiled, .session = &session, .window = &window, .nell = nell };

    while (true) {
        const action = window.poll_events(session.frame());
        if (action == .quit) break;
        if (!(try session.handle_common(action))) try p.handle(action);
        if (action != .none and action != .step_tick and action != .toggle_pause) session.refresh();
        if (session.tick_due()) try p.advance();
        session.render();
        bespoke.display.renderer.c.SDL_Delay(16);
    }
}

test "P46-05: clicks in the window act and their replies reach the banner" {
    const allocator = std.testing.allocator;
    var stage: Stage = undefined;
    try stage.init(allocator);
    defer stage.deinit();
    var window = try bespoke.display.DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer window.deinit();
    window.set_theme(&theme);
    var bridge = bespoke.DisplayBridge.init();
    bridge.set_status_hook(art.capture_status);
    const nell = stage.world.lookup_entity("Nell").?;
    bridge.set_active_character(nell);
    var session = try host.Session.init(allocator, &stage.world, &stage.spatial, &stage.vm, &stage.compiled, &bridge, &window);
    defer session.deinit();
    session.player = nell;
    const p = Play{ .world = &stage.world, .vm = &stage.vm, .compiled = &stage.compiled, .session = &session, .window = &window, .nell = nell };

    const index = struct {
        fn actor(pl: Play, name: []const u8) usize {
            const f = pl.session.frame();
            for (f.entities[0..f.entity_count], 0..) |e, i| if (std.mem.eql(u8, e.get_name(), name)) return i;
            unreachable;
        }
        /// A prop by the name players read ("Oil Cask"): the room block names its hotspot by the
        /// identifier, whose display name is that text (P50-18).
        fn prop(pl: Play, name: []const u8) usize {
            const f = pl.session.frame();
            for (f.hotspots[0..f.hotspot_count], 0..) |h, i| {
                var buf: [64]u8 = undefined;
                const shown = bespoke.display.dialogue_panel.entity_name(pl.world, h.entity, &buf) orelse h.get_name();
                if (std.mem.eql(u8, shown, name) or std.mem.eql(u8, h.get_name(), name)) return i;
            }
            unreachable;
        }
    };
    const item = struct {
        fn at(pl: Play, name: []const u8) usize {
            const f = pl.session.frame();
            for (f.inventory[0..f.inventory_count], 0..) |it, i| if (std.mem.eql(u8, it.get_name(), name)) return i;
            unreachable;
        }
    };
    const look_can: r.UserAction = .{ .interact_inventory = .{ .verb = .look_at, .item_index = item.at(p, "OilCan") } };
    // The can is in Nell's tray from the start and says it is empty.
    try p.handle(look_can);
    try std.testing.expect(std.mem.indexOf(u8, p.banner(), "My oil can, empty") != null);
    // Hobb's oil is not Nell's to take until he has given her the taper (third hand-play).
    try p.handle(.{ .interact_hotspot = .{ .verb = .use_with, .hotspot_index = index.prop(p, "Oil Cask") } });
    try std.testing.expect(std.mem.indexOf(u8, p.banner(), "Ask before you help yourself") != null);
    try std.testing.expect(!stage.world.has_fact(nell, stage.world.lookup_relation("CanFull").?, null));
    try p.handle(.{ .interact_actor = .{ .verb = .talk_to, .actor_index = index.actor(p, "Hobb") } });
    try std.testing.expect(std.mem.indexOf(u8, p.banner(), "Here's a taper") != null);
    try p.handle(.{ .examine_hotspot = index.prop(p, "Oil Cask") });
    try std.testing.expect(std.mem.indexOf(u8, p.banner(), "Hobb's lamp oil") != null);
    try p.handle(.{ .interact_hotspot = .{ .verb = .use_with, .hotspot_index = index.prop(p, "Oil Cask") } });
    try std.testing.expect(std.mem.indexOf(u8, p.banner(), "Filled to the brim") != null);
    try p.handle(.{ .interact_inventory = .{ .verb = .look_at, .item_index = item.at(p, "OilCan") } });
    try std.testing.expect(std.mem.indexOf(u8, p.banner(), "full to the brim") != null);
    try p.handle(.{ .interact_hotspot = .{ .verb = .use_with, .hotspot_index = index.prop(p, "Lane Lamp") } });
    try std.testing.expect(std.mem.indexOf(u8, p.banner(), "Tallow Lane is lit, and my can is empty") != null);
    try p.handle(.{ .interact_inventory = .{ .verb = .look_at, .item_index = item.at(p, "OilCan") } });
    try std.testing.expect(std.mem.indexOf(u8, p.banner(), "My oil can, empty") != null);
    try std.testing.expect(art.status_of(session.frame()).lane_lamp_lit);

    // Clicks reach what is drawn: the middle of the painted window, Hobb's chest, and the lit
    // lamp's head, none of them at a spot or a mark.
    window.set_art(&stage.compiled.art);
    const f = session.frame();
    const hotspots = f.hotspots[0..f.hotspot_count];
    const people = f.entities[0..f.entity_count];
    const at = bespoke.display.renderer;
    try std.testing.expectEqual(@as(?usize, index.prop(p, "Shop Window")), at.hit_test_hotspot(57 * 4, 77 * 4, hotspots, 1280, 720, window.art));
    try std.testing.expectEqual(@as(?usize, index.prop(p, "Shop Door")), at.hit_test_hotspot(108 * 4, 70 * 4, hotspots, 1280, 720, window.art));
    try std.testing.expectEqual(@as(?usize, index.prop(p, "Lane Lamp")), at.hit_test_hotspot(201 * 4, 78 * 4, hotspots, 1280, 720, window.art));
    const hobb_feet = at.get_entity_screen_pos(index.actor(p, "Hobb"), people, 1280, 720);
    try std.testing.expectEqual(@as(?usize, index.actor(p, "Hobb")), at.hit_test_actor(hobb_feet.x, hobb_feet.y - 60, people, 1280, 720, window.art));
}

test "P60-06b, P60-06c: Market Steps hides people behind the fountain and walks round it" {
    var world = try bespoke.World.init(std.testing.allocator, bespoke.world.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = bespoke.SpatialSystem.init(std.testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(PACKAGE);
    var compiled = try bespoke.load_package(std.testing.allocator, &stream, &world, &spatial);
    defer compiled.deinit();
    const a = &compiled.art;
    const steps = world.lookup_entity(STEPS).?;
    const layer = a.layer_for(steps).?;
    // The pillar covers someone standing behind the basin (feet on row 100), not someone in
    // front of it (feet on row 117), and the open square beside it covers nobody.
    try std.testing.expect(layer.covers(a, 140, 90, 100));
    try std.testing.expect(!layer.covers(a, 140, 90, 117));
    try std.testing.expect(!layer.covers(a, 90, 90, 100));
    // Every declared walkway survives the no-go colour: eight, both ways.
    const g = &spatial.graph;
    var edges: usize = 0;
    for (g.edges.items) |e| {
        if (g.get_waypoint(e.from).?.room == steps) edges += 1;
    }
    try std.testing.expectEqual(@as(usize, 16), edges);
    // Pike's walk from beside the fountain to the steps lamp goes behind the fountain.
    const path = (try g.find_path(g.find_waypoint_in_room(steps, "FountainSide").?, g.find_waypoint_in_room(steps, "StepsPost").?, std.testing.allocator)).?;
    defer std.testing.allocator.free(path);
    try std.testing.expectEqualStrings("FountainBack", g.get_waypoint(path[1]).?.name);
    // The shortcuts a player might expect are refused: through the basin, and onto the steps
    // from their side. Climbing from the steps' front is allowed.
    const img = &a.images[layer.image];
    const no_go = [_]bespoke.image.Colour{.{ .r = 255, .g = 0, .b = 0 }};
    const w = bespoke.spatial.art_to_world;
    try std.testing.expect(bespoke.layers.line_crosses(img, &no_go, w(140, 117), w(140, 99)));
    try std.testing.expect(bespoke.layers.line_crosses(img, &no_go, w(140, 99), w(276, 58)));
    try std.testing.expect(bespoke.layers.line_crosses(img, &no_go, w(96, 104), w(276, 58)));
    try std.testing.expect(!bespoke.layers.line_crosses(img, &no_go, w(262, 114), w(276, 58)));
    // Far marks draw smaller: the hall door at half size, the front of the square at full.
    const sc = a.scaler_for(steps).?;
    try std.testing.expectEqual(@as(u16, 50), sc.percent_at(58));
    try std.testing.expect(sc.percent_at(99) < sc.percent_at(117));
}

test "P60-05: a WALK click on Market Steps' cobbles walks there, round the fountain" {
    const allocator = std.testing.allocator;
    var stage: Stage = undefined;
    try stage.init(allocator);
    defer stage.deinit();
    var window = try bespoke.display.DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer window.deinit();
    window.set_theme(&theme);
    window.set_art(&stage.compiled.art);
    var bridge = bespoke.DisplayBridge.init();
    const nell = stage.world.lookup_entity("Nell").?;
    bridge.set_active_character(nell);
    var session = try host.Session.init(allocator, &stage.world, &stage.spatial, &stage.vm, &stage.compiled, &bridge, &window);
    defer session.deinit();
    session.player = nell;
    const p = Play{ .world = &stage.world, .vm = &stage.vm, .compiled = &stage.compiled, .session = &session, .window = &window, .nell = nell };

    // Nell stands in front of the fountain.
    const steps = stage.world.lookup_entity(STEPS).?;
    const g = &stage.spatial.graph;
    try stage.vm.transition_to_scene(steps);
    _ = try stage.spatial.transition_actor(nell, steps, g.find_waypoint_in_room(steps, "FountainFront").?);
    session.refresh();
    const at = bespoke.display.renderer;
    const w = bespoke.spatial.art_to_world;

    // A click on the cobbles behind the basin: the line from the front crosses the basin, so the
    // walk goes by the marks to the one behind the fountain, then on to the point clicked.
    const t = at.walk_area_target(session.frame(), window.art, 150 * 4 + 2, 95 * 4 + 2, 1280, 720).?;
    try std.testing.expectEqualStrings("FountainBack", g.get_waypoint(t.mark).?.name);
    try std.testing.expectEqual(w(150, 95), t.spot.?);
    try std.testing.expect(!t.direct);
    window.walk_spot = .{ .spot = t.spot.?, .direct = t.direct };
    try p.handle(.{ .walk_player = t.mark });
    var ticks: usize = 0;
    while (stage.spatial.is_moving(nell) and ticks < 60) : (ticks += 1) try p.advance();
    const agent = stage.spatial.agents.get(nell).?;
    try std.testing.expectEqual(w(150, 95), agent.pos);
    try std.testing.expectEqualStrings("FountainBack", g.get_waypoint(agent.current_wp).?.name);
    try std.testing.expect(!stage.spatial.on_mark(&agent));
    // Still on Market Steps: a spot is no doorway.
    try std.testing.expectEqual(steps, g.get_waypoint(agent.current_wp).?.room);

    // A click on the steps, off the floor, goes to the cobbles at the steps' foot.
    session.refresh();
    const foot = at.walk_area_target(session.frame(), window.art, 250 * 4 + 2, 80 * 4 + 2, 1280, 720).?;
    try std.testing.expectEqual(w(250, 105), foot.spot.?);
    // A click in the message band goes to the floor's front edge, above it.
    const band = at.walk_area_target(session.frame(), window.art, 60 * 4 + 2, 140 * 4 + 2, 1280, 720).?;
    try std.testing.expectEqual(w(60, 118), band.spot.?);
}

test "P61-04: Nell walks to stand beside Pike, not on him, and the two face each other" {
    const allocator = std.testing.allocator;
    var stage: Stage = undefined;
    try stage.init(allocator);
    defer stage.deinit();
    var window = try bespoke.display.DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer window.deinit();
    window.set_theme(&theme);
    window.set_art(&stage.compiled.art);
    var bridge = bespoke.DisplayBridge.init();
    const nell = stage.world.lookup_entity("Nell").?;
    const pike = stage.world.lookup_entity("Pike").?;
    bridge.set_active_character(nell);
    var session = try host.Session.init(allocator, &stage.world, &stage.spatial, &stage.vm, &stage.compiled, &bridge, &window);
    defer session.deinit();
    session.player = nell;
    const p = Play{ .world = &stage.world, .vm = &stage.vm, .compiled = &stage.compiled, .session = &session, .window = &window, .nell = nell };

    // Nell at the steps' foot, Pike on his mark beside the fountain.
    const steps = stage.world.lookup_entity(STEPS).?;
    const g = &stage.spatial.graph;
    try stage.vm.transition_to_scene(steps);
    _ = try stage.spatial.transition_actor(nell, steps, g.find_waypoint_in_room(steps, "StepsFoot").?);
    session.refresh();
    const at = bespoke.display.renderer;
    const w = bespoke.spatial.art_to_world;
    const pike_idx = blk: {
        const f = session.frame();
        for (f.entities[0..f.entity_count], 0..) |e, i| if (e.entity == pike) break :blk i;
        unreachable;
    };

    // The spot is left of Pike (Nell comes from the left), a sprite's width at his size apart:
    // he stands at 87 percent on his mark's row (the room line's 104, snapped to 103), so his
    // footprint is 4 across and the gap 10.
    const pike_at = bespoke.spatial.world_to_art(stage.spatial.agents.get(pike).?.pos);
    try std.testing.expectEqual(@as(u32, 103), pike_at.y);
    const there = at.approach_target(session.frame(), window.art, pike_idx).?;
    try std.testing.expectEqual(bespoke.image.ArtPoint{ .x = @intCast(pike_at.x - 10), .y = @intCast(pike_at.y) }, there.at);
    const talk: r.UserAction = .{ .interact_actor = .{ .verb = .talk_to, .actor_index = pike_idx } };
    const walk = window.approach_person(session.frame(), talk, pike_idx, "Pike");
    try std.testing.expectEqual(r.UserAction{ .walk_player = there.target.mark }, walk);
    try std.testing.expect(window.approach.?.to_spot);
    try p.handle(walk);
    var ticks: usize = 0;
    while (stage.spatial.is_moving(nell) and ticks < 60) : (ticks += 1) try p.advance();
    try std.testing.expectEqual(w(there.at.x, there.at.y), stage.spatial.agents.get(nell).?.pos);
    try std.testing.expect(stage.spatial.agents.get(nell).?.pos.x != stage.spatial.agents.get(pike).?.pos.x);

    // Standing there, the verb acts at once; the window hands it back rather than walking.
    session.refresh();
    try std.testing.expectEqual(talk, window.approach_person(session.frame(), talk, pike_idx, "Pike"));
    try p.handle(talk);
    try std.testing.expectEqual(bespoke.image.Direction.right, bespoke.facing.facing(&stage.world, nell).?);
    try std.testing.expectEqual(bespoke.image.Direction.left, bespoke.facing.facing(&stage.world, pike).?);

    // A WALK click on Pike's feet lands on the edge of his footprint, not on him.
    session.refresh();
    const px: i32 = @intCast(pike_at.x);
    const py: i32 = @intCast(pike_at.y);
    const feet = at.walk_area_target(session.frame(), window.art, px * 4 + 2, py * 4 + 2, 1280, 720).?;
    const spot = bespoke.spatial.world_to_art(feet.spot.?);
    try std.testing.expect(!bespoke.walk_area.footprint(px, py, 87).covers(@intCast(spot.x), @intCast(spot.y)));
}

test "P61-01: on Tallow Lane Nell walks round Hobb's stoop to stand beside him, where it hides them both" {
    const allocator = std.testing.allocator;
    var stage: Stage = undefined;
    try stage.init(allocator);
    defer stage.deinit();
    var window = try bespoke.display.DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer window.deinit();
    window.set_theme(&theme);
    window.set_art(&stage.compiled.art);
    var bridge = bespoke.DisplayBridge.init();
    const nell = stage.world.lookup_entity("Nell").?;
    const hobb = stage.world.lookup_entity("Hobb").?;
    bridge.set_active_character(nell);
    var session = try host.Session.init(allocator, &stage.world, &stage.spatial, &stage.vm, &stage.compiled, &bridge, &window);
    defer session.deinit();
    session.player = nell;
    const p = Play{ .world = &stage.world, .vm = &stage.vm, .compiled = &stage.compiled, .session = &session, .window = &window, .nell = nell };
    session.refresh();
    const at = bespoke.display.renderer;
    const hobb_idx = blk: {
        const f = session.frame();
        for (f.entities[0..f.entity_count], 0..) |e, i| if (e.entity == hobb) break :blk i;
        unreachable;
    };

    // Hobb stands behind the stoop: his feet are above the cover's row, 97, so the layer image
    // hides his legs. From in front of the stoop, TALK walks Nell round its end to his side,
    // never through its footprint, and she stands behind it too.
    stage.spatial.agents.getPtr(nell).?.pos = bespoke.spatial.art_to_world(57, 112);
    session.refresh();
    const hobb_at = bespoke.spatial.world_to_art(stage.spatial.agents.get(hobb).?.pos);
    try std.testing.expect(hobb_at.y < 97);
    const there = at.approach_target(session.frame(), window.art, hobb_idx).?;
    try std.testing.expect(there.at.y < 97);
    const talk: r.UserAction = .{ .interact_actor = .{ .verb = .talk_to, .actor_index = hobb_idx } };
    const walk = window.approach_person(session.frame(), talk, hobb_idx, "Hobb");
    try p.handle(walk);
    try std.testing.expect(stage.spatial.agents.get(nell).?.via_left().len >= 1);
    var ticks: usize = 0;
    while (stage.spatial.is_moving(nell) and ticks < 60) : (ticks += 1) {
        try p.advance();
        const here = bespoke.spatial.world_to_art(stage.spatial.agents.get(nell).?.pos);
        const in_stoop = here.x > 34 and here.x < 80 and here.y > 94 and here.y < 100;
        try std.testing.expect(!in_stoop);
    }
    try std.testing.expectEqual(bespoke.spatial.art_to_world(there.at.x, there.at.y), stage.spatial.agents.get(nell).?.pos);
}

test "P61-05: Nell's walks route across the floor, round the fountain and round Pike's feet" {
    const allocator = std.testing.allocator;
    var stage: Stage = undefined;
    try stage.init(allocator);
    defer stage.deinit();
    var window = try bespoke.display.DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer window.deinit();
    window.set_theme(&theme);
    window.set_art(&stage.compiled.art);
    var bridge = bespoke.DisplayBridge.init();
    const nell = stage.world.lookup_entity("Nell").?;
    const pike = stage.world.lookup_entity("Pike").?;
    bridge.set_active_character(nell);
    var session = try host.Session.init(allocator, &stage.world, &stage.spatial, &stage.vm, &stage.compiled, &bridge, &window);
    defer session.deinit();
    session.player = nell;
    const p = Play{ .world = &stage.world, .vm = &stage.vm, .compiled = &stage.compiled, .session = &session, .window = &window, .nell = nell };

    const steps = stage.world.lookup_entity(STEPS).?;
    const g = &stage.spatial.graph;
    try stage.vm.transition_to_scene(steps);
    _ = try stage.spatial.transition_actor(nell, steps, g.find_waypoint_in_room(steps, "FountainFront").?);
    session.refresh();
    const at = bespoke.display.renderer;
    const wa = bespoke.walk_area;
    const w = bespoke.spatial.art_to_world;
    var areas_buf: [bespoke.image.MAX_WALK_AREAS]bespoke.image.WalkArea = undefined;
    const areas = wa.for_scene(&stage.compiled.art, steps, &areas_buf);
    // The package gave the world Market Steps' floor, so every walk there routes (D-287).
    try std.testing.expectEqual(areas.len, stage.spatial.floor_in_room(steps).?.areas.len);
    // Tallow Lane has its floor too (P61-01): seven areas round the stoop and the lamp post.
    try std.testing.expectEqual(@as(usize, 7), stage.spatial.floor_in_room(stage.world.lookup_entity(LANE).?).?.areas.len);

    // Behind the basin from in front of it: the route turns round the basin's corners and
    // never leaves the cobbles (within the world's rounding of a point, D-199), and the walk
    // holds its turns, rather than the marks' walkway.
    const t = at.walk_area_target(session.frame(), window.art, 150 * 4 + 2, 95 * 4 + 2, 1280, 720).?;
    window.walk_spot = .{ .spot = t.spot.?, .direct = t.direct };
    try p.handle(.{ .walk_player = t.mark });
    try std.testing.expect(stage.spatial.agents.get(nell).?.via_left().len >= 1);
    var ticks: usize = 0;
    while (stage.spatial.is_moving(nell) and ticks < 60) : (ticks += 1) {
        try p.advance();
        const here = bespoke.spatial.world_to_art(stage.spatial.agents.get(nell).?.pos);
        const near = wa.nearest_floor(areas, @intCast(here.x), @intCast(here.y)).?;
        try std.testing.expect(@abs(@as(i32, near.x) - @as(i32, @intCast(here.x))) <= 3 and @abs(@as(i32, near.y) - @as(i32, @intCast(here.y))) <= 2);
    }
    try std.testing.expectEqual(w(150, 95), stage.spatial.agents.get(nell).?.pos);

    // From behind Pike to in front of him, on the cobbles left of the basin: the straight line
    // runs through his feet, so the walk steps round them.
    const pike_at = bespoke.spatial.world_to_art(stage.spatial.agents.get(pike).?.pos);
    const px: i32 = @intCast(pike_at.x);
    const py: i32 = @intCast(pike_at.y);
    const feet = wa.footprint(px, py, 87);
    stage.spatial.agents.getPtr(nell).?.pos = w(@intCast(px), @intCast(py - 9));
    session.refresh();
    const across = at.walk_area_target(session.frame(), window.art, px * 4 + 2, (py + 11) * 4 + 2, 1280, 720).?;
    try std.testing.expectEqual(w(@intCast(px), @intCast(py + 11)), across.spot.?);
    window.walk_spot = .{ .spot = across.spot.?, .direct = across.direct };
    try p.handle(.{ .walk_player = across.mark });
    try std.testing.expect(stage.spatial.agents.get(nell).?.via_left().len >= 1);
    ticks = 0;
    while (stage.spatial.is_moving(nell) and ticks < 60) : (ticks += 1) {
        try p.advance();
        const here = bespoke.spatial.world_to_art(stage.spatial.agents.get(nell).?.pos);
        try std.testing.expect(!feet.covers(@intCast(here.x), @intCast(here.y)));
    }
    try std.testing.expectEqual(across.spot.?, stage.spatial.agents.get(nell).?.pos);
}

test "P46-05: the package carries the round's imported art" {
    var world = try bespoke.World.init(std.testing.allocator, bespoke.world.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = bespoke.SpatialSystem.init(std.testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(PACKAGE);
    var compiled = try bespoke.load_package(std.testing.allocator, &stream, &world, &spatial);
    defer compiled.deinit();
    const a = compiled.art;
    // Seven drawn images and both rooms' layer images (P60-06b, P61-01, D-279).
    try std.testing.expectEqual(@as(usize, 9), a.images.len);
    try std.testing.expectEqual(@as(usize, 2), a.backdrops.len);
    // Nell, Hobb, Pike, the cask, and both lamps; the lamps switch between three looks (D-181).
    try std.testing.expectEqual(@as(usize, 6), a.sprites.len);
    try std.testing.expectEqual(@as(usize, 3), a.looks.len);
    try std.testing.expectEqual(@as(u32, 3), a.find("LampSheet").?.frame_count());
    try std.testing.expect(a.backdrop_for(world.lookup_entity(LANE).?) != null);
    try std.testing.expect(a.layer_for(world.lookup_entity(STEPS).?) != null);
    try std.testing.expect(a.layer_for(world.lookup_entity(LANE).?) != null);
}
