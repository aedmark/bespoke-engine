//! The Paper Kingdom in a browser (P58-02): a text-only transcript, status line, and command
//! bridge over the engine's Wasm host. It differs from the `--template text` host in three
//! ways: there is no picture, a speaker reads by its display name, and a line that names the
//! room on stage is marked so the page can set it as a heading.
const std = @import("std");
const bespoke = @import("bespoke");
const Runtime = bespoke.wasm.WasmRuntime;

var interpreter: bespoke.command.Interpreter = .{};
// A turn settles in one call (D-270) and a room description is a dozen lines, so one turn's
// text fits with room to spare; a line past the end is dropped rather than overrunning.
var output: [16384]u8 = undefined;
var output_len: usize = 0;
var scene_buf: [128]u8 = undefined;
var scene_len: usize = 0;
var runtime_ptr: ?*Runtime = null;
/// RESTART after `game over` (D-275) reloads the page, so the opening prints as it did.
var restart_requested: bool = false;

export fn game_restart_requested() u8 {
    return @intFromBool(restart_requested);
}

/// The page sets a line that starts with this byte as a room heading. It is a control
/// character, so no line a script says can begin with it.
const HEADING_MARK: u8 = 0x01;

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
    return 0;
}

fn readTurnCount(world: *const bespoke.World) u32 {
    const rel = world.lookup_relation("#TurnCount") orelse return 0;
    const subj = world.lookup_entity("Scene") orelse return 0;
    const fact = world.find_first(subj, rel, null) orelse return 0;
    return fact.object_or_value;
}

fn writeTurnCount(world: *bespoke.World, count: u32) !void {
    const rel = try world.intern_relation_kind("#TurnCount", .property, .number);
    const subj = try world.intern_entity("Scene");
    try world.remember(subj, rel, count, 0);
}

export fn game_turn_count() u32 {
    return if (runtime_ptr) |rt| readTurnCount(rt.active_world()) else 0;
}

/// Points scored so far: one `Scored(<Milestone>)` fact each, as the script's SCORE counts them.
export fn game_score() u32 {
    const rt = runtime_ptr orelse return 0;
    const world = rt.active_world();
    const rel = world.lookup_relation("Scored") orelse return 0;
    var q = world.query(null, rel, null);
    var n: u32 = 0;
    while (q.next() != null) n += 1;
    return n;
}

fn append(comptime fmt: []const u8, args: anytype) void {
    const line = std.fmt.bufPrint(output[output_len..], fmt ++ "\n", args) catch return;
    output_len += line.len;
}

fn updateScene(rt: *Runtime) void {
    const world = rt.active_world();
    const scene = rt.virtual_machine().current_scene orelse {
        scene_len = 0;
        return;
    };
    const text = world.display_text(scene) orelse world.get_entity_name(scene) orelse "";
    scene_len = @min(text.len, scene_buf.len);
    @memcpy(scene_buf[0..scene_len], text[0..scene_len]);
}

fn setup(rt: *Runtime) !void {
    interpreter = .{};
    output_len = 0;
    runtime_ptr = rt;
    try writeTurnCount(rt.active_world(), 0);
    try afterTick(rt);
    try rt.step_tick();
    try writeTurnCount(rt.active_world(), 0);
}

fn afterTick(rt: *Runtime) !void {
    updateScene(rt);
    var lines: [32]bespoke.host.SpeechLine = undefined;
    const count = bespoke.host.speech_lines(rt.active_world(), rt.virtual_machine(), &lines);
    var line_buf: [600]u8 = undefined;
    for (lines[0..count]) |line| {
        const narrated = std.mem.eql(u8, line.speaker, "Scene");
        if (narrated and std.mem.eql(u8, line.text, scene_buf[0..scene_len])) {
            append("{c}{s}", .{ HEADING_MARK, line.text });
        } else {
            append("{s}", .{bespoke.host.format_speech_line(rt.active_world(), line, &line_buf)});
        }
    }
}

fn typed(rt: *Runtime, line: []const u8) !void {
    _ = rt.compiled_program() orelse return;
    const actor = rt.player() orelse return;
    var reply_buf: [256]u8 = undefined;
    const reply = try rt.run_turn(&interpreter, actor, line, &reply_buf);
    if (reply.ending == .restart) restart_requested = true;
    if (reply.text) |text| {
        append("{s}", .{text});
        rt.set_banner(text);
    }
    if (reply.turn) {
        try writeTurnCount(rt.active_world(), readTurnCount(rt.active_world()) + 1);
        // `step_tick` settles the turn (D-270): a move's `fire Surveys` describes the new room
        // before this returns.
        try rt.step_tick();
        var guard: usize = 0;
        while (rt.spatial_system().is_moving(actor) and guard < 256) : (guard += 1) {
            try rt.step_tick();
        }
    }
    updateScene(rt);
}

/// The menu loaded a saved game: the transcript says so, and the header names the room.
fn loaded(rt: *Runtime, reply: []const u8) !void {
    append("{s}", .{reply});
    updateScene(rt);
}

comptime {
    bespoke.wasm.export_runtime(&[_]bespoke.wasm.Deck{
        bespoke.wasm.script_deck_with("paper_kingdom", @embedFile("game_package"), .{
            .setup = setup,
            .after_tick = afterTick,
            .on_typed = typed,
            .on_load = loaded,
            .stage_chrome = false,
        }),
    });
}
