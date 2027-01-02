//! The Studio's play module (P47-06, D-195): the engine's own browser runtime with one deck that
//! runs whatever package the page hands it. It is a module apart from the Studio's checker, so a
//! game that crashes or runs out of memory takes down only the play window, never the editor
//! the author fixes it from (D-192 item 5). It carries no compiler work of its own: the Studio
//! module builds the package, and the package already holds every included script and art
//! sheet, so this module reads no files and decodes no PNG (D-151).
const std = @import("std");
const bespoke = @import("bespoke");
const wasm = bespoke.wasm;

const allocator = std.heap.wasm_allocator;

/// The package the page last handed over. It stays until the next hand-over, so the runtime's
/// own reload (`wasm_init` again, as Run does after an edit or to restart) finds it.
var handed: []u8 = &.{};
/// Why the last load failed, as the error's name; empty after a load that worked.
var failure: []const u8 = "";

/// A buffer of `len` bytes for the page to fill with a package; it replaces the last one.
export fn play_alloc(len: usize) ?[*]u8 {
    if (handed.len > 0) allocator.free(handed);
    handed = &.{};
    const buf = allocator.alloc(u8, len) catch return null;
    handed = buf;
    return buf.ptr;
}

/// The name of the error that stopped the last `wasm_init`, for the play window's requester.
export fn play_failure_ptr() [*]const u8 {
    return failure.ptr;
}

export fn play_failure_len() usize {
    return failure.len;
}

/// The running game, for the Facts panel (P47-09, D-205). The deck's `load` gets the runtime,
/// which lives in the module's one global for as long as the game runs; `live` is cleared
/// while a load is under way and set once it succeeds.
var running: ?*wasm.WasmRuntime = null;
var live = false;
var facts_text: std.ArrayList(u8) = .empty;
var stage_json: std.ArrayList(u8) = .empty;

fn write_json_str(out: *std.ArrayList(u8), s: []const u8) void {
    out.append(allocator, '"') catch return;
    for (s) |c| {
        switch (c) {
            '"' => out.appendSlice(allocator, "\\\"") catch return,
            '\\' => out.appendSlice(allocator, "\\\\") catch return,
            '\n' => out.appendSlice(allocator, "\\n") catch return,
            '\r' => out.appendSlice(allocator, "\\r") catch return,
            '\t' => out.appendSlice(allocator, "\\t") catch return,
            else => {
                if (c < 0x20) {
                    out.print(allocator, "\\u{x:0>4}", .{c}) catch return;
                } else {
                    out.append(allocator, c) catch return;
                }
            },
        }
    }
    out.append(allocator, '"') catch return;
}

/// Stage UI and party state as JSON (`play_stage_ptr`) for Studio Play's Stage drawer (P70-03).
export fn play_stage() usize {
    stage_json.clearRetainingCapacity();
    const rt = running orelse return 0;
    if (!live) return 0;
    const prog = rt.compiled_program() orelse return 0;
    const world = rt.active_world();
    const frame = rt.capture();
    const active_vs = bespoke.display.active_verbset(prog.verbsets.items, frame);
    const active_vs_entity: bespoke.EntityId = if (active_vs) |vs| vs.entity else .none;
    const verbs_rel = world.lookup_relation(bespoke.command.VERBS_RELATION);
    const usable_rel = world.lookup_relation(bespoke.command.USABLE_RELATION);
    const scene_id = rt.virtual_machine().current_scene orelse .none;
    const scene_name: []const u8 = if (scene_id != .none) (world.get_entity_name(scene_id) orelse "") else "";
    const player_name: []const u8 = if (rt.player_entity != .none) (world.get_entity_name(rt.player_entity) orelse "") else "";

    var selected_tool: []const u8 = "";
    if (rt.selected_item != .none) {
        for (frame.entities[0..frame.entity_count]) |e| {
            if (e.entity == rt.selected_item and e.usable) {
                selected_tool = world.get_entity_name(e.entity) orelse "";
                break;
            }
        }
    }

    stage_json.appendSlice(allocator, "{\"scene\":") catch return 0;
    write_json_str(&stage_json, scene_name);
    stage_json.appendSlice(allocator, ",\"player\":") catch return 0;
    write_json_str(&stage_json, player_name);
    stage_json.print(allocator, ",\"hud_hidden\":{s},\"active_verbset\":", .{if (frame.hud_hidden) "true" else "false"}) catch return 0;
    write_json_str(&stage_json, if (active_vs_entity != .none) (world.get_entity_name(active_vs_entity) orelse "") else "");
    stage_json.appendSlice(allocator, ",\"selected_tool\":") catch return 0;
    write_json_str(&stage_json, selected_tool);

    stage_json.appendSlice(allocator, ",\"verbsets\":[") catch return 0;
    for (prog.verbsets.items, 0..) |vs, vi| {
        if (vi > 0) stage_json.append(allocator, ',') catch return 0;
        const vs_name = world.get_entity_name(vs.entity) orelse "";
        const is_on = if (verbs_rel) |rel| world.has_fact(vs.entity, rel, null) else false;
        stage_json.appendSlice(allocator, "{\"name\":") catch return 0;
        write_json_str(&stage_json, vs_name);
        stage_json.print(allocator, ",\"active\":{s},\"verbs\":[", .{if (is_on) "true" else "false"}) catch return 0;
        for (vs.verbs, 0..) |v, j| {
            if (j > 0) stage_json.append(allocator, ',') catch return 0;
            stage_json.appendSlice(allocator, "{\"cue\":") catch return 0;
            write_json_str(&stage_json, v.cue);
            stage_json.appendSlice(allocator, ",\"label\":") catch return 0;
            write_json_str(&stage_json, v.label);
            stage_json.appendSlice(allocator, ",\"word\":") catch return 0;
            write_json_str(&stage_json, v.word);
            stage_json.print(allocator, ",\"at_range\":{s}}}", .{if (v.at_range) "true" else "false"}) catch return 0;
        }
        stage_json.appendSlice(allocator, "]}") catch return 0;
    }

    // Collect actors stably: active party first, then current scene entities, then static party members.
    var actor_buf: [64]bespoke.EntityId = undefined;
    var actor_count: usize = 0;
    var party_buf: [bespoke.display.MAX_PARTY_MEMBERS]bespoke.EntityId = undefined;
    const party = bespoke.host.active_party(world, prog, &party_buf);
    for (party) |e| {
        if (actor_count < actor_buf.len and std.mem.indexOfScalar(bespoke.EntityId, actor_buf[0..actor_count], e) == null) {
            actor_buf[actor_count] = e;
            actor_count += 1;
        }
    }
    for (frame.entities[0..frame.entity_count]) |e| {
        if (actor_count < actor_buf.len and std.mem.indexOfScalar(bespoke.EntityId, actor_buf[0..actor_count], e.entity) == null) {
            actor_buf[actor_count] = e.entity;
            actor_count += 1;
        }
    }
    for (prog.party.items) |e| {
        if (actor_count < actor_buf.len and std.mem.indexOfScalar(bespoke.EntityId, actor_buf[0..actor_count], e) == null) {
            actor_buf[actor_count] = e;
            actor_count += 1;
        }
    }

    stage_json.appendSlice(allocator, "],\"actors\":[") catch return 0;
    for (actor_buf[0..actor_count], 0..) |actor, ai| {
        if (ai > 0) stage_json.append(allocator, ',') catch return 0;
        const aname = world.get_entity_name(actor) orelse "?";
        var ascene: []const u8 = "";
        if (rt.spatial.agents.get(actor)) |ag| {
            if (rt.spatial.graph.get_waypoint(ag.current_wp)) |wp| {
                ascene = world.get_entity_name(wp.room) orelse "";
            }
        }
        const in_party = std.mem.indexOfScalar(bespoke.EntityId, party, actor) != null;
        const is_active = actor == rt.player_entity;
        const is_usable = if (usable_rel) |rel| world.has_fact(actor, rel, null) else false;
        const is_tool = is_usable and rt.selected_item == actor;
        stage_json.appendSlice(allocator, "{\"name\":") catch return 0;
        write_json_str(&stage_json, aname);
        stage_json.appendSlice(allocator, ",\"scene\":") catch return 0;
        write_json_str(&stage_json, ascene);
        stage_json.print(allocator, ",\"in_party\":{s},\"active\":{s},\"usable\":{s},\"tool\":{s}}}", .{
            if (in_party) "true" else "false",
            if (is_active) "true" else "false",
            if (is_usable) "true" else "false",
            if (is_tool) "true" else "false",
        }) catch return 0;
    }
    stage_json.appendSlice(allocator, "]}") catch return 0;
    return stage_json.items.len;
}

export fn play_stage_ptr() [*]const u8 {
    return stage_json.items.ptr;
}

var toggle_buf: [256]u8 = undefined;

/// Fixed scratch buffer for toggle names so callers never overwrite `handed` via `play_alloc`.
export fn play_toggle_ptr() [*]u8 {
    return &toggle_buf;
}

export fn play_toggle_cap() usize {
    return toggle_buf.len;
}

/// Non-destructive Stage preview/testing toggles (P70-03):
/// kind 0 = toggle Verbs(<name>) (empty name clears all verbsets back to stock)
/// kind 1 = toggle HudHidden(<scene>)
/// kind 2 = toggle InParty(<actor>)
/// kind 3 = switch active player to party member <actor>
/// kind 4 = toggle Usable(<actor>)
/// kind 5 = arm/disarm usable <actor> as active USE tool
export fn play_stage_toggle(kind: u8, ptr: [*]const u8, len: usize) u8 {
    const rt = running orelse return 0;
    if (!live) return 0;
    const prog = rt.compiled_program() orelse return 0;
    const world = rt.active_world();
    const name = ptr[0..len];

    switch (kind) {
        0 => {
            const rel = world.intern_relation(bespoke.command.VERBS_RELATION, .set) catch return 0;
            if (name.len == 0) {
                for (prog.verbsets.items) |vs| _ = world.forget(vs.entity, rel, null);
            } else {
                const target = world.lookup_entity(name) orelse return 0;
                const was_on = world.has_fact(target, rel, null);
                for (prog.verbsets.items) |vs| _ = world.forget(vs.entity, rel, null);
                if (!was_on) world.remember(target, rel, 0, 0) catch return 0;
            }
            rt.active_custom_verb = 0;
        },
        1 => {
            const scene = if (name.len > 0) (world.lookup_entity(name) orelse return 0) else (rt.virtual_machine().current_scene orelse return 0);
            const rel = world.intern_relation(bespoke.command.HUD_HIDDEN_RELATION, .set) catch return 0;
            if (world.has_fact(scene, rel, null)) {
                _ = world.forget(scene, rel, null);
            } else {
                world.remember(scene, rel, 0, 0) catch return 0;
            }
        },
        2 => {
            const actor = world.lookup_entity(name) orelse return 0;
            const first_party_edit = world.lookup_relation(bespoke.host.IN_PARTY_RELATION) == null;
            const rel = world.intern_relation(bespoke.host.IN_PARTY_RELATION, .set) catch return 0;
            if (first_party_edit) {
                if (prog.party.items.len > 0) {
                    for (prog.party.items) |m| world.remember(m, rel, 0, 0) catch return 0;
                } else if (prog.player != .none) {
                    world.remember(prog.player, rel, 0, 0) catch return 0;
                } else if (rt.player_entity != .none) {
                    world.remember(rt.player_entity, rel, 0, 0) catch return 0;
                }
            }
            if (world.has_fact(actor, rel, null)) {
                _ = world.forget(actor, rel, null);
            } else {
                world.remember(actor, rel, 0, 0) catch return 0;
            }
            rt.bind();
            if (bespoke.host.reconcile_party_player(&rt.vm, prog, rt.player_entity) catch null) |next| {
                rt.player_entity = next;
                rt.selected_item = .none;
                rt.approach = null;
            }
        },
        3 => {
            const actor = world.lookup_entity(name) orelse return 0;
            var party_buf: [bespoke.display.MAX_PARTY_MEMBERS]bespoke.EntityId = undefined;
            const members = bespoke.host.active_party(world, prog, &party_buf);
            const idx = std.mem.indexOfScalar(bespoke.EntityId, members, actor) orelse return 0;
            _ = rt.switch_member(idx) catch return 0;
        },
        4 => {
            const actor = world.lookup_entity(name) orelse return 0;
            const rel = world.intern_relation(bespoke.command.USABLE_RELATION, .set) catch return 0;
            if (world.has_fact(actor, rel, null)) {
                _ = world.forget(actor, rel, null);
                if (rt.selected_item == actor) rt.selected_item = .none;
            } else {
                world.remember(actor, rel, 0, 0) catch return 0;
            }
        },
        5 => {
            const actor = world.lookup_entity(name) orelse return 0;
            const rel = world.lookup_relation(bespoke.command.USABLE_RELATION) orelse return 0;
            if (!world.has_fact(actor, rel, null)) return 0;
            if (rt.selected_item == actor) {
                rt.selected_item = .none;
                rt.set_banner("Tool put away.");
            } else {
                rt.selected_item = actor;
                rt.active_verb = .use_with;
                var msg_buf: [80]u8 = undefined;
                rt.set_banner(std.fmt.bufPrint(&msg_buf, "Use {s} on what? Right-click to cancel.", .{name}) catch "Use on what?");
            }
        },
        else => return 0,
    }
    rt.bind();
    rt.render_frame();
    return 1;
}

/// The game's live facts as text in a buffer the page reads (`play_facts_ptr`): one per line,
/// `relation<TAB>subject<TAB>object`, the object a name or a number, empty for a one-place
/// fact. Bookkeeping relations (`#`, D-180) are left out. Returns the length, 0 when no game
/// is running or the buffer cannot grow.
export fn play_facts() usize {
    facts_text.clearRetainingCapacity();
    const rt = running orelse return 0;
    if (!live) return 0;
    const world = rt.active_world();
    var it = world.query(null, null, null);
    while (it.next()) |fact| {
        const meta = world.get_relation_meta(fact.relation) orelse continue;
        if (bespoke.reserved.is_bookkeeping(meta.name)) continue;
        const subject = world.get_entity_name(fact.subject) orelse "?";
        var number: [16]u8 = undefined;
        const object: []const u8 = switch (meta.object_kind) {
            .number => std.fmt.bufPrint(&number, "{d}", .{@as(i32, @bitCast(fact.object_or_value))}) catch "",
            else => if (fact.object_or_value == 0) "" else world.get_entity_name(bespoke.EntityId.from_int(fact.object_or_value)) orelse "",
        };
        facts_text.print(allocator, "{s}\t{s}\t{s}\n", .{ meta.name, subject, object }) catch return 0;
    }
    return facts_text.items.len;
}

export fn play_facts_ptr() [*]const u8 {
    return facts_text.items.ptr;
}

fn load(rt: *wasm.WasmRuntime) anyerror!void {
    live = false;
    running = rt;
    failure = "";
    if (handed.len == 0) {
        failure = "NoPackage";
        return error.NoPackage;
    }
    rt.load_package_bytes(handed) catch |err| {
        failure = @errorName(err);
        return err;
    };
    live = true;
}

// ------------------------------------------------------------ the text page (P47-07, D-207)
//
// An exported game in `bespoke init`'s text shell (D-191) runs deck 1: the handed package with
// the text template's transcript, scene name, and typed-command turn, as `text_web.zig.tmpl`
// writes them, minus that template's starter intro line. The shell reads these exports.

var interpreter: bespoke.command.Interpreter = .{};
var output: [8192]u8 = undefined;
var output_len: usize = 0;
var scene_buf: [128]u8 = undefined;
var scene_len: usize = 0;

export fn game_text_ptr() [*]const u8 {
    return &output;
}
export fn game_text_len() usize {
    return output_len;
}
export fn game_text_clear() void {
    output_len = 0;
}
export fn game_scene_ptr() [*]const u8 {
    return &scene_buf;
}
export fn game_scene_len() usize {
    return scene_len;
}
export fn game_has_picture() u8 {
    return 1;
}

fn append(comptime fmt: []const u8, args: anytype) void {
    const line = std.fmt.bufPrint(output[output_len..], fmt ++ "\n", args) catch return;
    output_len += line.len;
}

fn update_scene(rt: *wasm.WasmRuntime) void {
    const world = rt.active_world();
    const scene = rt.virtual_machine().current_scene orelse {
        scene_len = 0;
        return;
    };
    const text = world.display_text(scene) orelse world.get_entity_name(scene) orelse "";
    scene_len = @min(text.len, scene_buf.len);
    @memcpy(scene_buf[0..scene_len], text[0..scene_len]);
}

fn load_text(rt: *wasm.WasmRuntime) anyerror!void {
    try load(rt);
    interpreter = .{};
    output_len = 0;
    update_scene(rt);
}

fn after_text_tick(rt: *wasm.WasmRuntime) anyerror!void {
    update_scene(rt);
    var lines: [16]bespoke.host.SpeechLine = undefined;
    const count = bespoke.host.speech_lines(rt.active_world(), rt.virtual_machine(), &lines);
    for (lines[0..count]) |line| {
        if (std.mem.eql(u8, line.speaker, "Scene")) {
            append("{s}", .{line.text});
        } else append("{s}: {s}", .{ line.speaker, line.text });
    }
}

fn typed_text(rt: *wasm.WasmRuntime, line: []const u8) anyerror!void {
    _ = rt.compiled_program() orelse return;
    const actor = rt.player() orelse return;
    var reply_buf: [256]u8 = undefined;
    const reply = try rt.run_turn(&interpreter, actor, line, &reply_buf);
    if (reply.text) |text| {
        append("{s}", .{text});
        rt.set_banner(text);
    }
    if (reply.turn) {
        try rt.step_tick();
        var guard: usize = 0;
        while (rt.spatial_system().is_moving(actor) and guard < 256) : (guard += 1) {
            try rt.step_tick();
        }
    }
    update_scene(rt);
}

/// The menu loaded a saved game: the transcript says so, and the header names the room.
fn loaded_text(rt: *wasm.WasmRuntime, reply: []const u8) anyerror!void {
    append("{s}", .{reply});
    update_scene(rt);
}

comptime {
    wasm.export_runtime(&[_]wasm.Deck{
        // Deck 0, the Play window: the command bar as `bespoke init` games have it (D-057), so a
        // typed game plays here too, under the author's developer HUD (D-333).
        .{ .title = "STUDIO PLAY", .load = load, .command_bar = true, .dev_hud = true },
        // Deck 1, the text page (D-207).
        .{ .title = "STUDIO TEXT", .load = load_text, .after_tick = after_text_tick, .on_typed = typed_text, .on_load = loaded_text, .stage_chrome = false, .keyed = false },
        // Deck 2, the exported stage page: a player's, so it opens without the developer HUD (D-396).
        .{ .title = "STUDIO STAGE", .load = load, .command_bar = true, .keyed = false },
    });
}
