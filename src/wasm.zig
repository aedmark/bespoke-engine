//! BeSpoke Engine: WebAssembly (wasm32-freestanding) Runtime Harness & Browser Event Bridge (Phase 19, D-001, D-008, D-022)
//!
//! Compiles the pure Zig simulation spine (World, SpatialSystem, VM, Compiler, Repl)
//! to `wasm32-freestanding` with zero libc or external dependencies, drawing the desktop
//! window's frame (D-097) into a 1280x720 RGBA8888 linear-memory framebuffer for HTML5 Canvas
//! `ImageData` blitting and bridging DOM mouse, keyboard, and touch events to BeSpoke intents.
//! What is on the stage comes from the host's `Deck` table (P32-04, D-042).

const std = @import("std");
const dice_mod = @import("dice.zig");
const builtin = @import("builtin");
const world_mod = @import("world.zig");
const bytecode_mod = @import("bytecode.zig");
const vm_mod = @import("vm.zig");
const spatial_mod = @import("spatial.zig");
const compiler_mod = @import("compiler.zig");
const repl_mod = @import("repl.zig");
const host_mod = @import("host.zig");
const profile_mod = @import("profile.zig");
const package_mod = @import("package.zig");
const dialogue_mod = @import("dialogue.zig");
const command_mod = @import("command.zig");
const draft_mod = @import("draft.zig");
const hint_mod = @import("hint.zig");
const audio_mod = @import("audio.zig");
const hypervisor_mod = @import("hypervisor.zig");
pub const TemporalHypervisor = hypervisor_mod.TemporalHypervisor;
const display_mod = @import("display.zig");
const text_limits = @import("text_limits.zig");
const music_clock = @import("music_clock.zig");
/// Key codes the page sends for the state inspector's named keys: the DOM's own `keyCode`
/// values, since the runtime's key event carries one byte (D-070). Letters arrive as ASCII.
pub const InspectorKey = struct {
    pub const backspace: u8 = 8;
    pub const enter: u8 = 13;
    pub const home: u8 = 36;
    pub const left: u8 = 37;
    pub const right: u8 = 39;

    /// The desktop key a page key stands for, or null for a key the inspector does not read.
    pub fn desktop(code: u8) ?renderer.Keycode {
        return switch (code) {
            backspace => renderer.Keys.backspace,
            enter => renderer.Keys.enter,
            home => renderer.Keys.home,
            left => renderer.Keys.left,
            right => renderer.Keys.right,
            'f', 'F' => renderer.key('f'),
            else => null,
        };
    }
};
const CompiledProgram = compiler_mod.codegen.CompiledProgram;
const canvas_mod = @import("display/canvas.zig");
const dialogue_panel = @import("display/dialogue_panel.zig");
const phrase_mod = @import("phrase.zig");
const menu_mod = @import("display/menu.zig");
const ListWriter = @import("list_writer.zig").ListWriter;
const renderer = @import("display/renderer.zig");
const save_mod = @import("save.zig");
const phone_panel = @import("phone_panel.zig");
const beats_mod = @import("display/beats.zig");
const talk_mod = @import("display/talk.zig");
const balloons_mod = @import("display/balloons.zig");

pub const World = world_mod.World;
pub const EntityId = world_mod.EntityId;
pub const RelationKind = world_mod.RelationKind;
pub const SpatialSystem = spatial_mod.SpatialSystem;
pub const WaypointId = spatial_mod.WaypointId;
pub const VM = vm_mod.VM;
pub const Repl = repl_mod.Repl;

/// The browser draws the desktop window's frame at the desktop's size (D-097); the page scales
/// the canvas element to fit.
pub const CANVAS_WIDTH: i32 = 1280;
pub const CANVAS_HEIGHT: i32 = 720;
pub const FRAMEBUFFER_BYTES: usize = @intCast(CANVAS_WIDTH * CANVAS_HEIGHT * 4);
/// The footer the browser shows in place of a proof's desktop keys (D-097).
pub const BROWSER_FOOTER = "[Click]: Act | [Right-Click]: Verb | [S]: Solve | [I]: Inspect | [Space]: Pause | [N]: Step | [R]: Rewind";
/// Footer for script decks with no catalyst (Studio Play and exported games).
pub const BROWSER_FOOTER_NO_CATALYST = "[Click]: Act | [Right-Click]: Verb | [I]: Inspect | [Space]: Pause | [N]: Step | [R]: Rewind";
pub const MAX_WASM_SNAPSHOTS: usize = 32;
/// The ceiling on the browser runtime's heap (D-071). The previous fixed 2 MiB buffer could not
/// reuse freed memory; a tangent world forked again after a rewind would have leaked 256 KiB.
pub const WASM_HEAP_LIMIT: usize = 16 * 1024 * 1024;
/// Fixed arena size for a browser runtime `World`. Full multi-act scripts exceed 256 KiB of
/// interned dialogue, string storage, and facts, while 1 MiB keeps primary plus branch worlds
/// well inside `WASM_HEAP_LIMIT`.
pub const WASM_WORLD_ARENA_SIZE: usize = 1024 * 1024;

/// Fails any allocation that would take the heap past `limit`, and otherwise passes it to
/// `child`. Freed and shrunk memory is counted back, so the ceiling bounds live memory.
pub const CappedAllocator = struct {
    child: std.mem.Allocator,
    limit: usize,
    used: usize = 0,

    pub fn allocator(self: *CappedAllocator) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = free } };
    }

    fn alloc(ctx: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *CappedAllocator = @ptrCast(@alignCast(ctx));
        if (len > self.limit - self.used) return null;
        const ptr = self.child.rawAlloc(len, alignment, ret_addr) orelse return null;
        self.used += len;
        return ptr;
    }

    fn resize(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *CappedAllocator = @ptrCast(@alignCast(ctx));
        if (new_len > buf.len and new_len - buf.len > self.limit - self.used) return false;
        if (!self.child.rawResize(buf, alignment, new_len, ret_addr)) return false;
        self.used = self.used - buf.len + new_len;
        return true;
    }

    /// Like `resize`, but the child may move the memory; the ceiling counts it the same way.
    fn remap(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *CappedAllocator = @ptrCast(@alignCast(ctx));
        if (new_len > buf.len and new_len - buf.len > self.limit - self.used) return null;
        const ptr = self.child.rawRemap(buf, alignment, new_len, ret_addr) orelse return null;
        self.used = self.used - buf.len + new_len;
        return ptr;
    }

    fn free(ctx: *anyopaque, buf: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *CappedAllocator = @ptrCast(@alignCast(ctx));
        self.child.rawFree(buf, alignment, ret_addr);
        self.used -= buf.len;
    }
};

/// The most stereo frames one `wasm_audio_render` call fills (D-071).
pub const AUDIO_MAX_FRAMES: usize = 4096;
/// Backing storage for the browser's snapshot ring and staging buffer (D-238, D-331).
/// Kept out of `WasmRuntime` by value (like the framebuffer) so `WasmRuntime.init` never
/// puts a multi-megabyte temporary on the stack, while browser builds back it in static `.bss`.
pub const SnapshotStorage = struct {
    bufs: [MAX_WASM_SNAPSHOTS][SNAPSHOT_SLOT_BYTES]u8,
    scratch: [SNAPSHOT_SLOT_BYTES]u8,
};

/// The most bytes one rewinding slot holds. The slot was 8,192 for 1.0, raised to 32 KiB when the
/// largest proof deck reached 8,185 bytes (D-238), and widened to 128 KiB once full multi-act
/// scripts with open branch worlds (Signal 47 with 665 interned names and TapeLoop) exceeded
/// 32 KiB; a runtime that still overflows says so instead of dropping the moment (D-331).
pub const SNAPSHOT_SLOT_BYTES: usize = 128 * 1024;

/// The shared canvas colour (P36-02); the browser's former names live on it.
pub const RgbaColor = canvas_mod.Color;
pub const Canvas = canvas_mod.Canvas;

/// One playable scene of the browser runtime, supplied by the host (P32-04, D-042). `load`
/// builds the stage on a freshly reset world, spatial graph, and VM; `after_tick` runs after
/// every tick; `catalyst` answers the `[S]`, `[F]`, and `[G]` keys. Decks are numbered in
/// table order, and the `[1]` to `[9]` keys switch between them.
const NO_DECK_BACKGROUND = RgbaColor{ .r = 28, .g = 32, .b = 40 };

pub const Deck = struct {
    title: []const u8,
    background: RgbaColor = RgbaColor{ .r = 28, .g = 32, .b = 40 },
    load: *const fn (rt: *WasmRuntime) anyerror!void,
    after_tick: ?*const fn (rt: *WasmRuntime) anyerror!void = null,
    catalyst: ?*const fn (rt: *WasmRuntime) anyerror!void = null,
    /// Resolves a choice from a host-generated dialogue: the selection's action id. Scripted
    /// choices need no hook; their fiber resumes (D-046, D-071).
    on_choice: ?*const fn (rt: *WasmRuntime, action: u32) anyerror!void = null,
    /// Runs first when a verb is used on a person or prop; returning true means the deck
    /// handled it and no cue fires (D-086). A deck uses it for host-run mechanics, such as a
    /// duel started by talking to a fencer.
    on_act: ?*const fn (rt: *WasmRuntime, verb: WasmVerb, target: EntityId) anyerror!bool = null,
    /// The cues the verbs fire; a script that answers `Talk` or `PicksUp` names them (D-071).
    cues: VerbCues = .{},
    /// Marks that lead to another scene: arriving on one moves the player there (D-094).
    exits: []const Exit = &.{},
    /// A page's own button for a deck's one-off action, such as spitting (D-095); `id` is the
    /// page's number for it. Runs between ticks, like `[S]`.
    on_action: ?*const fn (rt: *WasmRuntime, id: u8) anyerror!void = null,
    /// The proof's desktop theme (D-097): its scenery, props, people, and HUD, drawn on the
    /// browser frame as on the desktop. Null draws the engine's neutral stage.
    theme: ?*const renderer.Theme = null,
    /// The proof's status capture, which the theme reads from each frame (D-041).
    status_hook: ?display_mod.StatusHook = null,
    /// The desktop's typed-command bar (P26-03, P34-04): Enter focuses it, forwarded
    /// characters fill it, and a submitted line goes to `on_typed`.
    command_bar: bool = false,
    on_typed: ?*const fn (rt: *WasmRuntime, line: []const u8) anyerror!void = null,
    /// Runs after the menu loads a saved game, with the engine's reply, so a deck that keeps a
    /// transcript can say so and show where the player now is (P76-04, D-386). Typed RESTORE
    /// reaches `on_typed` instead.
    on_load: ?*const fn (rt: *WasmRuntime, reply: []const u8) anyerror!void = null,
    /// When false, hides the stage HUD (timeline scrubber, verb bar, status/controls bars, and
    /// canvas log) for text-first parser pages.
    stage_chrome: bool = true,
    /// The developer HUD (D-333): status line, timeline, help footer, and log. Off for games; a
    /// proof deck that demonstrates rewinding asks for it. F8 toggles it while playing.
    dev_hud: bool = false,
    /// False keeps the `[1]` to `[9]` keys from loading this deck, so a host can hold a deck
    /// that only `wasm_init` names, such as a second page kind sharing one module (D-207).
    keyed: bool = true,
};

/// A doorway between scenes, shared with desktop hosts (D-094, D-100).
pub const Exit = host_mod.Exit;

/// The cue each verb fires on a person or prop in a script deck (D-069, D-071).
pub const VerbCues = struct {
    look: []const u8 = "LooksAt",
    talk: []const u8 = "TalksTo",
    take: []const u8 = "Takes",
    use: []const u8 = "Uses",

    pub fn of(self: VerbCues, verb: WasmVerb) ?[]const u8 {
        return switch (verb) {
            .walk => null,
            .look_at => self.look,
            .talk_to => self.talk,
            .pick_up => self.take,
            .use_with => self.use,
        };
    }
};

/// A deck that runs a game's own script (P29-03, D-066). `program` is a `.bspk` package or
/// `.bespoke` source, usually embedded with `@embedFile`; a package needs no compiler work in
/// the browser. The deck ticks through `host.tick`, shows speech in the banner, and answers an
/// open dialogue with the number keys.
pub fn script_deck(comptime title: []const u8, comptime program: []const u8) Deck {
    return script_deck_with(title, program, .{});
}

/// What a script deck adds to its script (P30-05, D-069). `player` names the actor clicks and
/// verbs act for, when the script's first routine is not the protagonist. `setup` runs after the
/// script has started, for host work the desktop proof does in Zig (placing an actor, choosing
/// the opening scene). `catalyst` answers the `[S]` key; `after_tick` runs after every tick.
pub const ScriptDeckOptions = struct {
    player: ?[]const u8 = null,
    /// The banner shown when the deck loads, unless the script speaks first.
    intro: ?[]const u8 = null,
    background: RgbaColor = NO_DECK_BACKGROUND,
    setup: ?*const fn (rt: *WasmRuntime) anyerror!void = null,
    catalyst: ?*const fn (rt: *WasmRuntime) anyerror!void = null,
    after_tick: ?*const fn (rt: *WasmRuntime) anyerror!void = null,
    on_choice: ?*const fn (rt: *WasmRuntime, action: u32) anyerror!void = null,
    on_act: ?*const fn (rt: *WasmRuntime, verb: WasmVerb, target: EntityId) anyerror!bool = null,
    cues: VerbCues = .{},
    exits: []const Exit = &.{},
    on_action: ?*const fn (rt: *WasmRuntime, id: u8) anyerror!void = null,
    theme: ?*const renderer.Theme = null,
    status_hook: ?display_mod.StatusHook = null,
    command_bar: bool = false,
    on_typed: ?*const fn (rt: *WasmRuntime, line: []const u8) anyerror!void = null,
    on_load: ?*const fn (rt: *WasmRuntime, reply: []const u8) anyerror!void = null,
    stage_chrome: bool = true,
    dev_hud: bool = false,
    /// Music for a script that declares no scores, such as a proof's desktop soundtrack (D-071).
    soundtrack: ?*const audio_mod.Soundtrack = null,
};

pub fn script_deck_with(comptime title: []const u8, comptime program: []const u8, comptime options: ScriptDeckOptions) Deck {
    const Loader = struct {
        fn load(rt: *WasmRuntime) anyerror!void {
            try rt.load_program(program);
            if (options.player) |name| rt.player_entity = try rt.world.intern_entity(name);
            if (options.soundtrack) |music| {
                const scored = if (rt.script_music) |m| m.has_scores() else false;
                if (!scored) rt.audio.set_soundtrack(music);
            }
            if (options.intro) |text| {
                if (rt.banner_len == 0) rt.set_banner(text);
            }
            if (options.setup) |setup| try setup(rt);
            try host_mod.add_exit_marks(&rt.world, &rt.spatial, options.exits);
            rt.sync_audio();
        }
    };
    return .{
        .title = title,
        .background = options.background,
        .load = Loader.load,
        .catalyst = options.catalyst,
        .after_tick = options.after_tick,
        .on_choice = options.on_choice,
        .on_act = options.on_act,
        .cues = options.cues,
        .exits = options.exits,
        .on_action = options.on_action,
        .theme = options.theme,
        .status_hook = options.status_hook,
        .command_bar = options.command_bar,
        .on_typed = options.on_typed,
        .on_load = options.on_load,
        .stage_chrome = options.stage_chrome,
        .dev_hud = options.dev_hud,
    };
}

/// The cue a verb fires on a clicked person or prop in a script deck (D-069); WALK fires none.
pub fn verb_cue(verb: WasmVerb) ?[]const u8 {
    return (VerbCues{}).of(verb);
}

/// Adventure verbs selectable via mouse click, right-click cycle, or touch tap (P19-02, D-008).
pub const WasmVerb = enum(u8) {
    walk = 0,
    look_at = 1,
    talk_to = 2,
    pick_up = 3,
    use_with = 4,

    pub fn label(self: WasmVerb) []const u8 {
        return switch (self) {
            .walk => "WALK",
            .look_at => "LOOK",
            .talk_to => "TALK",
            .pick_up => "TAKE",
            .use_with => "USE",
        };
    }

    pub fn next(self: WasmVerb) WasmVerb {
        return @enumFromInt((@intFromEnum(self) + 1) % 5);
    }
};

/// Browser DOM event categories mapped by the BeSpoke Browser Event Bridge (P19-02, D-008).
pub const BrowserEventKind = enum(u8) {
    pointer_down = 0,
    pointer_move = 1,
    right_click = 2,
    key_down = 3,
    touch_start = 4,
    touch_move = 5,
    touch_end = 6,
    /// A typed character, for the command bar (P34-04); `key_code` holds it.
    char = 7,
};

/// Normalized browser input event passed from HTML5 Canvas JS listeners into Zig (P19-02).
pub const BrowserInputEvent = struct {
    kind: BrowserEventKind,
    x: i32 = 0,
    y: i32 = 0,
    key_code: u8 = 0,
    touch_points: u8 = 1,
};

/// Result of dispatching a browser input event against the simulation spine (P19-02).
/// A verb on a person or prop, held while the player walks to `wp` beside it (D-092).
pub const Approach = struct {
    verb: WasmVerb,
    /// When set, the held verb belongs to the active `verbset` (P68-01, D-319).
    custom_verb_index: ?u8 = null,
    target: EntityId,
    examine: ?[]const u8,
    wp: u16,
    asked_tick: u64,
    seen_moving: bool = false,
    /// The item in hand when the verb was given, used on the target on arrival (D-094).
    item: EntityId = .none,
    /// A walk to a floor spot beside a person (D-284): it ends on a mark the player may have
    /// stood on already, so only a stop after it was seen moving is an arrival.
    to_spot: bool = false,
};

pub const BrowserActionTag = enum(u8) {
    none = 0,
    hover_updated,
    verb_changed,
    walk_issued,
    hotspot_inspected,
    actor_interacted,
    timeline_scrubbed,
    pause_toggled,
    tick_stepped,
    rewound,
    scenario_switched,
    catalyst_triggered,
    /// A number key answered the open dialogue of a script deck (P29-03, D-066).
    dialogue_answered,
    /// A verb on a person or prop fired the script's cue (P30-05, D-069).
    cue_fired,
    /// `I` opened or closed the state inspector (P30-04, D-070).
    inspector_toggled,
    /// A note key added to the distaff, or wove its phrase (D-071).
    note_played,
    /// A key or click moved the inspector's selection, focus, or filter.
    inspector_navigated,
    /// A click, Enter, or Space dismissed a click-through message (D-080).
    message_dismissed,
    /// A click on the item tray took an item in hand, or put it away (D-094).
    item_selected,
    /// Enter focused the command bar, or a key or character edited it (P34-04).
    command_edited,
    /// The command bar submitted a line to the deck (P34-04).
    command_typed,
    /// `H` asked the engine for a hint on the banner (P48-19, D-176).
    hint_shown,
    /// A number key or a portrait made another party member the player (P50-25, D-222).
    party_switched,
};

/// Sentinel returned by `wasm_known_value` / `query_known_value` when unknown or unset.
/// Axis values are bounded to -10..+10 (P45-01).
pub const UNKNOWN_VALUE: i32 = -128;

/// The furthest a tap looks for something, in frame pixels (P76-05): past this it would act on
/// things the finger was nowhere near, whatever a page asks for.
const MAX_REACH: i32 = 96;

// =============================================================================
// 1. Pure Zig RGBA8888 Canvas Framebuffer Renderer (P19-01, D-001, D-022)
// =============================================================================

pub const CanvasPoint = struct { x: i32, y: i32 };

/// Where the stage is drawn (D-097): the desktop window's mapping (`renderer.world_to_screen`)
/// and only the current scene, as the desktop frame captures it.
pub const Projection = struct {
    room: ?EntityId = null,
    /// The camera's left edge as drawn, in canvas pixels, over a wide room (D-308).
    origin_x: i32 = 0,

    pub fn point(self: Projection, x: i32, y: i32) CanvasPoint {
        const p = renderer.world_to_screen(x, y, CANVAS_WIDTH, CANVAS_HEIGHT);
        return .{ .x = p.x - self.origin_x, .y = p.y };
    }

    pub fn shows(self: Projection, room: EntityId) bool {
        return self.room == null or self.room.? == room;
    }
};

// =============================================================================
// 2. WebAssembly Runtime & Browser Event Bridge (P19-01, P19-02, D-001, D-008)
// =============================================================================

pub const WasmRuntime = struct {
    allocator: std.mem.Allocator,
    world: World,
    spatial: SpatialSystem,
    chunk: bytecode_mod.BytecodeChunk,
    vm: VM,
    decks: []const Deck,
    deck_index: u8 = 0,
    active_verb: WasmVerb = .walk,
    active_custom_verb: u8 = 0,
    last_verbset: EntityId = .none,
    is_paused: bool = false,
    /// Display frames the page counted while the player had the game paused (D-381).
    paused_frames: u64 = 0,
    hovered_x: i32 = 0,
    hovered_y: i32 = 0,
    player_entity: EntityId = .none,
    /// A verb held while the player walks to its target (D-092); released by `step_tick`.
    approach: ?Approach = null,
    /// The item in hand from the tray (D-094): the next USE click uses it on what is clicked.
    /// Peripheral input like the active verb, so it is never saved or rewound; it drops when
    /// the player no longer carries the item.
    selected_item: EntityId = .none,
    /// Optional watched scene displayed instead of `vm.current_scene` (read-only, D-138).
    /// Peripheral view state, so it is never saved or rewound.
    watch_scene: ?EntityId = null,
    /// Hint tier tracking for repeated `[H]` presses on the same active need (P48-19).
    hint_need: EntityId = .none,
    hint_tier: u8 = 1,
    /// The compiled script of a script deck; null for decks built in Zig (D-066).
    program: ?CompiledProgram = null,
    /// The state inspector overlay (D-070). Its navigation is not World state.
    /// The state inspector overlay is open (D-070). Its focus, selection, history, and filter
    /// live on the window, as the desktop State page's do (D-059, D-097): never World state.
    inspector_open: bool = false,
    /// The run state to restore when the inspector closes.
    inspector_was_paused: bool = false,
    /// The phrase being played on the distaff, in decks whose script declares drafts (D-071).
    /// Peripheral input like a half-typed line: never saved or rewound (D-029).
    distaff: draft_mod.DistaffInput = .{},
    /// The engine synthesizer (D-071): the page pulls its samples with `wasm_audio_render`.
    audio: audio_mod.AudioBridge = .{},
    /// The script's scores as the bridge's soundtrack. Heap-allocated, because the bridge keeps
    /// a pointer to it and the runtime itself is moved after `init`.
    script_music: ?*host_mod.ScriptSoundtrack = null,
    /// A temporal hypervisor a deck attaches (D-071). While a branch is live the VM, the story,
    /// the inspector, and the audio follow the branch world; the timeline stays on the primary.
    /// Heap-allocated: it keeps a pointer to the primary World, re-pointed by `bind`.
    hypervisor: ?*TemporalHypervisor = null,

    /// Long enough for a spoken line with its speaker; drawn wrapped over two rows (D-077).
    banner_buf: [text_limits.LOG_LINE]u8 = @as([text_limits.LOG_LINE]u8, @splat(0)),
    /// The `game over` prompt has been shown for this ending (jam F10, D-351); cleared when the
    /// game is no longer over, so a RESTART or UNDO and a second ending show it again.
    game_over_shown: bool = false,
    banner_len: usize = 0,
    /// The open dialogue's speaker as a display name; the panel's rows slice into it.
    panel_name_buf: [48]u8 = undefined,
    /// Click-through messages (D-080). While any waits, it covers the dialogue panel and the
    /// number keys cannot answer the choices beneath it.
    messages: beats_mod.Beats = .{},
    max_history_tick: u64 = 0,

    // Fixed ring buffer of binary World snapshots for instant browser timeline scrubbing
    snapshot_storage: *SnapshotStorage = undefined,
    snapshot_bufs: *[MAX_WASM_SNAPSHOTS][SNAPSHOT_SLOT_BYTES]u8 = undefined,
    snapshot_scratch: *[SNAPSHOT_SLOT_BYTES]u8 = undefined,
    owns_snapshots: bool = false,
    snapshot_lens: [MAX_WASM_SNAPSHOTS]usize = @as([MAX_WASM_SNAPSHOTS]usize, @splat(0)),
    snapshot_ticks: [MAX_WASM_SNAPSHOTS]u64 = @as([MAX_WASM_SNAPSHOTS]u64, @splat(0)),
    /// Set when a moment did not fit its slot (D-238). The banner carries it to the player once,
    /// recording pauses until a load or restart clears it (D-363), and the proof-deck test fails
    /// on it, so a deck cannot ship with a silently short history.
    snapshot_overflowed: bool = false,
    snapshot_head: usize = 0,
    snapshot_count: usize = 0,
    /// How many entity names the program interned at load, and their checksum (P74-15, D-365).
    /// A moment leaves those names out and stores both numbers; a rewind lays it over the live
    /// names only when they still match, so a moment never meets another build's names.
    program_names: u32 = 0,
    program_names_crc: u32 = 0,

    /// The frame the page shows: 1280x720 RGBA8888 (D-097). Borrowed from the host in the
    /// browser build; allocated by `init` otherwise.
    framebuffer: []u8 = &.{},
    owns_framebuffer: bool = false,
    /// The desktop frame capture, the window that draws it, and the window's (empty) save
    /// list. Heap-allocated, because the runtime is moved after `init`; the window's pointers
    /// into the runtime are re-pointed before each use (`screen`).
    frame_bridge: *display_mod.DisplayBridge = undefined,
    /// Typed-command state for decks whose bar has no handler of their own (P34-04).
    command_interp: command_mod.Interpreter = .{},
    /// RESTART and UNDO after a script's `game over` (P59-05, D-275): the run as the deck
    /// began and before the last typed turn. RESTORE loads the first save slot.
    endings: ?host_mod.Endings = null,
    /// The page's saved games (P59-07, D-277; four since P76-02, D-384), each a whole `BSV1`
    /// save naming this build. The runtime writes one on a typed SAVE or from the menu and reads
    /// it back on RESTORE or Load; the page copies them to and from its own storage, since Wasm
    /// has none. Bytes the page hands back are untrusted: the save's checksum and build identity
    /// are checked before any state is touched. Typed SAVE and RESTORE use the first.
    save_slots: [menu_mod.SLOTS]std.ArrayListUnmanaged(u8) = @splat(.empty),
    /// Slots the page keeps, 0 until it knows its storage works: until then SAVE and RESTORE are
    /// the script's words and `game over` offers no RESTORE.
    slots_kept: u8 = 0,
    /// The slot the page reads or fills next (`wasm_save_select`, `wasm_save_changed`).
    slot_selected: u8 = 0,
    /// One bit for each slot written since the page last asked (`wasm_save_changed`).
    slots_changed: u8 = 0,
    /// One bit for each slot whose bytes came from the page and were not yet read for the menu.
    slots_unread: u8 = 0,
    /// The menu's Sound was picked; the page turns its own sound on or off (`wasm_sound_asked`).
    sound_asked: bool = false,
    /// The game's kept facts between sessions (P74-09, D-360). The page hands the stored profile
    /// over after the program starts (`wasm_profile_load`) and copies it back to its storage
    /// when `wasm_profile_changed` says so. The Studio wires no storage, so its profile lives
    /// as long as the Studio page.
    profile: profile_mod.Profile,
    /// Room for a profile the page read from its storage (`wasm_profile_reserve`).
    profile_in: std.ArrayListUnmanaged(u8) = .empty,
    window: *renderer.DisplayWindow = undefined,
    saves: *save_mod.SaveManager = undefined,
    /// The run's seed (D-184): 42 unless the page passes one to `wasm_init`. Every deck the
    /// runtime loads starts its dice from it.
    seed: u64 = dice_mod.DEFAULT_SEED,

    /// Starts on deck `initial` of `decks`; an index past the end starts on the first deck.
    pub fn init(allocator: std.mem.Allocator, decks: []const Deck, initial: u8) !WasmRuntime {
        const pixels = try allocator.alloc(u8, FRAMEBUFFER_BYTES);
        errdefer allocator.free(pixels);
        var rt = try init_with_framebuffer(allocator, decks, initial, pixels);
        rt.owns_framebuffer = true;
        return rt;
    }

    /// As `init`, drawing into `pixels` (at least `FRAMEBUFFER_BYTES`), which the caller keeps.
    pub fn init_with_framebuffer(allocator: std.mem.Allocator, decks: []const Deck, initial: u8, pixels: []u8) !WasmRuntime {
        return init_seeded(allocator, decks, initial, pixels, dice_mod.DEFAULT_SEED);
    }

    /// As `init_with_framebuffer`, rolling from `seed` (D-184).
    pub fn init_seeded(allocator: std.mem.Allocator, decks: []const Deck, initial: u8, pixels: []u8, seed: u64) !WasmRuntime {
        var rt: WasmRuntime = undefined;
        try rt.init_in_place(allocator, decks, initial, pixels, seed);
        return rt;
    }

    /// Initializes `self` directly in place using heap-allocated snapshot storage.
    pub fn init_in_place(self: *WasmRuntime, allocator: std.mem.Allocator, decks: []const Deck, initial: u8, pixels: []u8, seed: u64) !void {
        const snapshots = try allocator.create(SnapshotStorage);
        var snapshots_owned = true;
        errdefer if (snapshots_owned) allocator.destroy(snapshots);
        try self.init_in_place_with_snapshots(allocator, decks, initial, pixels, seed, snapshots, false);
        // Transfer ownership after init succeeds so errdefer paths cannot double-free `snapshots`.
        self.owns_snapshots = true;
        snapshots_owned = false;
    }

    /// Initializes `self` directly in place with caller-provided or owned snapshot ring storage.
    pub fn init_in_place_with_snapshots(
        self: *WasmRuntime,
        allocator: std.mem.Allocator,
        decks: []const Deck,
        initial: u8,
        pixels: []u8,
        seed: u64,
        snapshots: *SnapshotStorage,
        owns_snapshots: bool,
    ) !void {
        const bridge = try allocator.create(display_mod.DisplayBridge);
        var bridge_owned = true;
        errdefer if (bridge_owned) allocator.destroy(bridge);
        bridge.* = display_mod.DisplayBridge.init();
        const saves = try allocator.create(save_mod.SaveManager);
        var saves_owned = true;
        errdefer if (saves_owned) allocator.destroy(saves);
        // A save list with no directory: it holds what the menu shows of each slot. Its `Io` is
        // `std.Io.failing`, so a file operation that reached it would fail rather than act.
        saves.* = .{ .allocator = allocator, .io = std.Io.failing, .save_dir = "", .slots = undefined, .session_start_ms = 0, .accumulated_playtime_secs = 0 };
        for (0..save_mod.MAX_SLOTS + 1) |i| saves.slots[i] = .{ .slot_id = @intCast(i) };
        const window = try allocator.create(renderer.DisplayWindow);
        var window_owned = true;
        errdefer if (window_owned) allocator.destroy(window);
        self.* = WasmRuntime{
            .allocator = allocator,
            .world = try World.init(allocator, WASM_WORLD_ARENA_SIZE),
            .spatial = SpatialSystem.init(allocator),
            .chunk = bytecode_mod.BytecodeChunk.init(allocator),
            .vm = undefined,
            .decks = decks,
            .snapshot_storage = snapshots,
            .snapshot_bufs = &snapshots.bufs,
            .snapshot_scratch = &snapshots.scratch,
            .owns_snapshots = owns_snapshots,
            .framebuffer = pixels[0..FRAMEBUFFER_BYTES],
            .frame_bridge = bridge,
            .saves = saves,
            .profile = profile_mod.Profile.init(allocator),
            .window = window,
            .seed = seed,
        };
        window.* = renderer.DisplayWindow.init_canvas(self.framebuffer, CANVAS_WIDTH, CANVAS_HEIGHT, &self.audio, saves);
        self.vm = VM.init(allocator, &self.world, &self.chunk);
        self.vm.spatial = &self.spatial;
        bridge_owned = false;
        saves_owned = false;
        window_owned = false;
        errdefer self.deinit();
        try self.load_deck(initial);
    }

    pub fn deinit(self: *WasmRuntime) void {
        dialogue_panel.clear_display_names_for(&self.world);
        if (self.hypervisor) |hv| dialogue_panel.clear_display_names_for(hv.active_world());
        self.allocator.destroy(self.window);
        self.allocator.destroy(self.saves);
        self.allocator.destroy(self.frame_bridge);
        if (self.owns_framebuffer) self.allocator.free(self.framebuffer);
        if (self.endings) |*e| e.deinit();
        for (&self.save_slots) |*slot| slot.deinit(self.allocator);
        self.profile.deinit();
        self.profile_in.deinit(self.allocator);
        // Declarations borrow World text, so the program goes before the World.
        self.drop_program();
        self.vm.deinit();
        self.chunk.deinit();
        self.spatial.deinit();
        self.world.deinit();
        if (self.owns_snapshots) self.allocator.destroy(self.snapshot_storage);
    }

    /// Shows a line: the newest in the window's message log under the stage (D-099), and the
    /// runtime's own copy, which tests and the golden read.
    pub fn set_banner(self: *WasmRuntime, msg: []const u8) void {
        self.log_banner(msg);
        // With the log hidden (D-333), a reply opens a message box instead, so it is read.
        if (!self.window.log_visible and msg.len > 0) self.queue_message("", msg);
    }

    /// Status chatter (walking, the verb, cancelled actions, rewinds): the banner and log only,
    /// so it never opens a box when the log is hidden (D-333).
    fn notice(self: *WasmRuntime, msg: []const u8) void {
        self.log_banner(msg);
    }

    /// The banner and log alone, for a line that opens its own box (`say`, D-332).
    fn log_banner(self: *WasmRuntime, msg: []const u8) void {
        const shown = text_limits.fit(&self.banner_buf, msg);
        self.banner_len = shown.len;
        self.window.log_only(shown);
    }

    pub fn get_banner(self: *const WasmRuntime) []const u8 {
        return self.banner_buf[0..self.banner_len];
    }

    /// Supported callback access to the runtime's spatial state (P38-03, D-107). Deck callbacks
    /// use methods instead of depending on `WasmRuntime` field layout.
    pub fn spatial_system(self: *WasmRuntime) *SpatialSystem {
        return &self.spatial;
    }

    /// Supported callback access to the runtime's VM (P38-03, D-107).
    pub fn virtual_machine(self: *WasmRuntime) *VM {
        return &self.vm;
    }

    /// The loaded script program, or null for a deck built directly in Zig.
    pub fn compiled_program(self: *const WasmRuntime) ?*const CompiledProgram {
        return if (self.program) |*program| program else null;
    }

    /// The actor browser actions control. A callback may replace it after loading a script.
    pub fn player(self: *const WasmRuntime) ?EntityId {
        return if (self.player_entity == .none) null else self.player_entity;
    }

    pub fn set_player(self: *WasmRuntime, entity: EntityId) void {
        self.player_entity = entity;
    }

    /// Resets the spine and loads deck `index` (the first deck if out of range).
    pub fn load_deck(self: *WasmRuntime, index: u8) !void {
        self.messages.clear();
        self.window.clear_log();
        self.banner_len = 0;
        self.approach = null;
        self.selected_item = .none;
        self.watch_scene = null;
        self.hint_need = .none;
        self.hint_tier = 1;
        // The names belong to the program about to be dropped too (D-179).
        dialogue_panel.clear_display_names_for(&self.world);
        if (self.hypervisor) |hv| dialogue_panel.clear_display_names_for(hv.active_world());
        // The art is borrowed from the program about to be dropped.
        self.window.set_art(null);
        self.window.set_verbsets(&.{});
        var new_world = try World.init(self.allocator, WASM_WORLD_ARENA_SIZE);
        var new_world_owned = true;
        errdefer if (new_world_owned) new_world.deinit();
        var new_chunk = bytecode_mod.BytecodeChunk.init(self.allocator);
        var new_chunk_owned = true;
        errdefer if (new_chunk_owned) new_chunk.deinit();
        _ = try new_chunk.emit_op(.halt);

        self.drop_program();
        self.vm.deinit();
        self.chunk.deinit();
        self.spatial.deinit();
        self.world.deinit();

        self.world = new_world;
        new_world_owned = false;
        self.spatial = SpatialSystem.init(self.allocator);
        self.chunk = new_chunk;
        new_chunk_owned = false;
        self.vm = VM.init(self.allocator, &self.world, &self.chunk);
        self.vm.spatial = &self.spatial;
        self.vm.set_seed(self.seed);

        self.deck_index = if (index < self.decks.len) index else 0;
        self.window.enable_command_bar(self.decks.len > 0 and self.decks[self.deck_index].command_bar);
        self.window.show_stage_chrome = if (self.decks.len > 0) self.decks[self.deck_index].stage_chrome else true;
        // A deck without a script keeps its log; `start_program` reads the script's speech style.
        self.window.set_dev_hud(self.decks.len == 0 or self.decks[self.deck_index].dev_hud, true);
        self.window.command_len = 0;
        self.command_interp = .{};
        self.inspector_open = false;
        self.window.inspector_focus = null;
        self.window.inspector_history_len = 0;
        self.window.inspector_selected = 0;
        self.window.inspector_filter = .{};
        self.distaff = .{};
        self.active_verb = .walk;
        self.active_custom_verb = 0;
        self.last_verbset = .none;
        self.is_paused = false;
        self.window.menu.close();
        self.max_history_tick = 0;
        self.snapshot_head = 0;
        self.snapshot_count = 0;
        self.snapshot_overflowed = false;

        if (self.decks.len > 0) try self.decks[self.deck_index].load(self);
        if (self.endings == null) self.endings = host_mod.Endings.init(self.allocator);
        try self.endings.?.begin(&self.vm);
        self.mark_program_names(@intCast(self.world.entity_names.items.len));
        self.record_snapshot();
        self.render_frame();
    }

    /// A typed turn for a deck's own `on_typed` hook (P59-05, D-275): `host.run_turn` with the
    /// deck's endings, so after `game over` RESTART and UNDO work in every browser deck. The
    /// world the VM is bound to may have changed; the VM is rebound after an ending.
    pub fn run_turn(self: *WasmRuntime, interp: *command_mod.Interpreter, actor: EntityId, line: []const u8, buf: []u8) !host_mod.CommandReply {
        const program = self.compiled_program() orelse return .{};
        if (try self.typed_save(line)) |text| return .{ .text = text };
        self.vm.offers_restore = self.slots_kept > 0;
        const endings = if (self.endings) |*e| e else return host_mod.run_command(&self.vm, program, interp, actor, line, buf);
        var reply = try host_mod.run_turn(&self.vm, program, interp, endings, actor, line, buf);
        // A line that starts with RESTORE after `game over` loads the slot, as RESTORE does.
        if (reply.ending == .restore) reply.text = (try self.restore_slot(0)).text;
        if (reply.ending) |ending| if (ending != .restore) {
            self.approach = null;
            self.window.cut_motion();
            self.bind();
            self.vm.sync_dialogue();
            self.is_paused = false;
        };
        return reply;
    }

    /// The most bytes the page may hand back as a saved game (D-277); a browser world is
    /// `WASM_WORLD_ARENA_SIZE`, and its save is smaller than its arena.
    pub const MAX_SAVE_BYTES: usize = 2 * WASM_WORLD_ARENA_SIZE;

    /// A typed SAVE or RESTORE once the page has turned saves on (P59-07, D-277), and RESTORE
    /// after `game over`; the line to show, or null when the line is not one of them. Neither
    /// takes a turn. During `hands off` both fall through to the lock's answer, and a game
    /// that is over is not saved.
    pub fn typed_save(self: *WasmRuntime, line: []const u8) !?[]const u8 {
        if (self.slots_kept == 0) return null;
        // An open ask takes the line first, so SAVE can be an answer (P74-10, D-362).
        if (host_mod.asking(self.active_world())) return null;
        const word = host_mod.save_word(line) orelse return null;
        const world = self.active_world();
        if (host_mod.hands_off(world)) return null;
        switch (word) {
            .save => {
                // A game that leaves Save out of its menu keeps the word for its script (D-384).
                if (host_mod.game_over(world) or phrase_mod.text(world, .menu_save).len == 0) return null;
                return (try self.save_to(0)).text;
            },
            .restore => {
                if (!host_mod.game_over(world) and phrase_mod.text(world, .menu_load).len == 0) return null;
                return (try self.restore_slot(0)).text;
            },
        }
    }

    /// What saving or loading a slot came to: whether it did it, and the line that says so.
    pub const SlotResult = struct { ok: bool, text: []const u8 };

    fn refusal(self: *WasmRuntime, reason: phrase_mod.Key) SlotResult {
        return .{ .ok = false, .text = phrase_mod.text(self.active_world(), reason) };
    }

    /// Writes the run into save slot `slot` (D-277, D-384).
    pub fn save_to(self: *WasmRuntime, slot: u8) !SlotResult {
        const program = self.compiled_program() orelse return self.refusal(.save_failed);
        if (slot >= menu_mod.SLOTS) return self.refusal(.save_failed);
        // A branch world's save needs the hypervisor's envelope; the browser keeps plain slots,
        // so it saves only the real world.
        if (self.active_world() != &self.world) return self.refusal(.save_branched);
        var bytes: std.array_list.Managed(u8) = .init(self.allocator);
        defer bytes.deinit();
        var lw = ListWriter.init(&bytes);
        // The module has no clock, so a save's time here is its place in the order they were made,
        // which is all Continue asks of it (P76-07).
        var latest: i64 = 0;
        for (self.saves.slots[0..menu_mod.SLOTS]) |s| if (s.occupied) {
            latest = @max(latest, s.metadata.timestamp);
        };
        const meta = try save_mod.write_save_state(self.allocator, &lw.writer, &self.world, &self.spatial, &self.vm, .{ .timestamp = latest +| 1, .program = program.identity(), .slot_id = slot, .thumbnail = self.saves.thumbnails });
        // Room first, so a full heap leaves the slot's old game as it was.
        try self.save_slots[slot].ensureTotalCapacity(self.allocator, bytes.items.len);
        self.save_slots[slot].clearRetainingCapacity();
        self.save_slots[slot].appendSliceAssumeCapacity(bytes.items);
        self.saves.slots[slot] = .{ .slot_id = slot, .occupied = true, .metadata = meta };
        const bit = @as(u8, 1) << @intCast(slot);
        self.slots_changed |= bit;
        self.slots_unread &= ~bit;
        return .{ .ok = true, .text = phrase_mod.text(&self.world, .game_saved) };
    }

    /// Restores save slot `slot` (D-277, D-384). The checksum and this build's identity are checked
    /// before any state is written, so a stale or damaged save from the page is refused whole.
    pub fn restore_slot(self: *WasmRuntime, slot: u8) !SlotResult {
        const program = self.compiled_program() orelse return self.refusal(.save_refused);
        if (self.active_world() != &self.world) return self.refusal(.save_branched);
        if (slot >= menu_mod.SLOTS or self.save_slots[slot].items.len == 0) return self.refusal(.no_saved_game);
        var stream: std.Io.Reader = .fixed(self.save_slots[slot].items);
        _ = save_mod.read_save_state_for(self.allocator, &stream, &self.world, &self.spatial, &self.vm, program.identity()) catch
            return self.refusal(.save_refused);
        self.vm.queued_handlers = 0;
        self.run_replaced();
        if (self.endings) |*e| e.turn.held = false;
        return .{ .ok = true, .text = phrase_mod.text(&self.world, .game_restored) };
    }

    /// The view and the rewind timeline start again from the run a load or a restart put in the
    /// world: the old ones belong to the run that was replaced, as on the desktop.
    fn run_replaced(self: *WasmRuntime) void {
        self.game_over_shown = false;
        self.approach = null;
        self.messages.clear();
        self.window.cut_motion();
        self.bind();
        self.vm.sync_dialogue();
        self.is_paused = false;
        self.max_history_tick = 0;
        self.snapshot_head = 0;
        self.snapshot_count = 0;
        self.snapshot_overflowed = false;
    }

    /// The menu's Restart (P76-02, D-384), or a page's own button for it. A game that is all
    /// script goes back to the start of play and keeps its kept facts and saves, as after a
    /// typed RESTART. A deck whose host runs part of the game starts whole again, since that
    /// part is in no save; so does one that answers typed lines itself, whose `setup` prints the
    /// opening of its transcript (P76-04, D-386).
    pub fn restart(self: *WasmRuntime) !SlotResult {
        if (self.active_world() != &self.world) return self.refusal(.save_branched);
        const deck: ?*const Deck = if (self.decks.len > 0) &self.decks[self.deck_index] else null;
        const hosted = if (deck) |d| d.on_act != null or d.on_choice != null or d.on_typed != null else false;
        const program = self.compiled_program();
        if (hosted or program == null or self.endings == null) {
            const hud = self.window.dev_hud;
            try self.load_deck(self.deck_index);
            self.window.dev_hud = hud;
            return .{ .ok = true, .text = "" };
        }
        self.game_over_shown = false;
        try host_mod.restart_run(&self.vm, program.?, &self.endings.?, self.player_entity);
        self.window.clear_log();
        self.run_replaced();
        return .{ .ok = true, .text = "" };
    }

    /// Reads what the menu shows of each slot the page filled since the last time. A slot that
    /// cannot be read stays, shown as damaged, so the page's copy is not lost.
    fn read_slots(self: *WasmRuntime) void {
        for (0..menu_mod.SLOTS) |i| {
            const bit = @as(u8, 1) << @intCast(i);
            if (self.slots_unread & bit == 0) continue;
            self.slots_unread &= ~bit;
            var stream: std.Io.Reader = .fixed(self.save_slots[i].items);
            const meta = save_mod.inspect_save_stream(self.allocator, &stream) catch {
                self.saves.slots[i] = .{ .slot_id = @intCast(i), .occupied = true, .corrupted = true };
                continue;
            };
            self.saves.slots[i] = .{ .slot_id = @intCast(i), .occupied = true, .metadata = meta };
        }
    }

    /// Reads `bytes` as the game's stored profile and lays its kept facts into the world. A
    /// profile that cannot be read leaves the world as it is and makes the profile read only
    /// for the session, so the stored one is never overwritten.
    pub fn load_profile(self: *WasmRuntime, bytes: []const u8) bool {
        if (self.profile.key_len == 0) return false;
        var key_buf: [profile_mod.MAX_KEY]u8 = undefined;
        const key = key_buf[0..self.profile.key_len];
        @memcpy(key, self.profile.key());
        self.profile.load(&self.world, key, bytes) catch {
            self.profile.read_only = true;
            return false;
        };
        self.profile.world = &self.world;
        return true;
    }

    pub fn reserve_profile(self: *WasmRuntime, len: usize) ?[*]u8 {
        if (len == 0 or len > profile_mod.MAX_BYTES) return null;
        self.profile_in.resize(self.allocator, len) catch return null;
        return self.profile_in.items.ptr;
    }

    /// Room for `len` bytes of a saved game the page hands back for the selected slot (D-277),
    /// held from now on; null when `len` is zero or past `MAX_SAVE_BYTES`.
    pub fn reserve_save(self: *WasmRuntime, len: usize) ?[*]u8 {
        if (len == 0 or len > MAX_SAVE_BYTES) return null;
        const slot = &self.save_slots[self.slot_selected];
        slot.resize(self.allocator, len) catch return null;
        // Zeroed, so a page that writes less than it asked for leaves a save that is refused.
        @memset(slot.items, 0);
        self.slots_unread |= @as(u8, 1) << @intCast(self.slot_selected);
        return slot.items.ptr;
    }

    fn drop_program(self: *WasmRuntime) void {
        if (self.hypervisor) |hv| {
            hv.deinit();
            self.allocator.destroy(hv);
            self.hypervisor = null;
        }
        if (self.script_music) |music| {
            self.audio.set_soundtrack(null);
            music.deinit();
            self.allocator.destroy(music);
            self.script_music = null;
        }
        if (self.program) |*program| program.deinit();
        self.program = null;
    }

    /// Tells the synthesizer the scene and the script's chosen score, as the desktop frame does
    /// (D-062); it changes track only when either changes. Also drains pending `echo` motifs.
    pub fn sync_audio(self: *WasmRuntime) void {
        if (self.program) |*program| {
            host_mod.flush_echoes(&self.vm, program, &self.audio);
        }
        const world = self.active_world();
        const scene_name = if (self.vm.current_scene) |s| world.get_entity_name(s) orelse "" else "";
        const score = display_mod.current_score_entity(world, self.vm.current_scene);
        const score_name = if (score) |id| world.get_entity_name(id) orelse "" else "";
        self.audio.process_scene_and_cues(scene_name, score_name);
        // The clock describes the score sounding, which waits for a mark to give way (D-304).
        const sound = music_clock.sounding(world);
        display_mod.follow_music_clock(
            &self.audio,
            if (sound) |id| world.get_entity_name(id) orelse "" else "",
            if (sound) |id| music_clock.position(world, id) else null,
            if (sound) |id| music_clock.armed_jumps(world, id) else 0,
            if (sound) |id| music_clock.layer_bits(world, id) else null,
            if (sound) |id| display_mod.fade_report(world, id) else null,
        );
    }

    /// Loads a script or package into the freshly reset spine and starts it as the stock hosts
    /// do (`host.start_script`). Called from a deck's `load`. A deck's program is embedded, so
    /// the choice between source and package is made at compile time: a module whose decks
    /// all carry source, such as `bespoke-proofs.wasm`, never links the package loader, which
    /// was about 176 KB of that module (D-147, D-141). A `-Dbundle` deck embeds a package and
    /// keeps the loader.
    pub fn load_program(self: *WasmRuntime, comptime data: []const u8) !void {
        const is_package = comptime data.len >= 4 and std.mem.eql(u8, data[0..4], &package_mod.PACKAGE_MAGIC);
        if (is_package) {
            // Only the readers for the sections this package holds are linked (D-172, D-187).
            var stream: std.Io.Reader = .fixed(data);
            self.program = try package_mod.load_package_linked(comptime package_mod.sections_in(data), self.allocator, &stream, &self.world, &self.spatial);
        } else {
            self.program = try compiler_mod.compile_source(self.allocator, &self.world, &self.spatial, data);
        }
        try self.start_program();
    }

    /// Loads a `.bspk` package handed over at run time and starts it as `load_program` does. A
    /// tool that builds the game while the page runs, such as the Studio's play window
    /// (P47-06, D-195), calls it from a deck's `load`. It links every section reader, so only a
    /// module that calls it pays for them; a module whose decks embed their program never
    /// references it and keeps the D-147 and D-187 savings. The package is copied into the
    /// runtime's own tables, so `data` need not outlive the call.
    pub fn load_package_bytes(self: *WasmRuntime, data: []const u8) !void {
        var stream: std.Io.Reader = .fixed(data);
        self.program = try package_mod.load_package(self.allocator, &stream, &self.world, &self.spatial);
        try self.start_program();
    }

    /// Starts the loaded `program` as the stock hosts do (`host.start_script`).
    fn start_program(self: *WasmRuntime) !void {
        const program = &self.program.?;
        // The script's art draws on the browser frame as on the desktop (P46-03, D-097).
        self.window.set_art(&program.art);
        self.window.set_verbsets(program.verbsets.items);
        // Browser saves name this build too (P48-08, D-162).
        self.saves.program = program.identity();
        // Names on screen read the script's `name` lines (P48-09, D-179).
        dialogue_panel.use_display_names(&self.world);
        // A `speech: log` game keeps its log with the player HUD; otherwise replies open boxes
        // (D-333).
        self.window.set_dev_hud(self.window.dev_hud, program.speech == .log);
        self.window.cards_centred = program.cards_centred;
        self.window.set_log_fades(program.log_fades);
        self.vm.deinit();
        self.vm = VM.init(self.allocator, &self.world, &program.chunk);
        self.vm.spatial = &self.spatial;
        self.vm.set_seed(self.seed);
        // A script's branch worlds run in this runtime's hypervisor, so its snapshots, rewind,
        // and the branch display all see the branch (D-235).
        if (program.branches.items.len > 0) self.vm.hypervisor = try self.attach_hypervisor();
        try host_mod.initialize_subsystems(&self.world, program);
        try self.vm.load_compiled_rules(program);
        self.player_entity = try host_mod.start_script(&self.world, &self.spatial, &self.vm, program);
        // A game that keeps relations starts with an empty profile; the page's stored one, or
        // the one the last run held, arrives before the first tick (P74-09, D-360).
        if (program.profile_key().len > 0) {
            // The same game started again in this runtime keeps the profile it held. Starting empty
            // would let the next kept fact replace the stored profile with almost nothing.
            const same = std.mem.eql(u8, self.profile.key(), program.profile_key());
            const refused = same and self.profile.read_only;
            const unsent = same and self.profile.changed;
            const held = try self.allocator.dupe(u8, if (same and !refused) self.profile.bytes.items else "");
            defer self.allocator.free(held);
            try self.profile.load(&self.world, program.profile_key(), held);
            self.profile.read_only = refused;
            self.profile.changed = unsent;
            self.profile.world = &self.world;
            self.vm.profile = &self.profile;
        } else {
            self.profile.key_len = 0;
            self.vm.profile = null;
        }
        if (try host_mod.reconcile_party_player(&self.vm, program, self.player_entity)) |next| self.player_entity = next;
        // A script that never names its opening scene starts in its first mark's room, the room
        // the stage shows anyway, so music and scene rules have a scene (D-071).
        if (self.vm.current_scene == null and self.spatial.graph.waypoints.items.len > 0) {
            try self.vm.transition_to_scene(self.spatial.graph.waypoints.items[0].room);
        }
        const music = try self.allocator.create(host_mod.ScriptSoundtrack);
        errdefer self.allocator.destroy(music);
        music.* = try host_mod.ScriptSoundtrack.init(self.allocator, program);
        self.script_music = music;
        if (music.has_scores()) self.audio.set_soundtrack(&music.soundtrack);
        self.sync_audio();
        self.show_story();
    }

    /// The room on stage (D-069): the watched room if one is open, or the VM's current scene,
    /// as the desktop frame captures it. Without a scene every room shows, as on the desktop.
    pub fn projection(self: *const WasmRuntime) Projection {
        return .{ .room = self.watched() orelse self.vm.current_scene, .origin_x = self.window.camera_px };
    }

    /// The room the player watches (D-138): the host's own `watch_scene`, else the scene a
    /// script's `watch` named, kept as the `Watching` fact (D-228).
    pub fn watched(self: *const WasmRuntime) ?EntityId {
        if (self.watch_scene) |scene| return scene;
        const world = &self.world;
        const rel = world.lookup_relation(vm_mod.WATCHING_RELATION) orelse return null;
        var q = world.query(null, rel, null);
        const fact = q.next() orelse return null;
        return fact.subject;
    }

    pub fn watching_other_scene(self: *const WasmRuntime) bool {
        const w = self.watched() orelse return false;
        const c = self.vm.current_scene orelse return true;
        return w != c;
    }

    /// The room an agent stands in: the room of the mark it last reached.
    fn agent_room(self: *const WasmRuntime, entity: EntityId) ?EntityId {
        const wp = self.spatial.get_current_waypoint(entity) orelse return null;
        return (self.spatial.graph.get_waypoint(wp) orelse return null).room;
    }

    /// Where a person on stage is drawn: the desktop's place for it (D-097), which fans out
    /// people who share a spot as the browser's own layout did (D-088).
    pub const ActorSlot = struct { entity: EntityId, x: i32, y: i32 };
    pub const MAX_ACTOR_SLOTS: usize = 64;

    /// Every person in the desktop frame, where the desktop draws them.
    pub fn actor_slots(self: *WasmRuntime, proj: Projection, out: *[MAX_ACTOR_SLOTS]ActorSlot) usize {
        _ = proj;
        // Where the window draws them this frame, a tick behind while they glide (D-312).
        const frame = self.window.moved(self.capture());
        const people = frame.entities[0..frame.entity_count];
        for (people, 0..) |e, i| {
            const pt = renderer.get_entity_screen_pos(i, people, CANVAS_WIDTH, CANVAS_HEIGHT);
            out[i] = .{ .entity = e.entity, .x = pt.x - self.window.camera_px, .y = pt.y };
        }
        return people.len;
    }

    /// The person drawn under a canvas point, by the desktop's hit test.
    pub fn actor_at(self: *WasmRuntime, proj: Projection, x: i32, y: i32) ?ActorSlot {
        _ = proj;
        const frame = self.window.moved(self.capture());
        const people = frame.entities[0..frame.entity_count];
        // The stage is hit in room pixels; the page gets canvas pixels back (D-308).
        const i = renderer.hit_test_actor_in(self.window.stage_point(x, y).x, self.window.stage_point(x, y).y, frame, CANVAS_WIDTH, CANVAS_HEIGHT, self.window.art) orelse return null;
        const pt = renderer.get_entity_screen_pos(i, people, CANVAS_WIDTH, CANVAS_HEIGHT);
        return .{ .entity = people[i].entity, .x = pt.x - self.window.camera_px, .y = pt.y };
    }

    /// A verb on a person or prop in a script deck fires the script's cue for the player and
    /// runs the tick that answers it (D-069). Without a handler the banner says so; LOOK at a
    /// prop then falls back to its examine text.
    fn sync_verbset(self: *WasmRuntime, frame: *const display_mod.RenderFrame) ?*const command_mod.VerbSetDecl {
        const prog = if (self.program) |*p| p else {
            self.last_verbset = .none;
            self.active_custom_verb = 0;
            return null;
        };
        const vs = display_mod.active_verbset(prog.verbsets.items, frame);
        const cur: EntityId = if (vs) |s| s.entity else .none;
        if (cur != self.last_verbset) {
            self.last_verbset = cur;
            self.active_custom_verb = 0;
        }
        if (vs) |s| {
            if (self.active_custom_verb >= s.verbs.len) self.active_custom_verb = 0;
        }
        return vs;
    }

    fn act_on(self: *WasmRuntime, target: EntityId, examine: ?[]const u8) anyerror!?BrowserActionTag {
        if (self.program == null) return null;
        try self.hold_move();
        const frame = self.capture();
        const active_vs = self.sync_verbset(frame);
        // An item in hand goes with a USE click, and leaves the hand once given (D-094).
        const item: EntityId = if (self.selected_item != .none and (active_vs != null or frame.hud_hidden or self.active_verb == .use_with)) self.selected_item else .none;
        self.selected_item = .none;
        if (frame.hud_hidden and active_vs == null and item == .none) {
            const prev_verb = self.active_verb;
            self.active_verb = .use_with;
            defer self.active_verb = prev_verb;
            return self.act_now_verb(target, examine, .none, null, true);
        }
        const custom_idx: ?u8 = if (item == .none and active_vs != null) self.active_custom_verb else null;
        // An unseen player (D-375) acts on everything from where it stands.
        const at_range = frame.player_unseen or if (custom_idx) |ci| active_vs.?.verbs[ci].at_range else (item == .none and self.active_verb == .look_at);
        // Walk to the person or prop first (D-092); LOOK and `at range` act from where the player stands.
        if (!at_range and self.player_entity != .none and target != self.player_entity) {
            // A person in a scene with walk areas is reached beside them, on the floor (D-284).
            if (try self.approach_person(target, examine, item, custom_idx)) |tag| return tag;
            // A prop with a walk-to point on a floor is reached on it (D-295).
            if (try self.approach_prop(target, examine, item, custom_idx)) |tag| return tag;
            if (self.reach_mark(target)) |wp| {
                const at = self.spatial.agents.get(self.player_entity);
                const there = if (at) |a| a.current_wp == wp and !self.spatial.is_moving(self.player_entity) else true;
                if (!there and try self.plan_walk_to_act(wp)) {
                    const world = self.active_world();
                    self.approach = .{ .verb = self.active_verb, .custom_verb_index = custom_idx, .target = target, .examine = examine, .wp = wp, .asked_tick = self.clock(), .item = item };
                    var name_buf: [48]u8 = undefined;
                    const name = dialogue_panel.entity_name(world, target, &name_buf) orelse phrase_mod.text(world, .thing_fallback);
                    var buf: [80]u8 = undefined;
                    self.notice(phrase_mod.render(world, .walking_to, &.{.{ .slot = "mark", .value = name }}, &buf) catch "Walking...");
                    return .walk_issued;
                }
            }
        }
        return self.act_now_verb(target, examine, item, custom_idx, true);
    }

    /// Plans the player's walk around marks the world blocks (`WaypointBlocked`, blocking grid
    /// cells), as the desktop hosts that lock routes do (P24-02, D-054); with no such facts it is
    /// a plain walk. Plans in the active world, the branch while one is live.
    fn plan_walk(self: *WasmRuntime, wp: u16) !bool {
        try self.hold_move();
        const ok = try self.spatial.walk_to_with_world(self.active_world(), self.player_entity, wp);
        // A walk the player asks for plays on, whatever the clock: a scrub or a pause holds
        // the world still to look at, and a click on it means carry on (D-283).
        if (ok) self.is_paused = false;
        return ok;
    }

    /// `plan_walk` for the walk over to act on something, whose end is not an arrival (D-220).
    fn plan_walk_to_act(self: *WasmRuntime, wp: u16) !bool {
        const ok = try self.spatial.walk_to_act(self.active_world(), self.player_entity, wp);
        // A walk the player asks for plays on, whatever the clock: a scrub or a pause holds
        // the world still to look at, and a click on it means carry on (D-283).
        if (ok) self.is_paused = false;
        return ok;
    }

    /// A typed line for a deck with no handler of its own: the script's commands, read for the
    /// player as the stock hosts read them (D-057), the reply on the banner, and the tick that
    /// answers a fired cue.
    pub fn default_typed(self: *WasmRuntime, line: []const u8) !void {
        const program = if (self.program) |*p| p else return;
        if (self.player_entity == .none) return;
        var buf: [160]u8 = undefined;
        if (try self.typed_save(line)) |text| {
            self.set_banner(text);
            return;
        }
        // After `game over` a line picks an ending (D-275).
        if (host_mod.game_over(self.active_world())) {
            const reply = try self.run_turn(&self.command_interp, self.player_entity, line, &buf);
            if (reply.text) |text| self.set_banner(text);
            return;
        }
        const world = self.active_world();
        if (self.endings) |*e| if (host_mod.asking(world) or !host_mod.input_locked(world)) try e.turn.record(&self.vm);
        // An open ask takes the line before the parser (P74-10, D-362); its answer is a turn.
        if (try host_mod.answer_ask(&self.vm, line)) |reply| {
            if (reply.text) |text| self.set_banner(text);
            if (reply.turn) try self.step_tick();
            return;
        }
        switch (host_mod.interpret_command(&self.vm, program, &self.command_interp, self.player_entity, line, &buf)) {
            .reply => |text| if (text) |t| self.set_banner(t),
            .command => |command| {
                const reply = try host_mod.dispatch_command(&self.vm, program, self.player_entity, command);
                if (reply.text) |text| self.set_banner(text);
                // Under a turn clock every resolved command is a turn (D-188).
                if (self.turn_clock() or reply.fired) try self.step_tick();
                if (self.spatial.is_moving(self.player_entity)) self.is_paused = false;
            },
        }
    }

    /// The deck's command bar, or the bar an open ask shows in any deck (P74-10, D-362).
    fn command_bar_on(self: *const WasmRuntime) bool {
        return (self.decks.len > 0 and self.decks[self.deck_index].command_bar) or self.window.ask_open;
    }

    fn choices_open(self: *WasmRuntime) bool {
        return self.choice_count() > 0;
    }

    /// How many choices the open dialogue offers; zero when none is open.
    fn choice_count(self: *WasmRuntime) usize {
        const view = dialogue_mod.view(self.active_world()) orelse return 0;
        return view.count;
    }

    /// Submits a typed command line through the active deck's `on_typed` hook (or default
    /// handler) and records a snapshot (P49-02, D-191).
    pub fn submit_command(self: *WasmRuntime, line: []const u8) !void {
        self.bind();
        if (self.decks[self.deck_index].on_typed) |hook| {
            try hook(self, line);
        } else try self.default_typed(line);
        self.record_snapshot();
    }

    /// A key while the command bar is focused, with the page's key code turned into the window's
    /// (the DOM numbers arrows 38 and 40). A submitted line goes to `submit_command`.
    fn command_key(self: *WasmRuntime, code: u8) !BrowserActionTag {
        const sym: renderer.Keycode = switch (code) {
            13 => renderer.Keys.enter,
            8 => renderer.Keys.backspace,
            27 => renderer.Keys.escape,
            9 => renderer.Keys.tab,
            38 => renderer.Keys.up,
            40 => renderer.Keys.down,
            else => return .command_edited,
        };
        switch (self.window.command_bar_key(sym)) {
            .typed_command => |t| {
                try self.submit_command(t.buf[0..t.len]);
                return .command_typed;
            },
            else => return .command_edited,
        }
    }

    /// Walks the player to stand beside person `target` (P61-04, D-284) and holds the verb until
    /// it arrives. Null when `target` is no person on stage or the scene has no walk areas, so
    /// the caller walks to the person's mark as before; `.walk_issued` once the walk starts; a
    /// player already resting within two art pixels of the spot gets null too and acts at once
    /// from the caller's own check.
    fn approach_person(self: *WasmRuntime, target: EntityId, examine: ?[]const u8, item: EntityId, custom_verb_index: ?u8) anyerror!?BrowserActionTag {
        if (self.spatial.agents.get(target) == null) return null;
        const frame = self.capture();
        var idx: ?usize = null;
        for (frame.entities[0..frame.entity_count], 0..) |e, i| {
            if (e.entity == target) idx = i;
        }
        const at = renderer.approach_target(frame, self.window.art, idx orelse return null) orelse return null;
        const walker = self.spatial.agents.get(self.player_entity) orelse return null;
        const here = spatial_mod.world_to_art(walker.pos);
        const off_x = @as(i32, @intCast(here.x)) - at.at.x;
        const off_y = @as(i32, @intCast(here.y)) - at.at.y;
        if (!walker.is_moving and @abs(off_x) <= 2 and @abs(off_y) <= 2) {
            return try self.act_now_verb(target, examine, item, custom_verb_index, true);
        }
        const t = at.target;
        const planned = if (t.spot) |spot| blk: {
            const ok = try self.spatial.walk_to_spot(self.active_world(), self.player_entity, t.mark, spot, t.direct);
            if (ok) self.is_paused = false;
            break :blk ok;
        } else try self.plan_walk_to_act(t.mark);
        if (!planned) return null;
        self.window.target_wp = if (t.spot == null) t.mark else null;
        self.approach = .{ .verb = self.active_verb, .custom_verb_index = custom_verb_index, .target = target, .examine = examine, .wp = t.mark, .asked_tick = self.clock(), .item = item, .to_spot = t.spot != null };
        const world = self.active_world();
        var name_buf: [48]u8 = undefined;
        const name = dialogue_panel.entity_name(world, target, &name_buf) orelse phrase_mod.text(world, .thing_fallback);
        var buf: [80]u8 = undefined;
        self.notice(phrase_mod.render(world, .walking_to, &.{.{ .slot = "mark", .value = name }}, &buf) catch "Walking...");
        return .walk_issued;
    }

    /// Walks the player to prop `target`'s walk-to point (P62-02, D-295) and holds the verb until
    /// it arrives. Null when the prop has no walk-to point or its room no floor, so the caller
    /// walks to the mark nearest it; a player already resting there acts at once.
    fn approach_prop(self: *WasmRuntime, target: EntityId, examine: ?[]const u8, item: EntityId, custom_verb_index: ?u8) anyerror!?BrowserActionTag {
        const walker = self.spatial.agents.get(self.player_entity) orelse return null;
        const here = self.spatial.graph.get_waypoint(walker.current_wp) orelse return null;
        const reach = self.spatial.prop_reach(here.room, target) orelse return null;
        const spot = reach.spot orelse return null;
        if (!walker.is_moving and @abs(walker.pos.x - spot.x) <= 1 and @abs(walker.pos.y - spot.y) <= 1) {
            return try self.act_now_verb(target, examine, item, custom_verb_index, true);
        }
        if (!try self.spatial.walk_to_spot(self.active_world(), self.player_entity, reach.mark, spot, false)) return null;
        self.is_paused = false;
        self.window.target_wp = null;
        self.approach = .{ .verb = self.active_verb, .custom_verb_index = custom_verb_index, .target = target, .examine = examine, .wp = reach.mark, .asked_tick = self.clock(), .item = item, .to_spot = true };
        const world = self.active_world();
        var name_buf: [48]u8 = undefined;
        const name = dialogue_panel.entity_name(world, target, &name_buf) orelse phrase_mod.text(world, .thing_fallback);
        var buf: [80]u8 = undefined;
        self.notice(phrase_mod.render(world, .walking_to, &.{.{ .slot = "mark", .value = name }}, &buf) catch "Walking...");
        return .walk_issued;
    }

    /// The mark beside a target: where a person stands, else the mark a walk to a prop comes to
    /// (`SpatialSystem.prop_reach`: nearest its walk-to point, its area's foot, or its spot, as
    /// drawn), the same mark the desktop window and typed commands pick (D-158, D-295).
    fn reach_mark(self: *const WasmRuntime, target: EntityId) ?u16 {
        if (self.spatial.agents.get(target)) |agent| return agent.current_wp;
        for (self.spatial.hotspots.items) |hs| {
            if (hs.entity != target) continue;
            if (self.spatial.prop_reach(hs.room, target)) |r| return r.mark;
        }
        return null;
    }

    /// Runs a held action once the player has arrived (D-092): called at the start of a tick,
    /// so the tick answers the cue. A walk that stopped elsewhere drops it; a player that never
    /// started walking acts where it stands after a grace of two ticks.
    fn release_approach(self: *WasmRuntime) anyerror!void {
        const a = &(self.approach orelse return);
        const moving = self.spatial.is_moving(self.player_entity);
        if (moving) {
            a.seen_moving = true;
            return;
        }
        const wp = if (self.spatial.agents.get(self.player_entity)) |agent| agent.current_wp else a.wp;
        const arrived = wp == a.wp and (a.seen_moving or !a.to_spot);
        if (arrived or (!a.seen_moving and self.clock() >= a.asked_tick + 2)) {
            const held = a.*;
            self.approach = null;
            const verb = self.active_verb;
            self.active_verb = held.verb;
            defer self.active_verb = verb;
            _ = try self.act_now_verb(held.target, held.examine, held.item, held.custom_verb_index, false);
        } else if (a.seen_moving) {
            self.approach = null;
            self.notice("You can't get there from here.");
        }
    }

    /// Acts on a target now. `run_tick` runs the tick that answers the cue; a held action
    /// released inside a tick leaves that to the tick already running.
    fn act_now(self: *WasmRuntime, target: EntityId, examine: ?[]const u8, item: EntityId, run_tick: bool) anyerror!?BrowserActionTag {
        return self.act_now_verb(target, examine, item, null, run_tick);
    }

    fn act_now_verb(self: *WasmRuntime, target: EntityId, examine: ?[]const u8, item: EntityId, custom_verb_index: ?u8, run_tick: bool) anyerror!?BrowserActionTag {
        const program = if (self.program) |*p| p else return null;
        const world = self.active_world();
        // A WALK on a door's picture goes through it once the player stands on its mark (D-337).
        if (item == .none and custom_verb_index == null and self.active_verb == .walk) {
            const deck_exits = if (self.decks.len > 0) self.decks[self.deck_index].exits else &.{};
            if (try host_mod.take_prop_exit(world, &self.spatial, &self.vm, deck_exits, program, self.player_entity, target)) |exit| {
                self.approach = null;
                var name_buf: [48]u8 = undefined;
                var buf: [80]u8 = undefined;
                self.notice(phrase_mod.render(world, .arrive_scene, &.{.{ .slot = "scene", .value = dialogue_panel.named(world, exit.to_scene, &name_buf) }}, &buf) catch exit.to_scene);
                return .walk_issued;
            }
        }
        if (item == .none) if (custom_verb_index) |ci| {
            if (self.player_entity == .none) return null;
            const frame = self.capture();
            if (display_mod.active_verbset(program.verbsets.items, frame)) |vs| {
                if (ci < vs.verbs.len) {
                    const v = vs.verbs[ci];
                    if (!v.at_range) try host_mod.face_each_other(world, &self.spatial, self.player_entity, target);
                    self.distaff.target = target;
                    self.bind();
                    if (host_mod.table_answers_first(&self.vm, program, self.player_entity, v.cue, target, null) == null and
                        (try self.vm.fire_cue(program, v.cue, self.player_entity, target, null)) != null)
                    {
                        var name_buf: [48]u8 = undefined;
                        const tname = dialogue_panel.entity_name(world, target, &name_buf) orelse phrase_mod.text(world, .thing_fallback);
                        var bbuf: [96]u8 = undefined;
                        self.notice(std.fmt.bufPrint(&bbuf, "{s} {s}.", .{ v.word, tname }) catch v.label);
                        self.audio.enqueue_sfx(.click);
                        if (run_tick) try self.step_tick();
                        return .cue_fired;
                    }
                    if (command_mod.response_for(program.responses.items, v.cue, target, null)) |text| {
                        self.set_banner(text);
                        if (run_tick and self.turn_clock()) try self.step_tick();
                        return .cue_fired;
                    }
                    // A verb set's own LOOK reads a prop's `look` line as the stock LOOK does (D-374).
                    const look_cue = (if (self.decks.len > 0) self.decks[self.deck_index].cues else VerbCues{}).look;
                    if (std.mem.eql(u8, v.cue, look_cue)) if (examine) |text| {
                        var ex_buf: [48]u8 = undefined;
                        const name = world.get_entity_name(target) orelse "";
                        self.set_banner(if (std.mem.eql(u8, text, name)) dialogue_panel.named(world, name, &ex_buf) else text);
                        if (run_tick and self.turn_clock()) try self.step_tick();
                        return .hotspot_inspected;
                    };
                    self.set_banner(phrase_mod.text(world, .nothing_happens));
                    if (run_tick and self.turn_clock()) try self.step_tick();
                    return .cue_fired;
                }
            }
        };
        // A verb other than LOOK on a person turns the two toward each other (D-284).
        if (self.player_entity != .none and (item != .none or self.active_verb != .look_at)) {
            try host_mod.face_each_other(world, &self.spatial, self.player_entity, target);
        }
        if (item != .none) {
            // An item used on a person or prop: `Uses(player, item, target)` (D-094).
            const cues: VerbCues = if (self.decks.len > 0) self.decks[self.deck_index].cues else .{};
            if (self.player_entity == .none) return null;
            self.bind();
            if ((try self.vm.fire_cue(program, cues.use, self.player_entity, item, target)) != null) {
                self.narrate(.use_with, item, target);
                self.audio.enqueue_sfx(.click);
                if (run_tick) try self.step_tick();
                return .cue_fired;
            }
            self.set_banner(phrase_mod.text(world, .nothing_happens));
            if (run_tick and self.turn_clock()) try self.step_tick();
            return .cue_fired;
        }
        if (self.decks.len > 0) if (self.decks[self.deck_index].on_act) |hook| {
            self.bind();
            if (try hook(self, self.active_verb, target)) {
                self.record_snapshot();
                return .actor_interacted;
            }
        };
        const cues: VerbCues = if (self.decks.len > 0) self.decks[self.deck_index].cues else .{};
        const cue = cues.of(self.active_verb) orelse return null;
        // In a deck with drafts, whatever the player acts on becomes the weave target (D-071).
        self.distaff.target = target;
        if (self.player_entity == .none) return null;
        self.bind();
        // USE or TALK on the spellbook's prop opens its word menu instead of the cue (D-231).
        var spell_buf: [192]u8 = undefined;
        if (try host_mod.offer_spell_menu(&self.vm, program, self.player_entity, cue, target, &spell_buf)) |menu| {
            switch (menu) {
                .reply => |t| self.set_banner(t),
                else => self.audio.enqueue_sfx(.click),
            }
            return .actor_interacted;
        }
        // A prop's reply table answers a click as it answers a typed line (P59-06, D-276).
        if (host_mod.table_answers_first(&self.vm, program, self.player_entity, cue, target, null) == null and
            (try self.vm.fire_cue(program, cue, self.player_entity, target, null)) != null)
        {
            self.narrate(self.active_verb, .none, target);
            self.audio.enqueue_sfx(.click);
            if (run_tick) try self.step_tick();
            return .cue_fired;
        }
        if (command_mod.response_for(program.responses.items, cue, target, null)) |text| {
            self.set_banner(text);
            if (run_tick and self.turn_clock()) try self.step_tick();
            return .cue_fired;
        }
        if (self.active_verb == .look_at) {
            if (examine) |text| {
                // A prop with no description of its own reads as its name, in words.
                var ex_buf: [48]u8 = undefined;
                const name = world.get_entity_name(target) orelse "";
                self.set_banner(if (std.mem.eql(u8, text, name)) dialogue_panel.named(world, name, &ex_buf) else text);
                if (run_tick and self.turn_clock()) try self.step_tick();
                return .hotspot_inspected;
            }
        }
        self.set_banner(phrase_mod.text(world, .nothing_happens));
        if (run_tick and self.turn_clock()) try self.step_tick();
        return .cue_fired;
    }

    /// The item tray (D-094): one box per item the player carries (`Carries` or `InInventory`,
    /// D-007), laid out and drawn by the desktop window (D-097).
    pub const MAX_TRAY: usize = 8;
    pub const TraySlot = struct { item: EntityId, x: i32, y: i32, w: i32, h: i32, label_buf: [32]u8 = undefined, label_len: usize = 0 };

    /// What the player carries, at most eight, in the order the items were first named, so
    /// the tray keeps its order when facts are forgotten and the arena reorders.
    pub fn carried(self: *WasmRuntime, out: *[MAX_TRAY]EntityId) usize {
        if (self.player_entity == .none) return 0;
        const world = self.active_world();
        var n: usize = 0;
        for ([_][]const u8{ "InInventory", "Carries" }) |rel_name| {
            const rel = world.lookup_relation(rel_name) orelse continue;
            var it = world.query(self.player_entity, rel, null);
            while (it.next()) |f| {
                if (n >= MAX_TRAY) break;
                out[n] = EntityId.from_int(f.object_or_value);
                n += 1;
            }
        }
        std.mem.sort(EntityId, out[0..n], {}, struct {
            fn less(_: void, a: EntityId, b: EntityId) bool {
                return a.to_int() < b.to_int();
            }
        }.less);
        return n;
    }

    /// The tray's boxes where the desktop draws them (`renderer.inventory_layout`).
    pub fn tray_slots(self: *WasmRuntime, out: *[MAX_TRAY]TraySlot) []TraySlot {
        const frame = self.capture();
        var boxes: [MAX_TRAY]renderer.InventorySlot = undefined;
        const laid = renderer.inventory_layout(CANVAS_WIDTH, frame.inventory[0..frame.inventory_count], &boxes);
        for (laid, 0..) |box, i| {
            out[i] = .{ .item = frame.inventory[i].entity, .x = box.x, .y = renderer.bar_band_top(CANVAS_HEIGHT), .w = box.w, .h = renderer.BAR_BAND_H };
            const len = @min(box.label.len, out[i].label_buf.len);
            @memcpy(out[i].label_buf[0..len], box.label[0..len]);
            out[i].label_len = len;
        }
        return out[0..laid.len];
    }

    fn tray_hit(self: *WasmRuntime, x: i32, y: i32) ?EntityId {
        const frame = self.capture();
        const i = renderer.hit_test_inventory_item(x, y, CANVAS_WIDTH, CANVAS_HEIGHT, frame.inventory[0..frame.inventory_count]) orelse return null;
        return frame.inventory[i].entity;
    }

    /// Says what the player just did, such as "Hero uses Rope on Mooring Post.", before the
    /// cue's tick runs; a line the script says that tick replaces it. Without it, a handler that
    /// only changes state or animates gives no sign the click did anything (D-094).
    fn narrate(self: *WasmRuntime, verb: WasmVerb, item: EntityId, target: EntityId) void {
        var names: [3][48]u8 = undefined;
        const w = &self.world;
        const who = dialogue_panel.entity_name(w, self.player_entity, &names[0]) orelse phrase_mod.text(w, .player_fallback);
        const what = if (item != .none) dialogue_panel.entity_name(w, item, &names[1]) orelse phrase_mod.text(w, .thing_fallback) else "";
        const on = if (target != .none) dialogue_panel.entity_name(w, target, &names[2]) orelse phrase_mod.text(w, .thing_fallback) else "";
        // One whole sentence per verb, so a translation controls its word order (D-179).
        const key: phrase_mod.Key = switch (verb) {
            .walk => .narrate_walk,
            .look_at => .narrate_look,
            .talk_to => .narrate_talk,
            .pick_up => .narrate_take,
            .use_with => .narrate_use,
        };
        var buf: [160]u8 = undefined;
        const line = if (item != .none and target != .none)
            phrase_mod.render(w, .narrate_use_on, &.{ .{ .slot = "actor", .value = who }, .{ .slot = "thing", .value = what }, .{ .slot = "target", .value = on } }, &buf)
        else
            phrase_mod.render(w, key, &.{ .{ .slot = "actor", .value = who }, .{ .slot = "target", .value = if (item != .none) what else on } }, &buf);
        self.notice(line catch return);
    }

    /// A click on a carried item (D-094). LOOK fires the look cue on it, or reads its name.
    /// Any other verb uses it: an item the script answers on its own (`Uses(player, item)`)
    /// is used at once; any other is taken in hand for the next click. With an item already in
    /// hand, a second item is combined with it (`Uses(player, held, clicked)`, then the other
    /// order, since a script names the pair one way round), and the same item is put away.
    fn click_item(self: *WasmRuntime, item: EntityId) anyerror!BrowserActionTag {
        const program = if (self.program) |*p| p else return .none;
        const world = self.active_world();
        const cues: VerbCues = if (self.decks.len > 0) self.decks[self.deck_index].cues else .{};
        var name_buf: [48]u8 = undefined;
        const name = dialogue_panel.entity_name(world, item, &name_buf) orelse phrase_mod.text(world, .thing_fallback);
        var buf: [96]u8 = undefined;
        self.bind();
        const in_custom = self.sync_verbset(self.capture()) != null;
        if (!in_custom and self.active_verb == .look_at) {
            if ((try self.vm.fire_cue(program, cues.look, self.player_entity, item, null)) != null) {
                self.narrate(.look_at, .none, item);
                try self.step_tick();
                return .cue_fired;
            }
            self.set_banner(std.fmt.bufPrint(&buf, "It's the {s}.", .{name}) catch name);
            if (self.turn_clock()) try self.step_tick();
            return .hotspot_inspected;
        }
        const held = self.selected_item;
        if (held == item) {
            self.selected_item = .none;
            self.notice(std.fmt.bufPrint(&buf, "Put the {s} away.", .{name}) catch "Put away.");
            return .item_selected;
        }
        if (held != .none) {
            self.selected_item = .none;
            const fired = (try self.vm.fire_cue(program, cues.use, self.player_entity, held, item)) != null or
                (try self.vm.fire_cue(program, cues.use, self.player_entity, item, held)) != null;
            if (fired) {
                self.narrate(.use_with, held, item);
                self.audio.enqueue_sfx(.click);
                try self.step_tick();
            } else {
                self.set_banner("Those don't go together.");
                if (self.turn_clock()) try self.step_tick();
            }
            return .cue_fired;
        }
        if ((try self.vm.fire_cue(program, cues.use, self.player_entity, item, null)) != null) {
            self.narrate(.use_with, item, .none);
            self.audio.enqueue_sfx(.click);
            try self.step_tick();
            return .cue_fired;
        }
        self.selected_item = item;
        self.active_verb = .use_with;
        self.notice(std.fmt.bufPrint(&buf, "Use the {s} on what? Right-click to put it away.", .{name}) catch "Use it on what?");
        return .item_selected;
    }

    /// Moves the player through an exit whose mark its walk ended on this tick (D-094).
    /// `walking_before` is whether the player was walking when the tick began. A walk to act
    /// on something (D-092) never exits, though the mark beside a prop may be an exit mark:
    /// the player went there for the prop, not to leave.
    fn take_exit(self: *WasmRuntime, walking_before: bool) !void {
        if (self.player_entity == .none or self.decks.len == 0) return;
        if (!walking_before or self.approach != null or self.spatial.is_moving(self.player_entity)) return;
        _ = try self.exit_here();
    }

    /// Takes the exit on the mark the player stands on, if there is one; true if it did.
    fn exit_here(self: *WasmRuntime) !bool {
        if (self.player_entity == .none or self.decks.len == 0) return false;
        const deck_exits = self.decks[self.deck_index].exits;
        // The deck's own exits first, then the script's room-block exits (D-199).
        const exit = (if (self.program) |*program|
            try host_mod.take_any_exit_here(&self.world, &self.spatial, &self.vm, deck_exits, program, self.player_entity)
        else
            try host_mod.take_exit_here(&self.world, &self.spatial, &self.vm, deck_exits, self.player_entity)) orelse return false;
        self.approach = null;
        var name_buf: [48]u8 = undefined;
        var buf: [80]u8 = undefined;
        self.notice(phrase_mod.render(&self.world, .arrive_scene, &.{.{ .slot = "scene", .value = dialogue_panel.named(&self.world, exit.to_scene, &name_buf) }}, &buf) catch exit.to_scene);
        return true;
    }

    fn active_player(self: *WasmRuntime) EntityId {
        if (self.player_entity != .none) return self.player_entity;
        const w = self.active_world();
        if (self.program) |*p| {
            if (host_mod.player_actor(p)) |name| {
                if (w.lookup_entity(name)) |e| return e;
            }
        }
        return w.lookup_entity("Player") orelse .none;
    }

    fn write_query_text(out: []u8, text: []const u8) usize {
        const n = @min(text.len, out.len);
        @memcpy(out[0..n], text[0..n]);
        return n;
    }

    /// Steps through hint tiers on the banner for `[H]` (P48-19, D-176): tier 1 first, then each
    /// successive tier on repeat presses for the same need, wrapping to tier 1 past the last tier.
    pub fn show_hint(self: *WasmRuntime) !BrowserActionTag {
        const program = if (self.program) |*p| p else {
            self.set_banner("No hints available.");
            return .hint_shown;
        };
        if (program.goals.items.len == 0) {
            self.set_banner("No hints available.");
            return .hint_shown;
        }
        const world = self.active_world();
        const actor = self.active_player();
        const asked_num: u8 = if (self.hint_need != .none)
            @min(@as(u8, @intCast(hint_mod.MAX_TIERS)), self.hint_tier + 1)
        else
            1;
        var buf: [256]u8 = undefined;
        var found = try host_mod.hint(world, program, actor, hint_mod.Tier.fromInt(asked_num) orelse .room, &buf);
        if (found) |h| {
            if (self.hint_need != .none and (h.need != self.hint_need or h.tier.number() <= self.hint_tier)) {
                found = try host_mod.hint(world, program, actor, .room, &buf);
            }
        }
        if (found) |h| {
            self.hint_need = h.need;
            self.hint_tier = h.tier.number();
            self.set_banner(h.text);
        } else {
            self.hint_need = .none;
            self.hint_tier = 1;
            self.set_banner("Every goal is already met.");
        }
        return .hint_shown;
    }

    /// Writes the active hint at `tier_num` (1 = room, 2 = thing, 3 = relation, 4+ = authored)
    /// into `out` and returns the byte count (0 when unavailable or all goals hold).
    pub fn query_hint(self: *WasmRuntime, tier_num: u8, out: []u8) usize {
        const program = if (self.program) |*p| p else return 0;
        const tier = hint_mod.Tier.fromInt(tier_num) orelse return 0;
        var buf: [256]u8 = undefined;
        const found = (host_mod.hint(self.active_world(), program, self.active_player(), tier, &buf) catch return 0) orelse return 0;
        return write_query_text(out, found.text);
    }

    /// Queries a declared decision by entity `name`. Returns stage (`0` idle, `1` done, `-1` not
    /// seeded or unknown) and writes the chosen option's script name into `out`.
    pub fn query_decision(self: *WasmRuntime, name: []const u8, out: []u8, out_len: *usize) i32 {
        out_len.* = 0;
        const world = self.active_world();
        const entity = world.lookup_entity(name) orelse return -1;
        const st = host_mod.decision(world, entity);
        const stage = st.stage orelse return -1;
        if (st.chosen) |c| {
            if (world.get_entity_name(c)) |cname| out_len.* = write_query_text(out, cname);
        }
        return @intFromEnum(stage);
    }

    /// Queries a declared dilemma by entity `name`. Returns stage (`0` idle, `1` done,
    /// `2` awaits_evidence, `-1` not seeded or unknown) and writes the outcome's script name.
    pub fn query_dilemma(self: *WasmRuntime, name: []const u8, out: []u8, out_len: *usize) i32 {
        out_len.* = 0;
        const world = self.active_world();
        const entity = world.lookup_entity(name) orelse return -1;
        const st = host_mod.dilemma(world, entity);
        const stage = st.stage orelse return -1;
        if (st.outcome) |o| {
            if (world.get_entity_name(o)) |oname| out_len.* = write_query_text(out, oname);
        }
        return @intFromEnum(stage);
    }

    /// Queries a character's value on `axis_name` as known by the player, returning `-10..+10`
    /// when known or `UNKNOWN_VALUE` (`-128`) when unknown or unset.
    pub fn query_known_value(self: *WasmRuntime, character_name: []const u8, axis_name: []const u8) i32 {
        const world = self.active_world();
        const character = world.lookup_entity(character_name) orelse return UNKNOWN_VALUE;
        const axis = world.lookup_entity(axis_name) orelse return UNKNOWN_VALUE;
        const kv = host_mod.known_value(world, self.active_player(), character, axis);
        if (!kv.known or kv.value == null) return UNKNOWN_VALUE;
        return kv.value.?;
    }

    fn has_drafts(self: *const WasmRuntime) bool {
        return if (self.program) |*p| p.drafts.items.len > 0 else false;
    }

    /// A note key in a deck with drafts (D-071): adds the note within the reach the script grants
    fn sync_distaff(self: *WasmRuntime) void {
        if (!self.has_drafts()) return;
        const show_octave = draft_mod.uses_eighth_note(self.program.?.drafts.items);
        self.distaff.show_octave = show_octave;
        const fallback: u8 = if (show_octave) draft_mod.MAX_NOTES else draft_mod.BASE_NOTES;
        self.distaff.set_reach_from(self.active_world(), self.player_entity, "DistaffReach", fallback);
    }

    /// Plays one distaff note (`C` through `B`, plus `8` for `C5` when drafts exist), guards reach against
    /// (`DistaffReach` on the player, else seven or eight), and weaves the fourth note's phrase on the
    /// last person or prop acted on. Two ticks run, so a weave queued by the handler dispatches
    /// and its own handler speaks, as on desktop (D-029, P69-01).
    pub fn play_note(self: *WasmRuntime, key_code: u8) !BrowserActionTag {
        if (!self.has_drafts() or self.player_entity == .none) return .none;
        const note: draft_mod.Note = if (key_code == '8') .C5 else switch (std.ascii.toUpper(key_code)) {
            'C' => .C,
            'D' => .D,
            'E' => .E,
            'F' => .F,
            'G' => .G,
            'A' => .A,
            'B' => .B,
            else => return .none,
        };
        self.sync_distaff();
        if (!self.distaff.can_play(note)) {
            self.distaff.clear();
            self.set_banner("That note is beyond the distaff's reach.");
            return .note_played;
        }
        self.audio.enqueue_note(@intFromEnum(note));
        const phrase = self.distaff.press(note) orelse return .note_played;
        if (self.distaff.target == .none) {
            self.set_banner("Act on something first: it becomes what the draft is woven on.");
            return .note_played;
        }
        self.bind();
        try self.hold_move();
        const program = &self.program.?;
        const fiber = try self.vm.weave_notes(program, self.player_entity, phrase, self.distaff.target);
        self.distaff.outcome = if (fiber != null) .woven else .fizzled;
        self.audio.enqueue_sfx(if (fiber != null) .weave_success else .weave_fizzle);
        try self.step_tick();
        try self.step_tick();
        if (fiber == null) self.set_banner("The draft unravels.");
        return .note_played;
    }

    /// Answers the open dialogue with option `index` (D-046): a scripted choice resumes its
    /// fiber and ticks so the body runs; a host-generated choice goes to the deck's `on_choice`
    /// with its action id (D-071). An index past the offered options does nothing.
    pub fn answer(self: *WasmRuntime, index: usize) !void {
        self.bind();
        try self.hold_move();
        const selection = (try self.vm.choose(index)) orelse return;
        self.audio.enqueue_sfx(.dialogue_blip);
        if (selection.is_scripted()) {
            try self.step_tick();
        } else if (self.decks.len > 0 and self.decks[self.deck_index].on_choice != null) {
            try self.decks[self.deck_index].on_choice.?(self, selection.action);
            self.record_snapshot();
        } else if (self.program) |*program| {
            // The spellbook's word menu (D-231): a full triple casts on the tick that follows,
            // and a fizzle says so.
            var spell_buf: [192]u8 = undefined;
            if (try host_mod.answer_spell_menu(&self.vm, program, self.player_entity, selection, &spell_buf)) |menu| {
                switch (menu) {
                    .cast => try self.step_tick(),
                    .reply => |t| self.set_banner(t),
                    .opened, .closed => {},
                }
                self.record_snapshot();
                return;
            }
            // A duel's round (D-226): each line of the exchange waits for a click (D-080), and
            // the winner's handler speaks on the tick after the duel ends.
            var buf: [320]u8 = undefined;
            const result = (try host_mod.answer_duel(&self.vm, program, selection.action, &buf)) orelse return;
            for (result.slice()) |line| self.queue_or_log(line.speaker, line.text);
            if (result.winner != null) {
                try self.step_tick();
                var spoken: [4]host_mod.SpeechLine = undefined;
                const n = host_mod.speech_lines(self.active_world(), &self.vm, &spoken);
                for (spoken[0..n]) |line| self.queue_or_log(line.speaker, line.text);
            }
            self.record_snapshot();
        }
    }

    /// Puts each `say` line from this tick into the banner log. Offered choices are drawn in the
    /// dialogue panel (D-077), so each line adds cleanly to the message log. Under `speech:
    /// click` or `timed` (D-332) each line also opens a message box, with the speaker's portrait
    /// when the script gives one (D-330); the log keeps the history either way.
    fn show_story(self: *WasmRuntime) void {
        var lines: [16]host_mod.SpeechLine = undefined;
        const count = host_mod.speech_lines(self.active_world(), &self.vm, &lines);
        // A log the player hid (P74-29, D-379) boxes its lines as `speech: click` does.
        const boxed = self.speech() != .log or !self.window.log_visible;
        // The ending's own words are on its card (P76-07), so they open no box ahead of it.
        const ending = host_mod.ending_text(self.active_world(), lines[0..count]);
        if (ending) |text| if (!self.game_over_shown) self.window.menu.set_ended(text);
        for (lines[0..count]) |line| {
            var buf: [512]u8 = undefined;
            const shown = host_mod.format_speech_line(self.active_world(), line, &buf);
            // A boxed line opens its own box; the log keeps it either way (D-332, D-333).
            if (boxed) {
                self.log_banner(shown);
                if (self.window.cards and ending != null and line.text.ptr == ending.?.ptr) continue;
                if (self.speech() == .above and self.window.say_above(line.speaker, line.text)) {} else self.queue_message(line.speaker, line.text);
            } else self.set_banner(shown);
        }
    }

    /// Where the script shows its `say` lines (`speech:`, D-332); `log` without a script.
    pub fn speech(self: *const WasmRuntime) compiler_mod.codegen.SpeechMode {
        return if (self.program) |*p| p.speech else .log;
    }

    /// Under `speech: click`, or with the log hidden by the player (D-379), a waiting message holds the clock, so a line cannot scroll away
    /// while the player reads it and nothing happens behind the box (D-332).
    pub fn reading(self: *const WasmRuntime) bool {
        return (self.speech() == .click or (self.speech() == .log and !self.window.log_visible)) and self.messages.pending();
    }

    /// Whether the page's timer advances the clock now: not paused, the clock runs (D-188), no
    /// `speech: click` box waits to be read (D-332), and no ask waits for an answer (P74-10).
    pub fn timer_ticks(self: *WasmRuntime) bool {
        return !self.is_paused and !self.window.menu.open and self.clock_runs() and !self.reading() and !host_mod.game_over(self.active_world()) and !host_mod.asking(self.active_world());
    }

    /// Opens or closes the menu, from the P key or the page's button. Nothing in the World
    /// changes: it is no turn, and a save or a rewind never sees it (D-381).
    pub fn toggle_menu(self: *WasmRuntime) void {
        if (self.window.menu.card != null) return;
        if (self.window.menu.open) return self.window.menu.close();
        self.sync_menu();
        _ = self.window.open_menu(.main);
    }

    /// Turns on the opening and ending cards (P76-07, D-390), which a page asks for once its
    /// saves are in place. `page_title` names a game whose script gives no title; `opening` is
    /// false for a game begun again on the same page. True when the opening card is up.
    pub fn use_cards(self: *WasmRuntime, page_title: []const u8, opening: bool) bool {
        self.window.cards = true;
        const title = (if (self.compiled_program()) |p| p.title else null) orelse page_title;
        if (!opening or title.len == 0) return false;
        self.sync_menu();
        self.window.open_title(title);
        return true;
    }

    /// Keeps the run as the ending card's Undo and a typed UNDO bring it back: before the
    /// player's last move, made by a click or a button as well as by typing (P76-07, D-390).
    fn hold_move(self: *WasmRuntime) !void {
        // A branch's facts must never come back as the real world's.
        if (self.active_world() != &self.world or host_mod.input_locked(&self.world)) return;
        self.bind();
        if (self.endings) |*e| try e.turn.record(&self.vm);
    }

    /// What the menu may offer here: the slots and the sound are the page's to say.
    fn sync_menu(self: *WasmRuntime) void {
        self.read_slots();
        self.window.audio_bridge = &self.audio;
        const menu = &self.window.menu;
        const program = self.compiled_program();
        menu.offers.slots = if (program != null) self.slots_kept else 0;
        menu.offers.restart = self.decks.len > 0;
        // A deck whose host runs part of the game has that part in no snapshot, and a branch's
        // run is not the one the snapshot holds.
        const deck: ?*const Deck = if (self.decks.len > 0) &self.decks[self.deck_index] else null;
        const hosted = if (deck) |d| d.on_act != null or d.on_choice != null else false;
        menu.offers.undo = !hosted and self.active_world() == &self.world and if (self.endings) |*e| e.turn.held else false;
        host_mod.sync_menu(menu, self.active_world(), program, self.player_entity);
    }

    /// The volumes a page kept (P76-03, D-385); past the top step is the top step.
    pub fn set_volumes(self: *WasmRuntime, music: u32, effects: u32) void {
        const top = audio_mod.VOLUME_STEPS;
        self.window.audio_bridge = &self.audio;
        self.window.menu.sound.music = @intCast(@min(music, top));
        self.window.menu.sound.effects = @intCast(@min(effects, top));
        self.window.apply_sound();
    }

    /// Carries out what the menu picked.
    fn menu_choice(self: *WasmRuntime, action: renderer.UserAction) !BrowserActionTag {
        const menu = &self.window.menu;
        switch (action) {
            .save_slot => |slot| menu.say((self.save_to(slot) catch self.refusal(.save_failed)).text),
            .load_slot => |slot| {
                const loaded = try self.restore_slot(slot);
                if (!loaded.ok) {
                    menu.say(loaded.text);
                } else {
                    menu.close();
                    self.set_banner(loaded.text);
                    if (self.decks.len > 0) if (self.decks[self.deck_index].on_load) |hook| try hook(self, loaded.text);
                    self.record_snapshot();
                }
            },
            .restart => {
                const again = try self.restart();
                if (!again.ok) {
                    menu.show(.main);
                    menu.say(again.text);
                } else self.record_snapshot();
            },
            .undo => {
                self.game_over_shown = false;
                const text = if (self.endings) |*e| (try e.carry_out(&self.vm, .undo)) orelse "" else "";
                self.run_replaced();
                self.set_banner(text);
                self.record_snapshot();
            },
            .toggle_sound => self.sound_asked = true,
            .none => return .none,
            else => {},
        }
        return .pause_toggled;
    }

    /// Whether the script gave P to a button of its own, which then keeps it (D-221).
    fn pause_key_taken(self: *const WasmRuntime) bool {
        const program = if (self.program) |*p| p else return false;
        for (program.buttons.items) |b| if (b.key == 'P') return true;
        return false;
    }

    /// The display clock from the page's, less the frames spent paused, so animations, talk, and
    /// timed boxes go on from where they stopped (D-381).
    pub fn set_animation_clock(self: *WasmRuntime, frames: u64) void {
        if (frames < self.paused_frames) self.paused_frames = 0;
        if (self.window.menu.open and frames >= self.window.animation_clock) {
            self.paused_frames = frames - self.window.animation_clock;
        } else self.window.animation_clock = frames - self.paused_frames;
    }

    /// An event while the menu is open: the menu's own, and a developer's keys, which return
    /// null to be routed as usual. Nothing behind it hears a click or a key.
    fn menu_event(self: *WasmRuntime, ev: BrowserInputEvent) !?BrowserActionTag {
        self.sync_menu();
        const w = self.window;
        switch (ev.kind) {
            .pointer_move, .touch_move => {
                w.menu.hover(ev.x, ev.y, CANVAS_WIDTH, CANVAS_HEIGHT);
                return .hover_updated;
            },
            .touch_start, .pointer_down => return try self.menu_choice(w.menu_click(self.capture(), ev.x, ev.y)),
            // The command bar may still hold the keyboard, and its page sends characters.
            .key_down, .char => {
                const code = ev.key_code;
                if (w.clock_keys()) switch (code) {
                    // The Studio's and the proofs' Pause button presses Space.
                    ' ' => {
                        // A card waits for a pick; there is no pause to end.
                        if (w.menu.card != null) return .none;
                        w.menu.close();
                        self.is_paused = false;
                        return .pause_toggled;
                    },
                    'n', 'N', 'r', 'R', 'i', 'I' => return null,
                    else => {},
                };
                const sym: renderer.Keycode = switch (code) {
                    // A script button that holds P keeps it here too.
                    'p', 'P' => if (self.pause_key_taken()) return .none else renderer.key('p'),
                    '1'...'9', 13, 27 => code,
                    // The DOM's numbers for the arrows are also characters, such as `&` and `(`.
                    38 => if (ev.kind == .char) return .none else renderer.Keys.up,
                    40 => if (ev.kind == .char) return .none else renderer.Keys.down,
                    37 => if (ev.kind == .char) return .none else renderer.Keys.left,
                    39 => if (ev.kind == .char) return .none else renderer.Keys.right,
                    else => return .none,
                };
                const tag = try self.menu_choice(w.menu_key(self.capture(), sym));
                // A developer's pause left behind the menu ends with it, as on the desktop.
                if (!w.menu.open) self.is_paused = false;
                return tag;
            },
            else => return .none,
        }
    }

    /// Under `speech: timed` the box showing now closes once its speaker would stop talking
    /// (`talk.frames_for`, D-298), on the page's display clock (D-332).
    fn expire_message(self: *WasmRuntime) void {
        if (self.speech() != .timed and self.speech() != .above) return;
        const front = self.messages.front() orelse {
            _ = self.messages.expire(self.window.animation_clock, 0);
            return;
        };
        _ = self.messages.expire(self.window.animation_clock, talk_mod.frames_for(front.text().len));
    }

    /// Queues a click-through message (D-080). `speaker` is an entity name or empty.
    pub fn queue_message(self: *WasmRuntime, speaker: []const u8, text: []const u8) void {
        self.messages.push(speaker, text);
    }

    /// Queues a message that has not been logged yet (a duel's exchange); one dropped for a
    /// full queue goes to the log instead, so no line is lost unseen (P74-17, D-366).
    pub fn queue_or_log(self: *WasmRuntime, speaker: []const u8, text: []const u8) void {
        if (self.messages.push_or_drop(speaker, text)) {
            var buf: [text_limits.LOG_LINE]u8 = undefined;
            self.log_banner(beats_mod.log_form(speaker, text, &buf));
        }
    }

    /// Records the whole run into the next slot: the world, then the walking agents and the
    /// VM with its dice in the save's own form, then the branch (D-184), so a scrub restores
    /// routines and rolls as they were.
    pub fn record_snapshot(self: *WasmRuntime) void {
        // After one moment outgrows its slot, recording pauses until a load or restart: a run
        // only grows its names and facts, so each later moment would serialize up to a slot's
        // bytes for nothing and repeat the notice every tick (P74-14, D-363).
        if (self.snapshot_overflowed) return;
        var writer: std.Io.Writer = .fixed(self.snapshot_scratch);
        const recorded = blk: {
            self.write_moment(&writer) catch break :blk false;
            break :blk true;
        };
        if (!recorded) {
            // A moment too large for its slot is not kept, and the player is told, so the
            // timeline never looks complete when it has a gap (D-238).
            self.snapshot_overflowed = true;
            self.notice("This moment is too large to keep for rewinding.");
            return;
        }
        const slot = self.snapshot_head;
        @memcpy(self.snapshot_bufs[slot][0..writer.end], self.snapshot_scratch[0..writer.end]);
        self.snapshot_lens[slot] = writer.end;
        self.snapshot_ticks[slot] = self.clock();
        self.snapshot_head = (slot + 1) % MAX_WASM_SNAPSHOTS;
        if (self.snapshot_count < MAX_WASM_SNAPSHOTS) {
            self.snapshot_count += 1;
        }
        if (self.clock() > self.max_history_tick) {
            self.max_history_tick = self.clock();
        }
    }

    /// Notes the names the program holds now as its own (P74-15, D-365): `count` from the
    /// start of the registry, which later ticks only add to. A count past the registry, which
    /// no caller passes, marks none.
    fn mark_program_names(self: *WasmRuntime, count: u32) void {
        if (self.world.names_checksum(count)) |crc| {
            self.program_names = count;
            self.program_names_crc = crc;
        } else {
            self.program_names = 0;
            self.program_names_crc = self.world.names_checksum(0).?;
        }
    }

    /// One rewind moment: the program-name count and checksum, the world without those names,
    /// the walking agents and the VM in the save's form, then the branch (D-184, D-365).
    pub fn write_moment(self: *WasmRuntime, writer: *std.Io.Writer) !void {
        try writer.writeInt(u32, self.program_names, .little);
        try writer.writeInt(u32, self.program_names_crc, .little);
        try self.world.save_state_after(writer, self.program_names);
        try save_mod.write_spatial_state(writer, &self.spatial, save_mod.SAVE_VERSION);
        try save_mod.write_vm_state(writer, &self.vm, save_mod.SAVE_VERSION);
        if (self.hypervisor) |hv| try write_temporal(hv, writer, self.program_names);
    }

    /// The hypervisor's part of a snapshot (D-071): whether a branch is live, its world, and the
    /// countdown and collapse state. The browser keeps its own compact form, because its slots
    /// are small and its branch is restored in place rather than re-read into a new World.
    fn write_temporal(hv: *TemporalHypervisor, writer: anytype, program_names: u32) !void {
        try writer.writeByte(@intFromBool(hv.branch_world != null));
        // A branch is cloned from the primary world, so it opens with the same program names.
        if (hv.branch_world) |*branch| try branch.save_state_after(writer, program_names);
        try writer.writeInt(u64, hv.ticks_elapsed, .little);
        try writer.writeByte(@intFromEnum(hv.collapse_state));
        if (hv.branch_world != null) try (hv.branch_dice orelse return error.InvalidSnapshot).write(writer);
    }

    fn read_temporal(self: *WasmRuntime, hv: *TemporalHypervisor, reader: anytype, program_names: u32) !void {
        const had_branch = (try reader.takeByte()) != 0;
        if (had_branch) {
            // A rewind to before a collapse brings the branch back: clone a world to restore over.
            if (hv.branch_world == null) hv.branch_world = try self.world.clone(self.allocator);
            try hv.branch_world.?.restore_state_after(reader, program_names);
        } else if (hv.branch_world) |*branch| {
            branch.deinit();
            hv.branch_world = null;
        }
        hv.branch_active = had_branch;
        hv.ticks_elapsed = try reader.takeInt(u64, .little);
        hv.collapse_state = std.enums.fromInt(hypervisor_mod.BranchCollapseState, try reader.takeByte()) orelse return error.InvalidSnapshot;
        hv.branch_dice = if (had_branch) try dice_mod.Dice.read(reader) else null;
    }

    pub fn scrub_to_tick(self: *WasmRuntime, target_tick: u64) void {
        var best_slot: ?usize = null;
        var best_diff: u64 = std.math.maxInt(u64);
        var i: usize = 0;
        while (i < self.snapshot_count) : (i += 1) {
            const t = self.snapshot_ticks[i];
            const diff = if (t >= target_tick) t - target_tick else target_tick - t;
            if (diff < best_diff) {
                best_diff = diff;
                best_slot = i;
            }
        }
        if (best_slot) |slot| {
            // A held action belongs to the timeline being left, and so does the glide (D-312).
            self.approach = null;
            self.window.cut_motion();
            // A failed read below leaves the VM where it was mid-restore; `read_temporal` can
            // free the branch arena the VM is still bound to, so every exit rebinds it to the
            // world that is current then (D-235).
            defer self.bind();
            var fbs: std.Io.Reader = .fixed(self.snapshot_bufs[slot][0..self.snapshot_lens[slot]]);
            // `rewinds reroll` keeps the run's dice going through a scrub (D-184).
            const reroll = if (self.compiled_program()) |program| program.rewinds_reroll else false;
            const dice = self.vm.dice;
            const live_branch_dice = if (self.hypervisor) |hv| hv.branch_dice else null;
            // The moment's program names must be the ones live now, checked before anything is
            // restored (P74-15, D-365).
            const names = fbs.takeInt(u32, .little) catch return;
            const crc = fbs.takeInt(u32, .little) catch return;
            if (self.world.names_checksum(names) != crc) {
                self.notice("That moment belongs to an older build.");
                return;
            }
            self.world.restore_state_after(&fbs, names) catch return;
            save_mod.read_spatial_state(&fbs, &self.spatial, save_mod.SAVE_VERSION) catch return;
            save_mod.read_vm_state(&fbs, &self.vm, save_mod.SAVE_VERSION) catch return;
            if (reroll) self.vm.dice = dice;
            if (self.hypervisor) |hv| {
                self.read_temporal(hv, &fbs, names) catch {
                    self.notice("Could not restore the tangent world here.");
                    return;
                };
                if (reroll and hv.branch_world != null) {
                    if (live_branch_dice) |bd| hv.branch_dice = bd;
                }
            }
            self.is_paused = true;
            var buf: [64]u8 = undefined;
            const msg = std.fmt.bufPrint(&buf, "Scrubbed timeline to Tick {d}.", .{self.clock()}) catch "Scrubbed timeline.";
            self.notice(msg);
        }
    }

    /// Creates the deck's temporal hypervisor over the primary world (D-071).
    pub fn attach_hypervisor(self: *WasmRuntime) !*TemporalHypervisor {
        if (self.hypervisor) |hv| return hv;
        const hv = try self.allocator.create(TemporalHypervisor);
        hv.* = TemporalHypervisor.init(self.allocator, &self.world);
        hv.run_seed = self.seed;
        self.hypervisor = hv;
        return hv;
    }

    /// The runtime's clock, which the timeline, header, and page read: the active world's tick
    /// (D-071). A branch is forked from the primary with its tick and runs on from it.
    pub fn clock(self: *WasmRuntime) u64 {
        return self.active_world().current_tick;
    }

    /// The world the player is in: the live branch, else the primary world.
    pub fn active_world(self: *WasmRuntime) *World {
        if (self.hypervisor) |hv| {
            hv.primary_world = &self.world;
            return hv.active_world();
        }
        return &self.world;
    }

    /// Points the VM at this runtime's active World, SpatialSystem, and chunk. The runtime is
    /// returned by value from `init`, so every entry point that reaches the VM calls this first.
    pub fn bind(self: *WasmRuntime) void {
        self.vm.world = self.active_world();
        self.vm.branch_dice = if (self.hypervisor) |hv| hv.active_dice() else null;
        self.vm.spatial = &self.spatial;
        self.vm.chunk = if (self.program) |*program| &program.chunk else &self.chunk;
        // The profile reads the real world, never a branch (D-360).
        if (self.vm.profile != null) {
            self.profile.world = &self.world;
            self.vm.profile = &self.profile;
        }
    }

    /// Steps one discrete simulation tick across the active scenario spine.
    /// The deck's program declares `clock: turns` (D-188).
    pub fn turn_clock(self: *const WasmRuntime) bool {
        return if (self.program) |*p| p.turn_clock else false;
    }

    /// Whether the clock may advance on the page's timer: always in realtime, and in a turn
    /// game while the player walks or waits for an arrived `approach` to trigger its action.
    pub fn clock_runs(self: *WasmRuntime) bool {
        if (!self.turn_clock()) return true;
        if (self.approach != null) return true;
        return self.player_entity != .none and self.spatial.is_moving(self.player_entity);
    }

    /// One tick, then, in a turn game, the ticks that settle the turn: while handlers the tick
    /// queued wait for the next one, up to `MAX_SETTLE_TICKS` more (D-270).
    pub fn step_tick(self: *WasmRuntime) anyerror!void {
        try self.step_tick_once();
        const program = if (self.program) |*p| p else return;
        var settled: usize = 0;
        while (host_mod.settle_more(&self.vm, program, settled)) : (settled += 1) {
            try self.step_tick_once();
        }
    }

    fn step_tick_once(self: *WasmRuntime) anyerror!void {
        self.bind();
        try self.release_approach();
        if (self.program) |*program| {
            const walking_before = self.player_entity != .none and self.spatial.is_moving(self.player_entity);
            _ = try host_mod.tick(&self.vm, program);
            self.show_story();
            try self.take_exit(walking_before);
            // After the exit check: being placed is not arriving, so a player set down on a
            // doorway mark does not walk straight back out through it (D-036, D-208).
            // A walk to act on something in the room left behind is dropped with it.
            if (try host_mod.follow_transition(&self.vm, &self.spatial, self.player_entity)) self.approach = null;
            self.sync_audio();
            // `game over` shows its prompt itself, once: the page has no other way to say that
            // RESTART, RESTORE, and UNDO exist (jam F10, D-351). The clock then stops (timer_ticks).
            const over = host_mod.game_over(self.active_world());
            // With cards the ending card offers the same as buttons (P76-07, D-390).
            if (over and !self.game_over_shown) {
                self.sync_menu();
                if (!self.window.ending_card()) self.set_banner(host_mod.game_over_prompt(&self.vm));
            }
            self.game_over_shown = over;
        } else {
            try self.vm.step_tick();
        }

        const before = self.clock();
        if (self.decks.len > 0) {
            if (self.decks[self.deck_index].after_tick) |rule| try rule(self);
        }
        // A branch that collapsed this tick hands the clock back to the primary world, which sat
        // still while the branch ran. The primary takes up the branch's tick so the timeline
        // never runs backwards (D-071).
        if (self.clock() < before) self.world.current_tick = before;
        self.bind();
        if (self.program) |*p| {
            if (try host_mod.reconcile_party_player(&self.vm, p, self.player_entity)) |next| {
                self.player_entity = next;
                self.selected_item = .none;
                self.approach = null;
                self.window.cut_motion();
            }
        }

        self.record_snapshot();
    }

    /// Plays the script's `index`-th active party member (P50-25, D-222, P68-03): the stage
    /// follows them, a held item and a walk to act stay with the one who was playing, and no tick
    /// passes.
    pub fn switch_member(self: *WasmRuntime, index: usize) !bool {
        const program = if (self.program) |*p| p else return false;
        var party_buf: [display_mod.MAX_PARTY_MEMBERS]EntityId = undefined;
        const members = host_mod.active_party(self.active_world(), program, &party_buf);
        if (index >= members.len) return false;
        const member = members[index];
        if (member == self.player_entity) return false;
        self.bind();
        self.selected_item = .none;
        self.approach = null;
        try host_mod.switch_player(&self.vm, program, member);
        self.player_entity = member;
        var name_buf: [48]u8 = undefined;
        var buf: [80]u8 = undefined;
        const name = dialogue_panel.entity_name(&self.world, member, &name_buf) orelse "them";
        self.notice(std.fmt.bufPrint(&buf, "Playing {s}.", .{name}) catch name);
        self.record_snapshot();
        return true;
    }

    /// Presses the script's `index`-th button for the player (P50-24, D-221) and takes the tick
    /// that answers it; a button no handler answers says so on the banner.
    pub fn press_button(self: *WasmRuntime, index: usize) !void {
        const program = if (self.program) |*p| p else return;
        if (index >= program.buttons.items.len or self.player_entity == .none) return;
        if (self.window.menu.open) return;
        self.bind();
        // A waiting button ignores the press while a choice set is open (D-373): no banner, no tick.
        if (host_mod.button_waits(&self.world, program, index)) return;
        try self.hold_move();
        self.approach = null;
        if (try host_mod.press_button(&self.vm, program, self.player_entity, index)) {
            try self.step_tick();
        } else {
            self.set_banner(phrase_mod.text(&self.world, .nothing_happens));
            self.record_snapshot();
        }
    }

    /// Runs the deck's page action `id` (D-095); a deck without one ignores it.
    pub fn deck_action(self: *WasmRuntime, id: u8) !void {
        if (self.decks.len == 0 or self.window.menu.open) return;
        const run = self.decks[self.deck_index].on_action orelse return;
        self.bind();
        try run(self, id);
        self.record_snapshot();
    }

    /// Triggers scenario-specific emergent or puzzle catalysts (`[S]`, `[F]`, `[G]`).
    pub fn trigger_catalyst(self: *WasmRuntime) !void {
        self.bind();
        const catalyst = if (self.decks.len > 0) self.decks[self.deck_index].catalyst else null;
        if (catalyst) |run| {
            try run(self);
        } else {
            self.set_banner("This deck has no catalyst.");
        }
        self.record_snapshot();
    }

    /// Dispatches a normalized browser mouse, keyboard, or touch event (P19-02, D-008, D-022).
    /// Routes one browser event. Under a turn clock (D-188), a click or key that acts on
    /// Something takes a turn when `act_now`, `click_item`, or `default_typed` handles it.
    pub fn dispatch_event(self: *WasmRuntime, ev: BrowserInputEvent) !BrowserActionTag {
        return try self.route_event(ev);
    }

    fn route_event(self: *WasmRuntime, ev: BrowserInputEvent) !BrowserActionTag {
        if (self.window.menu.open and !self.inspector_open) {
            if (try self.menu_event(ev)) |tag| return tag;
        }
        switch (ev.kind) {
            .pointer_move, .touch_move => {
                self.hovered_x = ev.x;
                self.hovered_y = ev.y;
                return .hover_updated;
            },
            .right_click => {
                // A right-click puts an item in hand away before it cycles the verb (D-094).
                if (self.selected_item != .none) {
                    self.selected_item = .none;
                    self.notice("Put it away.");
                    return .item_selected;
                }
                const frame = self.capture();
                const chrome = self.window.chrome_visible(frame);
                if (self.sync_verbset(frame)) |vs| {
                    self.active_custom_verb = @intCast((@as(usize, self.active_custom_verb) + 1) % vs.verbs.len);
                    var buf: [48]u8 = undefined;
                    const msg = std.fmt.bufPrint(&buf, "Active verb: {s}", .{vs.verbs[self.active_custom_verb].label}) catch "Verb changed";
                    self.notice(msg);
                    return .verb_changed;
                }
                if (!chrome) return .none;
                self.active_verb = self.active_verb.next();
                var buf: [48]u8 = undefined;
                const msg = std.fmt.bufPrint(&buf, "Active verb: {s}", .{self.active_verb.label()}) catch "Verb changed";
                self.notice(msg);
                return .verb_changed;
            },
            .touch_start, .pointer_down => {
                self.hovered_x = ev.x;
                self.hovered_y = ev.y;
                // Every place below is where the desktop window draws it (D-097).
                const frame = self.capture();
                const w = self.screen(frame);
                const chrome = w.chrome_visible(frame);
                const active_vs = self.sync_verbset(frame);

                // While the inspector is open, the stage belongs to it; the timeline still scrubs.
                const on_timeline = chrome and w.dev_hud and renderer.on_timeline(ev.x, ev.y, CANVAS_WIDTH);
                if (self.inspector_open and !on_timeline) {
                    return if (w.inspector_click(frame, ev.x, ev.y)) .inspector_navigated else .none;
                }

                // Two-finger touch tap cycles the active adventure verb
                if (ev.kind == .touch_start and ev.touch_points >= 2) {
                    if (active_vs) |vs| {
                        self.active_custom_verb = @intCast((@as(usize, self.active_custom_verb) + 1) % vs.verbs.len);
                        return .verb_changed;
                    } else if (chrome) {
                        self.active_verb = self.active_verb.next();
                        return .verb_changed;
                    }
                    return .none;
                }

                // 1. The timeline bar scrubs.
                if (chrome and w.dev_hud) if (renderer.hit_test_timeline(ev.x, ev.y, CANVAS_WIDTH, self.max_history_tick)) |target_tick| {
                    self.scrub_to_tick(target_tick);
                    return .timeline_scrubbed;
                };

                // A waiting message takes any other click as "continue" (D-080).
                if (self.messages.advance()) return .message_dismissed;

                // A scripted beat or an ended game takes no click on the world (D-274, D-275).
                if (host_mod.input_locked(self.active_world())) return .none;

                // A click on an offered choice answers it (D-077); elsewhere on the panel does
                // nothing.
                if (w.active_balloon) |*b| {
                    const panel = w.dialogue_panel_for(b);
                    if (renderer.hit_test_dialogue_panel(ev.x, ev.y, b, &panel)) |index| {
                        try self.answer(index);
                        return .dialogue_answered;
                    }
                    if (panel.rect.contains(ev.x, ev.y)) return .none;
                }

                // A party portrait plays that member (D-222), as on the desktop.
                if (chrome) if (renderer.hit_test_party_portrait(ev.x, ev.y, frame.party_count, CANVAS_WIDTH)) |p_idx| {
                    return if (try self.switch_member(p_idx)) .party_switched else .none;
                };

                // The distaff's note buttons (D-071, P69-01) take clicks before the world below them.
                if (frame.distaff.enabled) {
                    const dpanel = renderer.get_distaff_panel_rect(CANVAS_WIDTH, CANVAS_HEIGHT);
                    if (dpanel.contains(ev.x, ev.y)) {
                        if (renderer.hit_test_distaff_note_slots(ev.x, ev.y, CANVAS_WIDTH, CANVAS_HEIGHT, frame.distaff.reach, frame.distaff.effective_slots())) |deg| {
                            return try self.play_note("CDEFGAB8"[deg]);
                        }
                        return .none;
                    }
                }

                if (chrome) {
                    // A click on the command bar focuses it, as Enter does, and is no WALK to the
                    // ground drawn beneath it (D-296).
                    if (self.command_bar_on() and w.command_bar_click(ev.x, ev.y)) return .command_edited;

                    // 2. The verb bar, then the item tray.
                    if (active_vs) |vs| {
                        if (renderer.hit_test_verb_slot(ev.x, ev.y, CANVAS_HEIGHT, vs.verbs.len)) |slot| {
                            self.active_custom_verb = slot;
                            self.selected_item = .none;
                            return .verb_changed;
                        }
                    } else {
                        if (renderer.hit_test_verb_button(ev.x, ev.y, CANVAS_HEIGHT)) |verb| {
                            self.active_verb = @enumFromInt(@intFromEnum(verb));
                            self.selected_item = .none;
                            return .verb_changed;
                        }
                    }
                    if (self.tray_hit(ev.x, ev.y)) |item| return try self.click_item(item);
                }

                if (self.watching_other_scene()) {
                    self.notice("Watching another room (read-only). Toggle View to return.");
                    return .none;
                }

                const marks = frame.waypoints[0..frame.waypoint_count];

                // 3. With WALK, marks come first.
                if (active_vs == null and !frame.hud_hidden and !frame.player_unseen and self.active_verb == .walk) {
                    if (renderer.hit_test_waypoint(self.window.stage_point(ev.x, ev.y).x, self.window.stage_point(ev.x, ev.y).y, marks, CANVAS_WIDTH, CANVAS_HEIGHT)) |wp_id| {
                        if (self.player_entity != .none) {
                            self.approach = null;
                            const planned = try self.plan_walk(wp_id);
                            // Already standing on an exit mark: a click on it leaves (D-094).
                            if (!self.spatial.is_moving(self.player_entity) and try self.exit_here()) {
                                self.record_snapshot();
                                return .walk_issued;
                            }
                            if (planned or !self.spatial.waypoint_blocked(self.active_world(), wp_id)) self.walk_banner(wp_id) else self.notice("That way is blocked.");
                            return .walk_issued;
                        }
                    }
                }

                // 4. People, where the desktop draws them (D-088, D-097).
                const world = self.active_world();
                const people = frame.entities[0..frame.entity_count];
                // A click finds a person where they are drawn (D-312); the walk to them reads the
                // world's own positions, in the same order.
                if (renderer.hit_test_actor_in(self.window.stage_point(ev.x, ev.y).x, self.window.stage_point(ev.x, ev.y).y, self.window.moved(frame), CANVAS_WIDTH, CANVAS_HEIGHT, self.window.art)) |i| {
                    const who = people[i].entity;
                    if (self.selected_item != .none and who == self.selected_item) {
                        self.selected_item = .none;
                        self.notice("Action cancelled.");
                        return .item_selected;
                    }
                    if (self.selected_item == .none and active_vs == null and (self.active_verb == .use_with or frame.hud_hidden) and people[i].usable and who != self.player_entity) {
                        self.selected_item = who;
                        var name_buf: [48]u8 = undefined;
                        const name = dialogue_panel.entity_name(world, who, &name_buf) orelse phrase_mod.text(world, .someone);
                        var buf: [80]u8 = undefined;
                        self.notice(std.fmt.bufPrint(&buf, "Use {s} on what? Right-click to cancel.", .{name}) catch "Use on what?");
                        return .item_selected;
                    }
                    // The player can be clicked to use an item in hand on themself (D-094), or
                    // with a custom verbset active.
                    const on_self = who == self.player_entity and (active_vs != null or frame.hud_hidden or (self.selected_item != .none and self.active_verb == .use_with));
                    if (who != self.player_entity or on_self) {
                        if (try self.act_on(who, null)) |tag| return tag;
                    }
                    var name_buf: [48]u8 = undefined;
                    const name = dialogue_panel.entity_name(world, who, &name_buf) orelse phrase_mod.text(world, .someone);
                    var buf: [80]u8 = undefined;
                    const vlabel = if (active_vs) |vs| vs.verbs[self.active_custom_verb].label else if (frame.hud_hidden) "USE" else self.active_verb.label();
                    const msg = std.fmt.bufPrint(&buf, "[{s}] {s}", .{ vlabel, name }) catch name;
                    self.notice(msg);
                    return .actor_interacted;
                }

                // 5. Props.
                if (renderer.hit_test_hotspot_in(self.window.stage_point(ev.x, ev.y).x, self.window.stage_point(ev.x, ev.y).y, frame, CANVAS_WIDTH, CANVAS_HEIGHT, self.window.art)) |i| {
                    const target = frame.hotspots[i].entity;
                    for (self.spatial.hotspots.items) |hs| {
                        if (hs.entity != target) continue;
                        if (try self.act_on(hs.entity, hs.examine_text)) |tag| return tag;
                        // A prop with no description of its own reads as its name, in words.
                        var ex_buf: [48]u8 = undefined;
                        self.set_banner(if (std.mem.eql(u8, hs.examine_text, hs.name)) dialogue_panel.entity_name(world, hs.entity, &ex_buf) orelse hs.name else hs.examine_text);
                        return .hotspot_inspected;
                    }
                }

                // 6. Marks with any other stock verb: a walk.
                if (active_vs == null and !frame.hud_hidden and !frame.player_unseen) if (renderer.hit_test_waypoint(self.window.stage_point(ev.x, ev.y).x, self.window.stage_point(ev.x, ev.y).y, marks, CANVAS_WIDTH, CANVAS_HEIGHT)) |wp_id| {
                    if (self.player_entity != .none) {
                        if ((try self.plan_walk(wp_id)) or !self.spatial.waypoint_blocked(self.active_world(), wp_id)) self.walk_banner(wp_id) else self.notice("That way is blocked.");
                        return .walk_issued;
                    }
                };

                // 7. With WALK, open ground in a scene with walk areas: the floor point it picks,
                // past the mark nearest it with a clear line (P60-05, D-282), on the stage the
                // desktop window takes ground clicks on.
                if (active_vs == null and !frame.hud_hidden and !frame.player_unseen and self.active_verb == .walk and self.player_entity != .none and ev.y >= 72 and ev.y < CANVAS_HEIGHT - 76) {
                    if (renderer.walk_area_target(frame, self.window.art, self.window.stage_point(ev.x, ev.y).x, self.window.stage_point(ev.x, ev.y).y, CANVAS_WIDTH, CANVAS_HEIGHT)) |t| {
                        self.approach = null;
                        try self.hold_move();
                        const planned = if (t.spot) |spot| blk: {
                            const ok = try self.spatial.walk_to_spot(self.active_world(), self.player_entity, t.mark, spot, t.direct);
                            if (ok) self.is_paused = false;
                            break :blk ok;
                        } else try self.plan_walk(t.mark);
                        // The mark's ring marks a walk that ends on it; a spot has none.
                        if (planned) {
                            self.window.target_wp = if (t.spot == null) t.mark else null;
                            self.notice("Walking...");
                        } else self.notice("That way is blocked.");
                        return .walk_issued;
                    }
                }
                return .none;
            },
            .key_down => {
                // The command bar comes first (P34-04): focused, it takes every key, so no
                // shortcut fires while typing; unfocused, Enter focuses it unless a message or a
                // choice is waiting, as on desktop.
                if (self.command_bar_on()) {
                    if (self.window.command_bar_focused) return try self.command_key(ev.key_code);
                    if (ev.key_code == 13 and !self.messages.pending() and !self.choices_open()) {
                        self.window.command_bar_focused = true;
                        return .command_edited;
                    }
                }
                // Opening the inspector pauses the clock so the state holds still; closing
                // restores the earlier run state.
                if (ev.key_code == 'i' or ev.key_code == 'I') {
                    if (self.inspector_open) {
                        self.inspector_open = false;
                        self.is_paused = self.inspector_was_paused;
                    } else {
                        self.inspector_open = true;
                        self.inspector_was_paused = self.is_paused;
                        self.is_paused = true;
                    }
                    return .inspector_toggled;
                }
                // While the inspector is open its keys come first, the timeline keys still work,
                // and the clock, deck, and solve keys wait until it closes. The keys are the
                // desktop State page's (D-059), handled by the same window code.
                if (self.inspector_open) {
                    if (InspectorKey.desktop(ev.key_code)) |code| {
                        const frame = self.capture();
                        if (self.screen(frame).inspector_key(frame, code)) return .inspector_navigated;
                    }
                    if (ev.key_code != 'r' and ev.key_code != 'R') return .none;
                }
                // P opens the menu (P76-02, D-384), over a waiting box or question too, unless a
                // button of the script's holds the key.
                if ((ev.key_code == 'p' or ev.key_code == 'P') and !self.pause_key_taken()) {
                    self.toggle_menu();
                    return if (self.window.menu.open) .pause_toggled else .none;
                }
                // A waiting message takes Enter, Space, or the solve key as "continue" (D-080);
                // the number keys cannot answer the choices it hides.
                if (self.messages.pending()) switch (ev.key_code) {
                    13, ' ', 's', 'S' => {
                        _ = self.messages.advance();
                        return .message_dismissed;
                    },
                    '1'...'9' => return .none,
                    else => {},
                };
                // The clock is a developer's tool: a player who types without focusing the bar must
                // not rewind the run (D-380).
                if (!self.window.clock_keys()) switch (ev.key_code) {
                    ' ', 'n', 'N', 'r', 'R' => return .none,
                    else => {},
                };
                switch (ev.key_code) {
                    ' ' => {
                        self.is_paused = !self.is_paused;
                        return .pause_toggled;
                    },
                    'l', 'L' => {
                        self.window.log_key();
                        return .none;
                    },
                    'n', 'N' => {
                        try self.step_tick();
                        return .tick_stepped;
                    },
                    'r', 'R' => {
                        self.scrub_to_tick(0);
                        return .rewound;
                    },
                    'h', 'H' => {
                        return try self.show_hint();
                    },
                    'c', 'C', 'd', 'D', 'e', 'E', 'f', 'F', 'g', 'G', 'a', 'A', 'b', 'B' => {
                        return try self.play_note(ev.key_code);
                    },
                    's', 'S' => {
                        if (self.decks.len > 0 and self.decks[self.deck_index].catalyst != null) {
                            try self.trigger_catalyst();
                            return .catalyst_triggered;
                        }
                        return .none;
                    },
                    '1'...'9' => {
                        if (ev.key_code == '8' and self.has_drafts() and !self.choices_open()) {
                            return try self.play_note('8');
                        }
                        const idx: u8 = ev.key_code - '1';
                        // While a script deck's dialogue is open, the number keys answer it;
                        // a scripted choice ticks at once so its body runs.
                        if (self.program != null and dialogue_mod.view(self.active_world()) != null) {
                            try self.answer(idx);
                            return .dialogue_answered;
                        }
                        // With no dialogue open, an active multi-member party takes number keys (D-222, D-321).
                        if (self.program) |*p| {
                            var party_buf: [display_mod.MAX_PARTY_MEMBERS]EntityId = undefined;
                            if (host_mod.active_party(self.active_world(), p, &party_buf).len > 1) {
                                return if (try self.switch_member(idx)) .party_switched else .none;
                            }
                        }
                        // The keys choose between decks. A game on its own has none to choose, and
                        // a number pressed as a question closes must not start it over.
                        if (self.decks.len < 2) return .none;
                        if (idx >= self.decks.len or !self.decks[idx].keyed) return .none;
                        try self.load_deck(idx);
                        return .scenario_switched;
                    },
                    else => return .none,
                }
            },
            .touch_end => return .none,
            .char => {
                // Printable characters fill the focused command bar (P34-04); otherwise a page's
                // key_down for the same key has already done whatever the key does.
                if (!self.command_bar_on() or !self.window.command_bar_focused) return .none;
                if (ev.key_code < 32 or ev.key_code > 126) return .none;
                // An empty bar lets a number answer the open choices, as on desktop (D-142).
                if (self.program != null and self.window.command_bar_yields_digit(self.choice_count(), ev.key_code)) {
                    try self.answer(ev.key_code - '1');
                    return .dialogue_answered;
                }
                self.window.command_bar_text(&[_]u8{ev.key_code});
                return .command_edited;
            },
        }
    }

    /// The window's words as rows for a page too small to read them in (P76-05, D-387).
    pub fn phone_rows(self: *WasmRuntime, out: *phone_panel.Rows) void {
        // The buttons' words are phrases, which the menu reads from the world it is given here.
        self.sync_menu();
        const frame = self.capture();
        phone_panel.build(out, self.screen(frame), frame, .{
            .locked = host_mod.input_locked(self.active_world()),
            .hints = if (self.program) |*p| p.goals.items.len > 0 else false,
        });
    }

    /// A row of the phone panel was pressed: what a click on the drawn thing does, in the order
    /// `route_event` tries, so a menu, a waiting message, and a scripted beat hold here too.
    /// `kind`, `arg`, and `value` come from a page, so each is checked against what is there.
    pub fn press_row(self: *WasmRuntime, kind: u8, arg: usize, value: u8) !BrowserActionTag {
        const row = std.enums.fromInt(phone_panel.Kind, kind) orelse return .none;
        if (self.inspector_open) return .none;
        const w = self.window;
        if (w.menu.open) {
            if (row != .entry and row != .volume) return .none;
            self.sync_menu();
            return try self.menu_choice(w.menu_tap(arg, value));
        }
        if (self.messages.pending()) {
            if (row != .next) return .none;
            _ = self.messages.advance();
            return .message_dismissed;
        }
        if (host_mod.input_locked(self.active_world())) return .none;
        const frame = self.capture();
        _ = self.screen(frame);
        switch (row) {
            .choice => {
                if (arg >= self.choice_count()) return .none;
                try self.answer(arg);
                return .dialogue_answered;
            },
            .verb => {
                if (self.sync_verbset(frame)) |set| {
                    if (arg >= set.verbs.len) return .none;
                    self.active_custom_verb = @intCast(arg);
                } else self.active_verb = std.enums.fromInt(WasmVerb, arg) orelse return .none;
                self.selected_item = .none;
                return .verb_changed;
            },
            .item => return if (arg < frame.inventory_count) try self.click_item(frame.inventory[arg].entity) else .none,
            .member => return if (try self.switch_member(arg)) .party_switched else .none,
            .note_key => return if (arg < draft_mod.MAX_NOTES) try self.play_note("CDEFGAB8"[arg]) else .none,
            .hint => return try self.show_hint(),
            else => return .none,
        }
    }

    /// A finger's tap on the picture (P76-05, D-387). A prop a few CSS pixels wide is a hard thing
    /// to hit, so a tap on nothing acts on the nearest thing within `reach` frame pixels.
    pub fn tap(self: *WasmRuntime, x: i32, y: i32, reach: i32) !BrowserActionTag {
        const at = self.tap_point(x, y, reach) orelse return .none;
        return try self.dispatch_event(.{ .kind = .pointer_down, .x = at.x, .y = at.y });
    }

    /// Where a tap lands: the point itself when something is there or nothing is near; null on an
    /// open dialogue's card, whose drawn choices are too close together to tell apart by touch.
    fn tap_point(self: *WasmRuntime, x: i32, y: i32, reach: i32) ?CanvasPoint {
        const raw = CanvasPoint{ .x = x, .y = y };
        if (reach <= 0 or self.window.menu.open or self.inspector_open or self.messages.pending()) return raw;
        if (x < 0 or y < 0 or x >= CANVAS_WIDTH or y >= CANVAS_HEIGHT) return raw;
        const frame = self.capture();
        const w = self.screen(frame);
        const card: ?renderer.Rect = if (w.active_balloon) |*b| w.dialogue_panel_for(b).rect else null;
        if (card) |r| if (r.contains(x, y)) return null;
        // The bars, the timeline, and the distaff are the window's own buttons.
        const chrome = w.chrome_visible(frame);
        const floor: i32 = if (chrome) renderer.bar_band_top(CANVAS_HEIGHT) - 6 else CANVAS_HEIGHT;
        if (y >= floor or (chrome and w.dev_hud and renderer.on_timeline(x, y, CANVAS_WIDTH))) return raw;
        if (frame.distaff.enabled and renderer.get_distaff_panel_rect(CANVAS_WIDTH, CANVAS_HEIGHT).contains(x, y)) return raw;
        const STEP = 8;
        var r: i32 = 0;
        while (r <= @min(reach, MAX_REACH)) : (r += STEP) {
            // Points along the ring's square, near enough to a circle at these sizes.
            var side: i32 = -r;
            while (side <= r) : (side += STEP) {
                for ([_]CanvasPoint{
                    .{ .x = x + side, .y = y - r },
                    .{ .x = x + side, .y = y + r },
                    .{ .x = x - r, .y = y + side },
                    .{ .x = x + r, .y = y + side },
                }) |p| {
                    if (p.x < 0 or p.y < 0 or p.x >= CANVAS_WIDTH or p.y >= floor) continue;
                    if (card) |c| if (c.contains(p.x, p.y)) continue;
                    if (self.tap_hits(w, frame, p)) return p;
                }
            }
        }
        return raw;
    }

    fn tap_hits(self: *WasmRuntime, w: *renderer.DisplayWindow, frame: *const display_mod.RenderFrame, p: CanvasPoint) bool {
        w.update_hover(frame, p.x, p.y);
        if (w.hovered_party_member != null) return true;
        return switch (w.hover_target()) {
            .none => false,
            // An unseen player walks nowhere (D-375).
            .mark => !frame.player_unseen,
            .prop => true,
            // The player is in reach of most taps, and is meant only when hit.
            .person => frame.entities[w.hovered_actor.?].entity != self.player_entity,
        };
    }

    /// "Walking to <mark>...", and the mark's ring as the walk's target (D-093).
    fn walk_banner(self: *WasmRuntime, wp_id: WaypointId) void {
        self.window.target_wp = wp_id;
        const wp = self.spatial.graph.get_waypoint(wp_id) orelse return;
        const world = self.active_world();
        var buf: [64]u8 = undefined;
        var name_buf: [48]u8 = undefined;
        const msg = phrase_mod.render(world, .walking_to, &.{.{ .slot = "mark", .value = dialogue_panel.named(world, wp.name, &name_buf) }}, &buf) catch "Walking...";
        self.notice(msg);
    }

    /// The desktop frame for the current state (D-097), captured as the desktop hosts capture
    /// it, with the deck's status hook, the browser's timeline, and the tray in the browser's
    /// order (D-094). The pointer is valid until the next capture.
    pub fn capture(self: *WasmRuntime) *const display_mod.RenderFrame {
        const b = self.frame_bridge;
        b.set_status_hook(if (self.decks.len > 0) self.decks[self.deck_index].status_hook else null);
        // A script's active party draws its portraits (D-222, D-321); every other deck has none.
        var party_buf: [display_mod.MAX_PARTY_MEMBERS]EntityId = undefined;
        b.set_party(if (self.program) |*p| host_mod.active_party(self.active_world(), p, &party_buf) else &.{});
        b.active_player_character = if (self.player_entity != .none) self.player_entity else null;
        if (self.player_entity != .none) b.set_active_character(self.player_entity);
        b.player_unseen = if (self.program) |*p| host_mod.player_unseen(p, self.player_entity) else false;
        b.distaff = if (self.has_drafts()) &self.distaff else null;
        self.bind();
        if (self.watched()) |scene| {
            b.capture_scene(self.active_world(), &self.spatial, &self.vm, scene);
        } else {
            b.capture_frame(self.active_world(), &self.spatial, &self.vm);
        }
        b.back_buffer.tick = self.clock();
        b.back_buffer.max_history_tick = self.max_history_tick;
        var items: [MAX_TRAY]EntityId = undefined;
        const n = self.carried(&items);
        for (items[0..n], 0..) |item, i| {
            var slot = &b.back_buffer.inventory[i];
            slot.entity = item;
            const name = self.active_world().get_entity_name(item) orelse "?";
            const len = @min(name.len, slot.name.len);
            @memcpy(slot.name[0..len], name[0..len]);
            slot.name_len = @intCast(len);
        }
        b.back_buffer.inventory_count = n;
        b.swap();
        return b.get_frame();
    }

    /// The desktop window that draws the browser's frame, with the browser's state put into it:
    /// the verb, the item in hand, waiting messages, the open dialogue, what is under the pointer,
    /// and the banner. The window is re-pointed at the runtime first, which moves after `init`.
    pub fn screen(self: *WasmRuntime, frame: *const display_mod.RenderFrame) *renderer.DisplayWindow {
        dialogue_panel.use_display_names(self.active_world());
        const w = self.window;
        w.audio_bridge = &self.audio;
        if (self.program) |*p| {
            if (!p.art.is_empty()) w.set_art(&p.art);
            if (p.verbsets.items.len > 0) w.verbsets = p.verbsets.items;
        }
        w.canvas = renderer.Canvas.init(self.framebuffer, CANVAS_WIDTH, CANVAS_HEIGHT);
        w.theme = if (self.decks.len > 0) self.decks[self.deck_index].theme else null;
        w.backdrop_color = if (self.decks.len > 0) self.decks[self.deck_index].background else NO_DECK_BACKGROUND;
        const has_catalyst = self.decks.len > 0 and self.decks[self.deck_index].catalyst != null;
        w.footer_text = if (has_catalyst) BROWSER_FOOTER else BROWSER_FOOTER_NO_CATALYST;
        _ = self.sync_verbset(frame);
        w.active_verb = @enumFromInt(@intFromEnum(self.active_verb));
        w.active_custom_verb = self.active_custom_verb;
        w.last_verbset = self.last_verbset;
        w.selected_inventory_item = null;
        w.selected_tool_actor = null;
        if (self.selected_item != .none) {
            for (frame.inventory[0..frame.inventory_count], 0..) |item, i| {
                if (item.entity == self.selected_item) w.selected_inventory_item = i;
            }
            if (w.selected_inventory_item == null) {
                for (frame.entities[0..frame.entity_count]) |e| {
                    if (e.entity == self.selected_item and e.usable) w.selected_tool_actor = e.entity;
                }
            }
        }
        w.messages = self.messages;
        // A timed box closes on its own, so it shows no click hint (D-332).
        w.messages.timed = self.speech() == .timed or self.speech() == .above;
        w.sync_dialogue_balloon(frame);

        w.pause_key_taken = self.pause_key_taken();
        // An ended game keeps its log up, with the menu open or not (P76-06, D-388).
        w.menu.over = host_mod.game_over(self.active_world());
        if (w.menu.open or (w.cards and w.menu.over)) self.sync_menu();
        if (self.inspector_open or w.menu.open or self.watching_other_scene()) {
            w.hovered_choice = null;
            w.hovered_wp = null;
            w.hovered_hotspot = null;
            w.hovered_actor = null;
            w.hovered_party_member = null;
        } else w.update_hover(frame, self.hovered_x, self.hovered_y);

        return w;
    }

    /// The recorders a golden test lends the window's canvas for one drawn beat, so the frame
    /// can be measured against the message band (P43-05). The browser lends none.
    pub const CanvasProbes = struct {
        text: *canvas_mod.TextProbe,
        rect: *canvas_mod.RectProbe,
    };

    /// Draws the desktop window's frame into the framebuffer (D-097), and the state inspector
    /// over it while it is open (D-070), both by the window.
    pub fn render_frame(self: *WasmRuntime) void {
        self.render_frame_probed(null);
    }

    /// The same draw, recording what it paints when `probes` are lent (P43-05). `screen` makes
    /// the canvas, so the probes are set after it and before the window draws.
    pub fn render_frame_probed(self: *WasmRuntime, probes: ?CanvasProbes) void {
        self.sync_distaff();
        self.expire_message();
        const frame = self.capture();
        const w = self.screen(frame);
        if (probes) |p| if (w.canvas) |*cv| {
            cv.text_probe = p.text;
            cv.rect_probe = p.rect;
        };
        // The browser keeps its own message queue; lend it so a waiting speaker talks (D-298).
        w.talk_messages = &self.messages;
        defer w.talk_messages = null;
        w.render_frame(frame, self.is_paused);
        // A `speech: above` line whose speaker was not on the stage opens a box (D-352).
        for (w.take_spilled()) |b| self.queue_message(b.who(), b.text());
        if (self.inspector_open) w.render_state_overlay(frame);
    }

    /// A pixel of the last frame drawn.
    pub fn pixel(self: *const WasmRuntime, x: i32, y: i32) RgbaColor {
        const v = renderer.Canvas.init(self.framebuffer, CANVAS_WIDTH, CANVAS_HEIGHT);
        return v.get_pixel(x, y);
    }

    /// The open dialogue's panel where the desktop draws it, or null.
    pub fn dialogue_panel_now(self: *WasmRuntime) ?renderer.DialoguePanel {
        const w = self.screen(self.capture());
        const b = &(w.active_balloon orelse return null);
        return w.dialogue_panel_for(b);
    }
};

// =============================================================================
// 3. Freestanding WebAssembly Global State & C-ABI Exports (P19-01, P19-02, P32-04)
// =============================================================================

/// Emits the `wasm_*` C-ABI exports for a build whose decks are `decks` (P32-04, D-042).
/// Call it from a `comptime` block in the wasm build's root file; the engine's own module
/// (`src/wasm_engine.zig`) and the proofs' (`proofs/wasm_main.zig`) differ only in their decks.
pub fn export_runtime(comptime decks: []const Deck) void {
    const Exports = struct {
        // A general-purpose allocator under a fixed ceiling (D-071): freed memory is reused, so a
        // tangent world dropped and re-forked across rewinds does not leak, and allocation still
        // fails at `WASM_HEAP_LIMIT` rather than growing without bound.
        var global_heap = CappedAllocator{ .child = std.heap.wasm_allocator, .limit = WASM_HEAP_LIMIT };
        // The runtime is about 1.2 MB. Held as `?WasmRuntime = null` it was an initialised
        // global, so the module carried 1.2 MB of zero bytes in its data section; `undefined`
        // plus a flag leaves it uninitialised memory that costs nothing to download (P30-02,
        // D-067).
        var global_runtime: WasmRuntime = undefined;
        var runtime_ready: bool = false;
        // The 1280x720 frame (D-097) and rewinding ring (D-331), uninitialised in static `.bss`
        // so they cost zero download bytes and leave the capped heap intact.
        var framebuffer: [FRAMEBUFFER_BYTES]u8 = undefined;
        var snapshot_storage: SnapshotStorage = undefined;
        // The profile the last runtime held, kept through `wasm_init`, so a run started again
        // (the Studio's Run after an edit) keeps the kept facts with no storage behind it.
        var profile_stash: std.ArrayListUnmanaged(u8) = .empty;
        var profile_stash_key: [profile_mod.MAX_KEY]u8 = undefined;
        var profile_stash_key_len: usize = 0;

        fn runtime() ?*WasmRuntime {
            return if (runtime_ready) &global_runtime else null;
        }

        /// The page passes its seed as two 32-bit halves (D-184); a page that passes only the
        /// scenario sends zeros, which mean the default seed, so older pages are unchanged.
        fn wasm_init(scenario_id: u8, seed_low: u32, seed_high: u32) callconv(.c) void {
            if (runtime_ready) {
                const held = &global_runtime.profile;
                profile_stash.clearRetainingCapacity();
                profile_stash_key_len = 0;
                if (held.key_len > 0 and !held.read_only) {
                    if (profile_stash.appendSlice(global_heap.allocator(), held.bytes.items)) |_| {
                        @memcpy(profile_stash_key[0..held.key_len], held.key());
                        profile_stash_key_len = held.key_len;
                    } else |_| {}
                }
                global_runtime.deinit();
            }
            runtime_ready = false;
            const given = @as(u64, seed_high) << 32 | seed_low;
            const seed = if (given == 0) dice_mod.DEFAULT_SEED else given;
            global_runtime.init_in_place_with_snapshots(global_heap.allocator(), decks, scenario_id, &framebuffer, seed, &snapshot_storage, false) catch return;
            runtime_ready = true;
            if (profile_stash_key_len > 0 and std.mem.eql(u8, global_runtime.profile.key(), profile_stash_key[0..profile_stash_key_len]))
                _ = global_runtime.load_profile(profile_stash.items);
        }

        /// The running game's profile key (P74-09, D-360); empty when it keeps no relation.
        /// The page stores the profile under `bespoke.profile.<key>`.
        fn wasm_profile_key_ptr() callconv(.c) [*]const u8 {
            const rt = runtime() orelse return @ptrCast(&query_buf);
            return &rt.profile.key_buf;
        }

        fn wasm_profile_key_len() callconv(.c) u32 {
            const rt = runtime() orelse return 0;
            return rt.profile.key_len;
        }

        /// Room for a stored profile of `len` bytes; the page writes it there, then calls
        /// `wasm_profile_load(len)`. Returns 0 when `len` is zero or over the cap.
        fn wasm_profile_reserve(len: u32) callconv(.c) usize {
            const rt = runtime() orelse return 0;
            const ptr = rt.reserve_profile(len) orelse return 0;
            return @intFromPtr(ptr);
        }

        /// Lays the reserved profile into the game: 1 when it read, 0 when it was refused.
        fn wasm_profile_load(len: u32) callconv(.c) u8 {
            const rt = runtime() orelse return 0;
            if (len != rt.profile_in.items.len) return 0;
            return @intFromBool(rt.load_profile(rt.profile_in.items));
        }

        /// 1 once after a tick changed the kept facts, so the page copies the profile to its storage.
        fn wasm_profile_changed() callconv(.c) u8 {
            const rt = runtime() orelse return 0;
            defer rt.profile.changed = false;
            return @intFromBool(rt.profile.changed);
        }

        fn wasm_profile_ptr() callconv(.c) [*]const u8 {
            const rt = runtime() orelse return @ptrCast(&query_buf);
            return rt.profile.bytes.items.ptr;
        }

        fn wasm_profile_len() callconv(.c) u32 {
            const rt = runtime() orelse return 0;
            return @intCast(rt.profile.bytes.items.len);
        }

        fn wasm_load_scenario(scenario_id: u8) callconv(.c) void {
            const seed = if (runtime_ready) global_runtime.seed else dice_mod.DEFAULT_SEED;
            wasm_init(scenario_id, @truncate(seed), @truncate(seed >> 32));
        }

        fn wasm_step_tick() callconv(.c) void {
            if (runtime()) |rt| {
                // The page calls this on its own timer; a turn clock ignores it unless the
                // player is walking (D-188).
                if (rt.timer_ticks()) {
                    rt.step_tick() catch {};
                    rt.render_frame();
                }
            }
        }

        fn wasm_render_frame() callconv(.c) void {
            if (runtime()) |rt| {
                rt.render_frame();
            }
        }

        /// The message log's switch (P74-29, D-379): 0 when this game has none, 1 while the log
        /// is on (shown or faded), 2 while the player has it hidden.
        fn wasm_log_state() callconv(.c) u8 {
            const rt = runtime() orelse return 0;
            if (!rt.window.log_toggles()) return 0;
            return if (rt.window.log_hidden) 2 else 1;
        }

        /// Shows or hides the log; for a page's button, which must work while
        /// the command bar has the keyboard.
        fn wasm_toggle_log() callconv(.c) void {
            if (runtime()) |rt| {
                rt.window.toggle_log();
                rt.render_frame();
            }
        }

        /// The game menu (P75-02, P76-02, D-384): 0 when this page has none, 1 while the game
        /// runs, 2 while the menu is open and the game waits.
        fn wasm_pause_state() callconv(.c) u8 {
            const rt = runtime() orelse return 0;
            if (rt.window.menu.open) return 2;
            return 1;
        }

        /// Opens or closes the menu, as the P key does; for a page's button, which must work while the
        /// command bar has the keyboard or the script holds P.
        fn wasm_toggle_pause() callconv(.c) void {
            if (runtime()) |rt| {
                rt.toggle_menu();
                rt.render_frame();
            }
        }

        /// F8 on a page (D-333): shows or hides the developer HUD.
        fn wasm_toggle_dev_hud() callconv(.c) void {
            if (runtime()) |rt| {
                rt.window.toggle_dev_hud();
                rt.render_frame();
            }
        }

        /// Sets the animation clock to the 60 Hz display frames shown since the page started
        /// (P46-03, D-152). The page derives it from elapsed time, so a fast monitor or a
        /// redraw on input does not speed animations up.
        fn wasm_set_animation_clock(frames: u32) callconv(.c) void {
            if (runtime()) |rt| rt.set_animation_clock(frames);
        }

        /// How far through the tick the page's clock stands, in thousandths (D-312). A page
        /// that calls it before each draw sees people and the camera glide between ticks; one
        /// that never does draws each tick's own positions.
        fn wasm_set_tick_progress(thousandths: u32) callconv(.c) void {
            if (runtime()) |rt| rt.window.tick_progress = @intCast(@min(thousandths, 1000));
        }

        fn wasm_framebuffer_ptr() callconv(.c) [*]const u8 {
            // Valid memory of the right length before a runtime exists, so the page can read it
            // without a check.
            return &framebuffer;
        }

        fn wasm_framebuffer_len() callconv(.c) usize {
            return FRAMEBUFFER_BYTES;
        }

        fn wasm_on_pointer_down(x: i32, y: i32) callconv(.c) u8 {
            if (runtime()) |rt| {
                const tag = rt.dispatch_event(.{ .kind = .pointer_down, .x = x, .y = y }) catch .none;
                rt.render_frame();
                return @intFromEnum(tag);
            }
            return 0;
        }

        fn wasm_on_pointer_move(x: i32, y: i32) callconv(.c) u8 {
            if (runtime()) |rt| {
                const tag = rt.dispatch_event(.{ .kind = .pointer_move, .x = x, .y = y }) catch .none;
                return @intFromEnum(tag);
            }
            return 0;
        }

        /// A finger's tap (P76-05, D-387): a click that, when it meets nothing, acts on the
        /// nearest thing within `reach` frame pixels.
        fn wasm_on_tap(x: i32, y: i32, reach: i32) callconv(.c) u8 {
            if (runtime()) |rt| {
                const tag = rt.tap(x, y, reach) catch .none;
                rt.render_frame();
                return @intFromEnum(tag);
            }
            return 0;
        }

        var panel_rows: phone_panel.Rows = .{};

        /// The phone panel's rows (P76-05, D-387), written afresh at `wasm_panel_ptr`; returns
        /// their length in bytes. Each is a kind, flags, an `arg`, a value, the length of its
        /// text (two bytes, low first), and the text.
        fn wasm_panel_rows() callconv(.c) u32 {
            const rt = runtime() orelse return 0;
            rt.phone_rows(&panel_rows);
            return @intCast(panel_rows.len);
        }

        fn wasm_panel_ptr() callconv(.c) [*]const u8 {
            return &panel_rows.buf;
        }

        /// A press on a row, named by its kind and `arg`; a volume goes to `value`.
        fn wasm_panel_press(kind: u8, arg: u8, value: u8) callconv(.c) u8 {
            const rt = runtime() orelse return 0;
            const tag = rt.press_row(kind, arg, value) catch .none;
            rt.render_frame();
            return @intFromEnum(tag);
        }

        fn wasm_on_right_click(x: i32, y: i32) callconv(.c) u8 {
            if (runtime()) |rt| {
                const tag = rt.dispatch_event(.{ .kind = .right_click, .x = x, .y = y }) catch .none;
                rt.render_frame();
                return @intFromEnum(tag);
            }
            return 0;
        }

        fn wasm_on_key_down(key_code: u8) callconv(.c) u8 {
            if (runtime()) |rt| {
                const tag = rt.dispatch_event(.{ .kind = .key_down, .key_code = key_code }) catch .none;
                rt.render_frame();
                return @intFromEnum(tag);
            }
            return 0;
        }

        /// A typed character (the page sends `event.key` when it is one character), for the
        /// command bar of a deck that has one (P34-04).
        fn wasm_on_char(code: u8) callconv(.c) u8 {
            if (runtime()) |rt| {
                const tag = rt.dispatch_event(.{ .kind = .char, .key_code = code }) catch .none;
                rt.render_frame();
                return @intFromEnum(tag);
            }
            return 0;
        }

        /// True while a command bar has the keyboard, so a page holds back its own shortcuts.
        fn wasm_command_bar_focused() callconv(.c) u8 {
            if (runtime()) |rt| return @intFromBool(rt.command_bar_on() and rt.window.command_bar_focused and !rt.window.menu.open);
            return 0;
        }

        fn wasm_on_touch(kind_id: u8, x: i32, y: i32, points: u8) callconv(.c) u8 {
            if (runtime()) |rt| {
                const kind: BrowserEventKind = switch (kind_id) {
                    0 => .touch_start,
                    1 => .touch_move,
                    else => .touch_end,
                };
                const tag = rt.dispatch_event(.{ .kind = kind, .x = x, .y = y, .touch_points = points }) catch .none;
                rt.render_frame();
                return @intFromEnum(tag);
            }
            return 0;
        }

        fn wasm_scrub_to_tick(target_tick: u32) callconv(.c) void {
            if (runtime()) |rt| {
                rt.scrub_to_tick(target_tick);
                rt.render_frame();
            }
        }

        fn wasm_get_tick() callconv(.c) u32 {
            if (runtime()) |rt| {
                return @intCast(rt.clock());
            }
            return 0;
        }

        /// 1 while a script deck's dialogue is open, so a page can send number keys to it
        /// instead of switching decks (D-069).
        /// Turns saving on (P59-07, D-277; slots since P76-02, D-384): a page calls it with the
        /// number of saved games it keeps, 1 to 4, once it knows its storage works. The menu then
        /// shows Save and Load, and `game over` offers RESTORE.
        fn wasm_saves_enable(slots: u8) callconv(.c) void {
            if (runtime()) |rt| {
                rt.slots_kept = @min(slots, menu_mod.SLOTS);
                rt.vm.offers_restore = rt.slots_kept > 0;
            }
        }

        /// The number of a slot written since the last call, 1 to 4, selected for
        /// `wasm_save_ptr` and `wasm_save_len` so the page can copy it to its storage; 0 when
        /// there is none.
        fn wasm_save_changed() callconv(.c) u8 {
            const rt = runtime() orelse return 0;
            if (rt.slots_changed == 0) return 0;
            rt.slot_selected = @ctz(rt.slots_changed);
            rt.slots_changed &= rt.slots_changed - 1;
            return rt.slot_selected + 1;
        }

        /// Selects slot `slot`, 1 to 4, for the save calls that follow. Slot 1 is selected first.
        fn wasm_save_select(slot: u8) callconv(.c) void {
            if (runtime()) |rt| if (slot >= 1 and slot <= menu_mod.SLOTS) {
                rt.slot_selected = slot - 1;
            };
        }

        /// Turns on the opening and ending cards (P76-07, D-390). The page writes its own title, `len`
        /// bytes, at `wasm_query_ptr`, for a game whose script gives none, and passes `opening` as 0
        /// when it begins the game again. Call it after the saves are in place. Returns 1 when
        /// the opening card is up.
        fn wasm_use_cards(len: u32, opening: u8) callconv(.c) u8 {
            const rt = runtime() orelse return 0;
            const up = rt.use_cards(query_buf[0..@min(len, query_buf.len)], opening != 0);
            rt.render_frame();
            return @intFromBool(up);
        }

        /// The card that is up: 1 the opening, 2 the ending, 0 none. A card is the menu, so
        /// `wasm_pause_state` is 2 meanwhile.
        fn wasm_card() callconv(.c) u8 {
            const rt = runtime() orelse return 0;
            const card = rt.window.menu.card orelse return 0;
            return if (card == .opening) 1 else 2;
        }

        /// The page says whether its sound is on, which also gives the menu a Sound entry.
        fn wasm_set_sound(on: u8) callconv(.c) void {
            if (runtime()) |rt| {
                rt.window.menu.offers.sound = true;
                rt.window.menu.sound.on = on != 0;
            }
        }

        /// The volumes the page kept from the last visit, 0 to 10 (P76-03, D-385); call it after
        /// each `wasm_init`. Without it both are at 10, the game's own mix.
        fn wasm_set_volumes(music: u32, effects: u32) callconv(.c) void {
            if (runtime()) |rt| rt.set_volumes(music, effects);
        }

        /// The volumes as the menu left them, for the page to keep.
        fn wasm_music_volume() callconv(.c) u32 {
            return if (runtime()) |rt| rt.window.menu.sound.music else audio_mod.VOLUME_STEPS;
        }

        fn wasm_effects_volume() callconv(.c) u32 {
            return if (runtime()) |rt| rt.window.menu.sound.effects else audio_mod.VOLUME_STEPS;
        }

        /// 1 once after the menu's Sound was picked. A page asks inside the click or key it just
        /// sent, since a browser starts sound only from one.
        fn wasm_sound_asked() callconv(.c) u8 {
            const rt = runtime() orelse return 0;
            defer rt.sound_asked = false;
            return @intFromBool(rt.sound_asked);
        }

        fn wasm_save_ptr() callconv(.c) [*]const u8 {
            const rt = runtime() orelse return @ptrCast(&query_buf);
            return rt.save_slots[rt.slot_selected].items.ptr;
        }

        fn wasm_save_len() callconv(.c) u32 {
            const rt = runtime() orelse return 0;
            return @intCast(rt.save_slots[rt.slot_selected].items.len);
        }

        /// Room for a saved game the page read from its storage; the page writes `len` bytes
        /// there before its next call. Returns 0 when `len` is zero or too large.
        fn wasm_save_reserve(len: u32) callconv(.c) usize {
            const rt = runtime() orelse return 0;
            const ptr = rt.reserve_save(len) orelse return 0;
            return @intFromPtr(ptr);
        }

        fn wasm_message_pending() callconv(.c) u8 {
            if (runtime()) |rt| return @intFromBool(rt.messages.pending());
            return 0;
        }

        fn wasm_dialogue_open() callconv(.c) u8 {
            if (runtime()) |rt| return @intFromBool(dialogue_mod.view(rt.active_world()) != null);
            return 0;
        }

        var audio_samples: [2 * AUDIO_MAX_FRAMES]i16 = undefined;

        /// Renders `frames` stereo frames (at most 4096) of the engine synthesizer at
        /// `wasm_audio_sample_rate` into a buffer and returns it; the page plays it through Web
        /// Audio (D-071). Silence before a runtime exists.
        fn wasm_audio_render(frames: u32) callconv(.c) [*]const i16 {
            const n: usize = @min(frames, AUDIO_MAX_FRAMES);
            if (runtime()) |rt| {
                rt.audio.render_samples(audio_samples[0 .. 2 * n]);
            } else {
                @memset(audio_samples[0 .. 2 * n], 0);
            }
            return &audio_samples;
        }

        fn wasm_audio_sample_rate() callconv(.c) u32 {
            return audio_mod.SAMPLE_RATE;
        }

        /// 1 while the state inspector is open (D-070); the clock is paused then.
        fn wasm_inspector_open() callconv(.c) u8 {
            if (runtime()) |rt| return @intFromBool(rt.inspector_open);
            return 0;
        }

        /// How many members the script's `party` line lists (P50-25, D-222); the number keys
        /// switch between them while no dialogue is open.
        fn wasm_party_count() callconv(.c) u8 {
            if (runtime()) |rt| if (rt.program) |*p| return @intCast(p.party.items.len);
            return 0;
        }

        /// How many `button` lines the script wrote (P50-24, D-221).
        fn wasm_button_count() callconv(.c) u8 {
            if (runtime()) |rt| if (rt.program) |*p| return @intCast(p.buttons.items.len);
            return 0;
        }

        /// Writes button `i`'s label to the query buffer and returns its length (0 for none).
        fn wasm_button_label(i: u8) callconv(.c) u32 {
            query_len = 0;
            if (runtime()) |rt| if (rt.program) |*p| if (i < p.buttons.items.len) {
                const label = p.buttons.items[i].label;
                const n = @min(label.len, query_buf.len);
                @memcpy(query_buf[0..n], label[0..n]);
                query_len = @intCast(n);
            };
            return query_len;
        }

        /// Button `i`'s key, an uppercase letter or digit, or 0 for none.
        fn wasm_button_key(i: u8) callconv(.c) u8 {
            if (runtime()) |rt| if (rt.program) |*p| if (i < p.buttons.items.len) return p.buttons.items[i].key;
            return 0;
        }

        /// 1 while pressing button `i` would do nothing because it waits for an open choice set
        /// (P74-26, D-373); a page shows it disabled.
        fn wasm_button_waiting(i: u8) callconv(.c) u8 {
            if (runtime()) |rt| if (rt.program) |*p| return @intFromBool(rt.window.menu.open or host_mod.button_waits(&rt.world, p, i));
            return 0;
        }

        /// 1 when the game is first person (`player <Name> unseen`, D-375): nothing walks, so a
        /// page's help says so instead of "Click a mark to walk".
        fn wasm_player_unseen() callconv(.c) u8 {
            if (runtime()) |rt| if (rt.program) |*p| return @intFromBool(host_mod.player_unseen(p, rt.player_entity));
            return 0;
        }

        /// Presses button `i` for the player and takes the tick that answers it.
        fn wasm_press_button(i: u8) callconv(.c) void {
            if (runtime()) |rt| {
                rt.press_button(i) catch {};
                rt.render_frame();
            }
        }

        /// Runs the deck's page action `id`, for a page's own button (D-095).
        fn wasm_deck_action(id: u8) callconv(.c) void {
            if (runtime()) |rt| {
                rt.deck_action(id) catch {};
                rt.render_frame();
            }
        }

        /// The active verb's index (WALK 0 to USE 4), so a page's own verb buttons can follow
        /// the canvas, which changes the verb when an item is taken in hand (D-094).
        fn wasm_active_verb() callconv(.c) u8 {
            if (runtime()) |rt| return @intFromEnum(rt.active_verb);
            return 0;
        }

        /// Selects verb `index` (WALK 0 to USE 4) and puts away an item in hand, as a click on
        /// the canvas verb bar does, so a page's own buttons need not know where that bar is.
        fn wasm_set_verb(index: u8) callconv(.c) void {
            if (runtime()) |rt| {
                if (index > 4) return;
                rt.active_verb = @enumFromInt(index);
                rt.selected_item = .none;
                rt.render_frame();
            }
        }

        var query_buf: [256]u8 = undefined;
        var query_len: u32 = 0;

        fn wasm_query_ptr() callconv(.c) [*]u8 {
            return &query_buf;
        }

        fn wasm_query_len() callconv(.c) u32 {
            return query_len;
        }

        fn wasm_hint(tier: u8) callconv(.c) u32 {
            query_len = 0;
            if (runtime()) |rt| {
                query_len = @intCast(rt.query_hint(tier, &query_buf));
                return query_len;
            }
            return 0;
        }

        fn wasm_decision(name_len: u32) callconv(.c) i32 {
            query_len = 0;
            if (runtime()) |rt| {
                if (name_len == 0 or name_len > query_buf.len) return -1;
                var name_buf: [query_buf.len]u8 = undefined;
                @memcpy(name_buf[0..name_len], query_buf[0..name_len]);
                var len: usize = 0;
                const stage = rt.query_decision(name_buf[0..name_len], &query_buf, &len);
                query_len = @intCast(len);
                return stage;
            }
            return -1;
        }

        fn wasm_dilemma(name_len: u32) callconv(.c) i32 {
            query_len = 0;
            if (runtime()) |rt| {
                if (name_len == 0 or name_len > query_buf.len) return -1;
                var name_buf: [query_buf.len]u8 = undefined;
                @memcpy(name_buf[0..name_len], query_buf[0..name_len]);
                var len: usize = 0;
                const stage = rt.query_dilemma(name_buf[0..name_len], &query_buf, &len);
                query_len = @intCast(len);
                return stage;
            }
            return -1;
        }

        fn wasm_known_value(char_len: u32, axis_len: u32) callconv(.c) i32 {
            query_len = 0;
            if (runtime()) |rt| {
                if (char_len == 0 or axis_len == 0) return UNKNOWN_VALUE;
                if (char_len > query_buf.len or axis_len > query_buf.len - char_len) return UNKNOWN_VALUE;
                const char_name = query_buf[0..char_len];
                const axis_name = query_buf[char_len .. char_len + axis_len];
                return rt.query_known_value(char_name, axis_name);
            }
            return UNKNOWN_VALUE;
        }

        fn wasm_get_fact_count() callconv(.c) u32 {
            if (runtime()) |rt| {
                return @intCast(rt.active_world().fact_count());
            }
            return 0;
        }

        /// Submits a UTF-8 command line written into `wasm_query_ptr()[0..len]` through the
        /// active deck's `on_typed` hook (or default typed-command handler) (P49-02, D-191).
        /// Returns 1 on success, 0 if no runtime is active, the length is invalid, or dispatch fails.
        fn wasm_submit_command(len: u32) callconv(.c) u8 {
            const rt = runtime() orelse return 0;
            if (len > query_buf.len or rt.window.menu.open) return 0;
            var line_buf: [256]u8 = undefined;
            @memcpy(line_buf[0..len], query_buf[0..len]);
            rt.submit_command(line_buf[0..len]) catch return 0;
            rt.render_frame();
            return 1;
        }
    };
    @export(&Exports.wasm_init, .{ .name = "wasm_init" });
    @export(&Exports.wasm_submit_command, .{ .name = "wasm_submit_command" });
    @export(&Exports.wasm_dialogue_open, .{ .name = "wasm_dialogue_open" });
    @export(&Exports.wasm_message_pending, .{ .name = "wasm_message_pending" });
    @export(&Exports.wasm_saves_enable, .{ .name = "wasm_saves_enable" });
    @export(&Exports.wasm_save_changed, .{ .name = "wasm_save_changed" });
    @export(&Exports.wasm_save_select, .{ .name = "wasm_save_select" });
    @export(&Exports.wasm_use_cards, .{ .name = "wasm_use_cards" });
    @export(&Exports.wasm_card, .{ .name = "wasm_card" });
    @export(&Exports.wasm_set_sound, .{ .name = "wasm_set_sound" });
    @export(&Exports.wasm_set_volumes, .{ .name = "wasm_set_volumes" });
    @export(&Exports.wasm_music_volume, .{ .name = "wasm_music_volume" });
    @export(&Exports.wasm_effects_volume, .{ .name = "wasm_effects_volume" });
    @export(&Exports.wasm_sound_asked, .{ .name = "wasm_sound_asked" });
    @export(&Exports.wasm_save_ptr, .{ .name = "wasm_save_ptr" });
    @export(&Exports.wasm_save_len, .{ .name = "wasm_save_len" });
    @export(&Exports.wasm_save_reserve, .{ .name = "wasm_save_reserve" });
    @export(&Exports.wasm_profile_key_ptr, .{ .name = "wasm_profile_key_ptr" });
    @export(&Exports.wasm_profile_key_len, .{ .name = "wasm_profile_key_len" });
    @export(&Exports.wasm_profile_reserve, .{ .name = "wasm_profile_reserve" });
    @export(&Exports.wasm_profile_load, .{ .name = "wasm_profile_load" });
    @export(&Exports.wasm_profile_changed, .{ .name = "wasm_profile_changed" });
    @export(&Exports.wasm_profile_ptr, .{ .name = "wasm_profile_ptr" });
    @export(&Exports.wasm_profile_len, .{ .name = "wasm_profile_len" });
    @export(&Exports.wasm_inspector_open, .{ .name = "wasm_inspector_open" });
    @export(&Exports.wasm_active_verb, .{ .name = "wasm_active_verb" });
    @export(&Exports.wasm_set_verb, .{ .name = "wasm_set_verb" });
    @export(&Exports.wasm_deck_action, .{ .name = "wasm_deck_action" });
    @export(&Exports.wasm_party_count, .{ .name = "wasm_party_count" });
    @export(&Exports.wasm_button_count, .{ .name = "wasm_button_count" });
    @export(&Exports.wasm_button_label, .{ .name = "wasm_button_label" });
    @export(&Exports.wasm_button_key, .{ .name = "wasm_button_key" });
    @export(&Exports.wasm_button_waiting, .{ .name = "wasm_button_waiting" });
    @export(&Exports.wasm_log_state, .{ .name = "wasm_log_state" });
    @export(&Exports.wasm_toggle_log, .{ .name = "wasm_toggle_log" });
    @export(&Exports.wasm_pause_state, .{ .name = "wasm_pause_state" });
    @export(&Exports.wasm_toggle_pause, .{ .name = "wasm_toggle_pause" });
    @export(&Exports.wasm_player_unseen, .{ .name = "wasm_player_unseen" });
    @export(&Exports.wasm_press_button, .{ .name = "wasm_press_button" });
    @export(&Exports.wasm_audio_render, .{ .name = "wasm_audio_render" });
    @export(&Exports.wasm_audio_sample_rate, .{ .name = "wasm_audio_sample_rate" });
    @export(&Exports.wasm_load_scenario, .{ .name = "wasm_load_scenario" });
    @export(&Exports.wasm_step_tick, .{ .name = "wasm_step_tick" });
    @export(&Exports.wasm_set_tick_progress, .{ .name = "wasm_set_tick_progress" });
    @export(&Exports.wasm_render_frame, .{ .name = "wasm_render_frame" });
    @export(&Exports.wasm_set_animation_clock, .{ .name = "wasm_set_animation_clock" });
    @export(&Exports.wasm_toggle_dev_hud, .{ .name = "wasm_toggle_dev_hud" });
    @export(&Exports.wasm_framebuffer_ptr, .{ .name = "wasm_framebuffer_ptr" });
    @export(&Exports.wasm_framebuffer_len, .{ .name = "wasm_framebuffer_len" });
    @export(&Exports.wasm_on_pointer_down, .{ .name = "wasm_on_pointer_down" });
    @export(&Exports.wasm_on_pointer_move, .{ .name = "wasm_on_pointer_move" });
    @export(&Exports.wasm_on_tap, .{ .name = "wasm_on_tap" });
    @export(&Exports.wasm_panel_rows, .{ .name = "wasm_panel_rows" });
    @export(&Exports.wasm_panel_ptr, .{ .name = "wasm_panel_ptr" });
    @export(&Exports.wasm_panel_press, .{ .name = "wasm_panel_press" });
    @export(&Exports.wasm_on_right_click, .{ .name = "wasm_on_right_click" });
    @export(&Exports.wasm_on_key_down, .{ .name = "wasm_on_key_down" });
    @export(&Exports.wasm_on_char, .{ .name = "wasm_on_char" });
    @export(&Exports.wasm_command_bar_focused, .{ .name = "wasm_command_bar_focused" });
    @export(&Exports.wasm_on_touch, .{ .name = "wasm_on_touch" });
    @export(&Exports.wasm_scrub_to_tick, .{ .name = "wasm_scrub_to_tick" });
    @export(&Exports.wasm_get_tick, .{ .name = "wasm_get_tick" });
    @export(&Exports.wasm_get_fact_count, .{ .name = "wasm_get_fact_count" });
    @export(&Exports.wasm_query_ptr, .{ .name = "wasm_query_ptr" });
    @export(&Exports.wasm_query_len, .{ .name = "wasm_query_len" });
    @export(&Exports.wasm_hint, .{ .name = "wasm_hint" });
    @export(&Exports.wasm_decision, .{ .name = "wasm_decision" });
    @export(&Exports.wasm_dilemma, .{ .name = "wasm_dilemma" });
    @export(&Exports.wasm_known_value, .{ .name = "wasm_known_value" });
}

// =============================================================================
// 4. Unit Tests (Phase 19: P19-01, P19-02, D-022)
// =============================================================================

/// Two decks for these tests, unrelated to any proof.
const TestDecks = struct {
    fn load_yard(rt: *WasmRuntime) anyerror!void {
        const yard = try rt.world.intern_entity("Yard");
        const walker = try rt.world.intern_entity("Walker");
        const gate = try rt.spatial.graph.add_waypoint(yard, 0, 0, "Gate");
        const well = try rt.spatial.graph.add_waypoint(yard, 40, 0, "Well");
        try rt.spatial.graph.connect(gate, well, null);
        try rt.spatial.add_hotspot(try rt.world.intern_entity("Signpost"), yard, .{ .x = 20, .y = -8 }, 6, "Signpost", "Points both ways.");
        try rt.spatial.register_entity(walker, gate, 10);
        try rt.world.remember(walker, try rt.world.intern_relation("Rested", .set), 1, 0);
        rt.player_entity = walker;
        rt.set_banner("Yard deck");
    }
    fn ring_bell(rt: *WasmRuntime) anyerror!void {
        try rt.world.remember(rt.player_entity, try rt.world.intern_relation("RangBell", .set), 1, 0);
        rt.set_banner("Bell rung");
    }
    fn count_ticks(rt: *WasmRuntime) anyerror!void {
        const rel = try rt.world.intern_relation("TicksSeen", .property);
        const n = rt.world.get_property(rt.player_entity, rel) orelse 0;
        try rt.world.remember(rt.player_entity, rel, n + 1, 0);
    }
    fn load_empty(rt: *WasmRuntime) anyerror!void {
        rt.set_banner("Empty deck");
    }
    const decks = [_]Deck{
        .{ .title = "YARD", .background = .{ .r = 10, .g = 60, .b = 30 }, .load = load_yard, .catalyst = ring_bell, .after_tick = count_ticks },
        .{ .title = "EMPTY", .load = load_empty },
    };
};

test "P32-04: the runtime loads, ticks, and switches host decks and runs their rules" {
    const testing = std.testing;
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &TestDecks.decks, 0);
    defer rt.deinit();

    try testing.expectEqual(@as(u8, 0), rt.deck_index);
    try testing.expectEqualStrings("Yard deck", rt.get_banner());
    try testing.expectEqual(@as(u64, 0), rt.world.current_tick);
    try testing.expect(rt.world.fact_count() > 0);

    try rt.step_tick();
    try rt.step_tick();
    try testing.expectEqual(@as(u64, 2), rt.world.current_tick);
    try testing.expectEqual(@as(?u32, 2), rt.world.get_property(rt.player_entity, rt.world.lookup_relation("TicksSeen").?));

    try rt.trigger_catalyst();
    try testing.expect(rt.world.has_fact(rt.player_entity, rt.world.lookup_relation("RangBell").?, null));

    // The deck's background and title reach the canvas.
    rt.render_frame();
    const bg = rt.pixel(4, 300);
    try testing.expectEqual(@as(u8, 60), bg.g);

    // Key [2] switches deck; a deck without a catalyst hides [S]: Solve and ignores S keys.
    try testing.expectEqualStrings(BROWSER_FOOTER, rt.screen(rt.capture()).footer_text.?);
    try testing.expectEqual(BrowserActionTag.scenario_switched, try rt.dispatch_event(.{ .kind = .key_down, .key_code = '2' }));
    try testing.expectEqual(@as(u8, 1), rt.deck_index);
    try testing.expectEqual(@as(usize, 0), rt.world.fact_count());
    try testing.expectEqualStrings(BROWSER_FOOTER_NO_CATALYST, rt.screen(rt.capture()).footer_text.?);
    try testing.expectEqual(BrowserActionTag.none, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 's' }));
    try testing.expectEqualStrings("Empty deck", rt.get_banner());
    try rt.trigger_catalyst();
    try testing.expectEqualStrings("This deck has no catalyst.", rt.get_banner());
    try testing.expectEqual(BrowserActionTag.none, try rt.dispatch_event(.{ .kind = .key_down, .key_code = '9' }));
    try rt.step_tick();

    // An index past the table starts on the first deck.
    try rt.load_deck(7);
    try testing.expectEqual(@as(u8, 0), rt.deck_index);
}

test "D-207: a deck that is not keyed loads only by index, never from a number key" {
    const testing = std.testing;
    const decks = [_]Deck{
        .{ .title = "YARD", .load = TestDecks.load_yard },
        .{ .title = "HIDDEN", .load = TestDecks.load_empty, .keyed = false },
    };
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    try testing.expectEqual(BrowserActionTag.none, try rt.dispatch_event(.{ .kind = .key_down, .key_code = '2' }));
    try testing.expectEqual(@as(u8, 0), rt.deck_index);
    try testing.expectEqualStrings("Yard deck", rt.get_banner());
    // The host still names it at start, as a page's `wasm_init` does.
    try rt.load_deck(1);
    try testing.expectEqualStrings("Empty deck", rt.get_banner());
}

test "P19-02: Browser event bridge maps mouse, keyboard, and touch events to BeSpoke intents" {
    const testing = std.testing;
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &TestDecks.decks, 0);
    defer rt.deinit();

    // 1. Click verb button 1 (LOOK) on the desktop verb bar (D-097)
    const verb_res = try rt.dispatch_event(.{ .kind = .pointer_down, .x = 104, .y = CANVAS_HEIGHT - 68 });
    try testing.expectEqual(BrowserActionTag.verb_changed, verb_res);
    try testing.expectEqual(WasmVerb.look_at, rt.active_verb);

    // 2. Right-click cycles verb to TALK
    const rc_res = try rt.dispatch_event(.{ .kind = .right_click, .x = 100, .y = 100 });
    try testing.expectEqual(BrowserActionTag.verb_changed, rc_res);
    try testing.expectEqual(WasmVerb.talk_to, rt.active_verb);

    // 3. Two-finger touch tap cycles verb to TAKE
    const touch_res = try rt.dispatch_event(.{ .kind = .touch_start, .x = 100, .y = 100, .touch_points = 2 });
    try testing.expectEqual(BrowserActionTag.verb_changed, touch_res);
    try testing.expectEqual(WasmVerb.pick_up, rt.active_verb);

    // 4. Click the Well waypoint at world (40, 0), where the desktop draws it: a walk
    const well = rt.projection().point(40, 0);
    const walk_res = try rt.dispatch_event(.{ .kind = .pointer_down, .x = well.x, .y = well.y });
    try testing.expectEqual(BrowserActionTag.walk_issued, walk_res);

    // 5. Keyboard 'n' steps tick, 's' triggers catalyst, and timeline click scrubs back to Tick 0
    // (`n` is a clock key, so the developer HUD shows for it, D-380).
    rt.window.toggle_dev_hud();
    _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'n' });
    try testing.expectEqual(@as(u64, 1), rt.world.current_tick);
    rt.window.toggle_dev_hud();

    const cat_res = try rt.dispatch_event(.{ .kind = .key_down, .key_code = 's' });
    try testing.expectEqual(BrowserActionTag.catalyst_triggered, cat_res);

    // A game shows no timeline, so its place takes no scrub (D-333); with the developer HUD
    // the bar scrubs.
    try testing.expect(!rt.window.dev_hud);
    try testing.expect(try rt.dispatch_event(.{ .kind = .pointer_down, .x = 22, .y = 60 }) != BrowserActionTag.timeline_scrubbed);
    try testing.expectEqual(@as(u64, 1), rt.world.current_tick);
    rt.window.toggle_dev_hud();
    const scrub_res = try rt.dispatch_event(.{ .kind = .pointer_down, .x = 22, .y = 60 });
    try testing.expectEqual(BrowserActionTag.timeline_scrubbed, scrub_res);
    try testing.expectEqual(@as(u64, 0), rt.world.current_tick);
}

test "D-088: people sharing a mark fan out, and a click lands on the one drawn there" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero, Pilot, Bosun
        \\  marks: Steps, Pier
        \\
        \\routine Idle(Hero):
        \\  wait 1 ticks
        \\
        \\on cue TalksTo(Hero, Pilot):
        \\  say Pilot: "Ahoy."
        \\
        \\on cue TalksTo(Hero, Bosun):
        \\  say Bosun: "Aye."
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();

    const proj = rt.projection();
    var slots: [WasmRuntime.MAX_ACTOR_SLOTS]WasmRuntime.ActorSlot = undefined;
    const n = rt.actor_slots(proj, &slots);
    try testing.expectEqual(@as(usize, 3), n);
    // All three stand on Steps: each is drawn apart from the others.
    for (slots[0..n], 0..) |a, i| for (slots[0..n], 0..) |b, j| {
        if (i == j) continue;
        try testing.expect(a.x != b.x);
    };
    // A click on each drawn circle finds that person, and TALK on the Bosun runs his line.
    for (slots[0..n]) |slot| try testing.expectEqual(slot.entity, rt.actor_at(proj, slot.x + 3, slot.y - 2).?.entity);
    const bosun = rt.world.lookup_entity("Bosun").?;
    var bosun_slot: WasmRuntime.ActorSlot = undefined;
    for (slots[0..n]) |slot| {
        if (slot.entity == bosun) bosun_slot = slot;
    }
    rt.active_verb = .talk_to;
    try testing.expectEqual(BrowserActionTag.cue_fired, try rt.dispatch_event(.{ .kind = .pointer_down, .x = bosun_slot.x, .y = bosun_slot.y }));
    try testing.expect(std.mem.indexOf(u8, rt.get_banner(), "Aye.") != null);
}

test "D-086: a deck's on_act hook runs before the verb's cue and can take it over" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero, Pilot
        \\  marks: Steps, Pier
        \\
        \\routine Idle(Hero):
        \\  wait 1 ticks
        \\
        \\on cue TalksTo(Hero, Pilot):
        \\  say Pilot: "Ahoy."
    ;
    const Hook = struct {
        var calls: usize = 0;
        fn act(rt: *WasmRuntime, verb: WasmVerb, target: EntityId) anyerror!bool {
            _ = rt;
            _ = target;
            calls += 1;
            return verb == .talk_to;
        }
    };
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero", .on_act = Hook.act })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    const pilot = rt.world.lookup_entity("Pilot").?;

    // TALK: the hook takes it, so the script's cue never fires.
    rt.active_verb = .talk_to;
    try testing.expectEqual(BrowserActionTag.actor_interacted, (try rt.act_on(pilot, null)).?);
    try testing.expectEqual(@as(usize, 1), Hook.calls);
    try testing.expect(std.mem.indexOf(u8, rt.get_banner(), "Ahoy.") == null);
    // LOOK: the hook declines, and the verb's cue runs as before (no handler, so nothing happens).
    rt.active_verb = .look_at;
    try testing.expectEqual(BrowserActionTag.cue_fired, (try rt.act_on(pilot, null)).?);
    try testing.expectEqual(@as(usize, 2), Hook.calls);
}

test "P34-04: a deck's command bar takes typed characters, keeps shortcuts quiet, and runs the line" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero
        \\  props: Rope
        \\  marks: Steps, Pier
        \\
        \\command Takes: "take <thing>"
        \\
        \\routine Idle(Hero):
        \\  wait 1 ticks
        \\
        \\on cue Takes(Hero, Rope):
        \\  remember Carries(Hero, Rope)
        \\  say Hero: "Got the rope."
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero", .command_bar = true })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();

    // Characters do nothing until Enter focuses the bar.
    try testing.expectEqual(BrowserActionTag.none, try rt.dispatch_event(.{ .kind = .char, .key_code = 'x' }));
    try testing.expectEqual(BrowserActionTag.command_edited, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 13 }));
    for ("take the rope") |ch| {
        // The key itself is swallowed: space would pause and N would step if it reached them.
        try testing.expectEqual(BrowserActionTag.command_edited, try rt.dispatch_event(.{ .kind = .key_down, .key_code = std.ascii.toUpper(ch) }));
        try testing.expectEqual(BrowserActionTag.command_edited, try rt.dispatch_event(.{ .kind = .char, .key_code = ch }));
    }
    try testing.expect(!rt.is_paused);
    try testing.expectEqualStrings("take the rope", rt.window.command_input[0..rt.window.command_len]);
    // Backspace edits; Enter submits to the script's commands for the player.
    _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = 8 });
    _ = try rt.dispatch_event(.{ .kind = .char, .key_code = 'e' });
    try testing.expectEqual(BrowserActionTag.command_typed, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 13 }));
    const hero = rt.world.lookup_entity("Hero").?;
    const rope = rt.world.lookup_entity("Rope").?;
    try testing.expect(rt.world.has_fact(hero, rt.world.lookup_relation("Carries").?, rope.to_int()));
    // Escape leaves the bar; a deck without one never focuses it.
    _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = 27 });
    try testing.expect(!rt.window.command_bar_focused);
}

test "D-296: a click on the command bar focuses it and walks nowhere" {
    const testing = std.testing;
    // A floor under the whole stage: a WALK click anywhere on it, the bar's rows included,
    // reads as ground (D-282).
    const script =
        \\scene Quay:
        \\  cast: Hero
        \\  marks: Steps, Pier
        \\
        \\room Quay:
        \\  mark Steps at 40 100
        \\  mark Pier at 280 100
        \\  walk area 0 0, 319 0, 319 179, 0 179
        \\
        \\routine Idle(Hero):
        \\  wait 1 ticks
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero", .command_bar = true })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    const hero = rt.world.lookup_entity("Hero").?;
    try testing.expect(!rt.window.command_bar_focused);

    const bar = renderer.get_command_bar_rect(CANVAS_WIDTH, CANVAS_HEIGHT);
    const x = bar.x + @divTrunc(bar.w, 2);
    const y = bar.y + @divTrunc(bar.h, 2);
    try testing.expectEqual(BrowserActionTag.command_edited, try rt.dispatch_event(.{ .kind = .pointer_down, .x = x, .y = y }));
    try testing.expect(rt.window.command_bar_focused);
    try testing.expect(!rt.spatial.is_moving(hero));

    // The keys that follow are the line, and the line walks the hero.
    for ("go to pier") |ch| _ = try rt.dispatch_event(.{ .kind = .char, .key_code = ch });
    try testing.expectEqual(BrowserActionTag.command_typed, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 13 }));
    try testing.expect(rt.spatial.is_moving(hero));
    try testing.expectEqual(rt.spatial.graph.find_waypoint("Pier").?, rt.spatial.agents.get(hero).?.target_wp.?);
}

test "D-142: an empty focused command bar lets a number answer the open choices" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero, Pilot
        \\  marks: Steps, Pier
        \\
        \\relation Said(who, what)
        \\entity Yes
        \\entity No
        \\
        \\routine Idle(Hero):
        \\  wait 1 ticks
        \\
        \\on cue TalksTo(Hero, Pilot):
        \\  say Pilot: "Crossing tonight?"
        \\  choice "Yes.":
        \\    remember Said(Hero, Yes)
        \\  choice "No.":
        \\    remember Said(Hero, No)
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero", .command_bar = true })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();

    _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = 13 });
    for ("talk to pilot") |ch| _ = try rt.dispatch_event(.{ .kind = .char, .key_code = ch });
    try testing.expectEqual(BrowserActionTag.command_typed, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 13 }));
    var ticks: usize = 0;
    while (rt.choice_count() == 0 and ticks < 5) : (ticks += 1) try rt.step_tick();
    try testing.expectEqual(@as(usize, 2), rt.choice_count());
    try testing.expect(rt.window.command_bar_focused);

    // A digit past the last option is text; with text in the bar, a valid digit is text too.
    try testing.expectEqual(BrowserActionTag.command_edited, try rt.dispatch_event(.{ .kind = .char, .key_code = '7' }));
    try testing.expectEqual(BrowserActionTag.command_edited, try rt.dispatch_event(.{ .kind = .char, .key_code = '2' }));
    try testing.expectEqualStrings("72", rt.window.command_input[0..rt.window.command_len]);
    try testing.expectEqual(@as(usize, 2), rt.choice_count());

    // Emptied, the bar lets the digit answer, and the chosen body runs.
    rt.window.command_len = 0;
    try testing.expectEqual(BrowserActionTag.dialogue_answered, try rt.dispatch_event(.{ .kind = .char, .key_code = '2' }));
    const hero = rt.world.lookup_entity("Hero").?;
    const no = rt.world.lookup_entity("No").?;
    try testing.expect(rt.world.has_fact(hero, rt.world.lookup_relation("Said").?, no.to_int()));
    try testing.expectEqual(@as(usize, 0), rt.window.command_len);
    try testing.expect(rt.window.command_bar_focused);
}

test "D-066: a script deck compiles its script, speaks in the banner, and answers with number keys" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero, Pilot
        \\  marks: Steps, Pier
        \\
        \\relation Arrived(who)
        \\
        \\routine Walk(Hero):
        \\  walk Hero to Pier
        \\  remember Arrived(Hero)
        \\
        \\when Arrived(Hero):
        \\  say Pilot: "Mind the gap."
        \\
        \\on cue TalksTo(Hero, Pilot):
        \\  choice "Ask the way.":
        \\    say Pilot: "Over the water."
        \\  choice "Leave.":
        \\    say Pilot: "Goodbye."
    ;
    const decks = [_]Deck{script_deck("QUAY", script)};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();

    // The first routine's actor is the player, and the Pilot stands in the scene with no routine.
    try testing.expectEqualStrings("Hero", rt.world.get_entity_name(rt.player_entity).?);
    try testing.expect(rt.spatial.agents.contains(rt.world.lookup_entity("Pilot").?));

    var heard = false;
    for (0..12) |_| {
        try rt.step_tick();
        if (std.mem.indexOf(u8, rt.get_banner(), "Mind the gap.") != null) heard = true;
    }
    try testing.expect(heard);

    const program = &rt.program.?;
    _ = (try rt.vm.fire_cue(program, "TalksTo", rt.player_entity, rt.world.lookup_entity("Pilot").?, null)).?;
    try rt.step_tick();
    // The choices are in the dialogue panel, with the speaker's name; the banner keeps the
    // last line said (D-077).
    const panel = rt.dialogue_panel_now().?;
    try testing.expectEqual(@as(usize, 2), panel.layout.choice_count);
    // The panel names the dialogue's display speaker, as the desktop does; for a choice in the
    // player's own cue handler that is the player.
    try testing.expectEqualStrings("Hero", panel.layout.slice()[0].text);
    try testing.expect(panel.rect.y + panel.rect.h <= CANVAS_HEIGHT - 80);
    try testing.expect(std.mem.indexOf(u8, rt.get_banner(), "[1]") == null);

    // A waiting message (D-080) covers the panel: number keys wait, a click on a choice's place
    // dismisses the message instead of answering, and Enter dismisses the next.
    rt.queue_message("Pilot", "Choose carefully.");
    rt.queue_message("", "The tide is turning.");
    try testing.expectEqual(BrowserActionTag.none, try rt.dispatch_event(.{ .kind = .key_down, .key_code = '1' }));
    const choice_y = panel.rect.y + panel.layout.choice_top[0] + 2;
    try testing.expectEqual(BrowserActionTag.message_dismissed, try rt.dispatch_event(.{ .kind = .pointer_down, .x = panel.rect.x + 40, .y = choice_y }));
    try testing.expectEqual(BrowserActionTag.message_dismissed, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 13 }));
    try testing.expect(!rt.messages.pending());
    try testing.expect(rt.dialogue_panel_now() != null);
    // An open dialogue takes the number keys from deck switching.
    try testing.expectEqual(BrowserActionTag.dialogue_answered, try rt.dispatch_event(.{ .kind = .key_down, .key_code = '1' }));
    try testing.expectEqualStrings("Pilot: \"Over the water.\"", rt.get_banner());
    try testing.expect(dialogue_mod.view(&rt.world) == null);

    // A click on a choice's row answers it too.
    _ = (try rt.vm.fire_cue(program, "TalksTo", rt.player_entity, rt.world.lookup_entity("Pilot").?, null)).?;
    try rt.step_tick();
    const again = rt.dialogue_panel_now().?;
    const leave_y = again.rect.y + again.layout.choice_top[1] + 3;
    try testing.expectEqual(BrowserActionTag.dialogue_answered, try rt.dispatch_event(.{ .kind = .pointer_down, .x = again.rect.x + 40, .y = leave_y }));
    try testing.expectEqualStrings("Pilot: \"Goodbye.\"", rt.get_banner());
    try testing.expect(dialogue_mod.view(&rt.world) == null);

    // Reloading the deck releases the program and starts again.
    try rt.load_deck(0);
    try testing.expectEqual(@as(u64, 0), rt.world.current_tick);
}

test "D-195: a deck loads a package handed over at run time and keeps no hold on its bytes" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero, Pilot
        \\  marks: Steps, Pier
        \\
        \\relation Arrived(who)
        \\
        \\routine Walk(Hero):
        \\  walk Hero to Pier
        \\  remember Arrived(Hero)
        \\
        \\when Arrived(Hero):
        \\  say Pilot: "Mind the gap."
    ;
    // The package, built as `bespoke compile` builds it.
    var built: std.Io.Writer.Allocating = .init(testing.allocator);
    defer built.deinit();
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var compiled = try compiler_mod.compile_source(testing.allocator, &world, &spatial, script);
        defer compiled.deinit();
        try package_mod.save_package(testing.allocator, &built.writer, &compiled, &world, &spatial);
    }
    const Handed = struct {
        var bytes: []u8 = &.{};
        fn load(rt: *WasmRuntime) anyerror!void {
            try rt.load_package_bytes(bytes);
        }
    };
    Handed.bytes = try testing.allocator.dupe(u8, built.written());
    defer testing.allocator.free(Handed.bytes);

    const decks = [_]Deck{.{ .title = "HANDED", .load = Handed.load }};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();

    // The page may reuse its buffer once the load returns.
    @memset(Handed.bytes, 0xAA);
    try testing.expectEqualStrings("Hero", rt.world.get_entity_name(rt.player_entity).?);
    var heard = false;
    for (0..12) |_| {
        try rt.step_tick();
        if (std.mem.indexOf(u8, rt.get_banner(), "Mind the gap.") != null) heard = true;
    }
    try testing.expect(heard);

    // The clobbered buffer is no package now: loading it fails the deck, and the runtime
    // frees what it had built (the testing allocator reports any leak).
    if (WasmRuntime.init(testing.allocator, &decks, 0)) |ok| {
        var left = ok;
        left.deinit();
        return error.TestUnexpectedResult;
    } else |_| {}
}

test "D-199: a script deck takes a room-block exit when the player's walk ends on its mark" {
    const testing = std.testing;
    const script =
        \\scene Yard:
        \\  cast: Hero
        \\  marks: Gate, Well
        \\
        \\scene Hall:
        \\  marks: Door, Hearth
        \\
        \\room Yard:
        \\  mark Gate at 40 120
        \\  mark Well at 200 132
        \\  walkway Gate to Well
        \\  exit Well to Hall at Door
        \\
        \\room Hall:
        \\  mark Door at 30 140
        \\  mark Hearth at 250 140
        \\
        \\routine Stroll(Hero):
        \\  wait 1 ticks
    ;
    const decks = [_]Deck{script_deck("ROOMS", script)};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    const hall = rt.world.lookup_entity("Hall").?;
    const well = rt.spatial.graph.find_waypoint_in_room(rt.world.lookup_entity("Yard").?, "Well").?;
    // The player walks to the exit mark, as a WALK click asks; the deck itself lists no exits.
    try testing.expect(try rt.spatial.walk_to(rt.player_entity, well));
    for (0..12) |_| try rt.step_tick();
    try testing.expectEqual(hall, rt.vm.current_scene.?);
    const here = rt.spatial.graph.get_waypoint(rt.spatial.agents.get(rt.player_entity).?.current_wp).?;
    try testing.expectEqualStrings("Door", here.name);
}

test "D-337: a WALK on a door's picture goes through, and a WALK on a prop beside it stays" {
    const testing = std.testing;
    const script =
        \\scene Yard:
        \\  cast: Hero
        \\  props: HallDoor, Bucket
        \\  marks: Gate, Well
        \\
        \\scene Hall:
        \\  marks: Door, Hearth
        \\
        \\room Yard:
        \\  mark Gate at 40 140
        \\  mark Well at 200 140
        \\  prop HallDoor at 200 90
        \\  prop Bucket at 150 100
        \\  walk area 10 120, 300 120, 300 170, 10 170
        \\  walk to HallDoor at 200 140
        \\  walk to Bucket at 150 140
        \\  exit Well to Hall at Door
        \\
        \\room Hall:
        \\  mark Door at 30 140
        \\  mark Hearth at 250 140
        \\
        \\routine Stroll(Hero):
        \\  wait 1 ticks
    ;
    const decks = [_]Deck{script_deck("ROOMS", script)};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    const yard = rt.world.lookup_entity("Yard").?;
    const hall = rt.world.lookup_entity("Hall").?;
    try rt.step_tick();
    try testing.expectEqual(WasmVerb.walk, rt.active_verb);
    const Click = struct {
        fn prop(r: *WasmRuntime, name: []const u8) !void {
            const id = r.world.lookup_entity(name).?;
            for (r.spatial.hotspots.items) |hs| {
                if (hs.entity != id) continue;
                const pt = r.projection().point(hs.pos.x, hs.pos.y);
                _ = try r.dispatch_event(.{ .kind = .pointer_down, .x = pt.x, .y = pt.y });
                for (0..20) |_| try r.step_tick();
                return;
            }
            return error.NoSuchProp;
        }
    };
    // The bucket's point is off the doorway's mark: the player walks over and stays.
    try Click.prop(rt, "Bucket");
    try testing.expectEqual(yard, rt.vm.current_scene.?);
    try testing.expect(!rt.spatial.is_moving(rt.player_entity));
    // The door's point is the exit's own mark: the walk there goes through.
    try Click.prop(rt, "HallDoor");
    try testing.expectEqual(hall, rt.vm.current_scene.?);
    const here = rt.spatial.graph.get_waypoint(rt.spatial.agents.get(rt.player_entity).?.current_wp).?;
    try testing.expectEqualStrings("Door", here.name);
}

test "P48-09: the browser shows a script's display names and phrases" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero, Pilot
        \\  marks: Steps, Pier
        \\name Pilot: "Old Mara"
        \\phrase NothingHappens: "Rien ne se passe."
        \\
        \\routine Walk(Hero):
        \\  walk Hero to Pier
        \\  remember Arrived(Hero)
        \\
        \\when Arrived(Hero):
        \\  say Pilot: "Mind the gap."
    ;
    const decks = [_]Deck{script_deck("QUAY", script)};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    var heard = false;
    for (0..12) |_| {
        try rt.step_tick();
        if (std.mem.indexOf(u8, rt.get_banner(), "Old Mara") != null) heard = true;
    }
    try testing.expect(heard);
    try testing.expectEqualStrings("Rien ne se passe.", phrase_mod.text(&rt.world, .nothing_happens));
    var buf: [48]u8 = undefined;
    try testing.expectEqualStrings("Old Mara", dialogue_panel.display_name("Pilot", &buf));
}

test "D-070: the inspector pauses, takes the desktop State page's keys and clicks, and draws over the stage" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero, Pilot, Keeper
        \\  props: Lamp
        \\  marks: Steps, Pier
        \\
        \\relation Knows(who, whom)
        \\relation Owes(who, whom)
        \\relation Lit(lamp)
        \\
        \\remember Knows(Hero, Pilot)
        \\remember Owes(Hero, Keeper)
        \\remember Knows(Pilot, Keeper)
        \\remember Lit(Lamp) for 40 ticks
        \\
        \\routine Wait(Hero):
        \\  wait 1 ticks
    ;
    const decks = [_]Deck{script_deck("QUAY", script)};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();

    // Opening pauses the clock, and closing restores the run state it found.
    try testing.expectEqual(BrowserActionTag.inspector_toggled, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'I' }));
    try testing.expect(rt.inspector_open and rt.is_paused);
    const tick = rt.world.current_tick;
    // Clock and deck keys wait while it is open.
    try testing.expectEqual(BrowserActionTag.none, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'N' }));
    try testing.expectEqual(tick, rt.world.current_tick);

    // The capture is the desktop's: the same function, the same facts.
    const display = @import("display.zig");
    var desktop: [display.MAX_DEBUG_FACTS]display.RenderDebugFact = undefined;
    try testing.expectEqual(display.capture_debug_facts(&rt.world, &desktop), rt.capture().debug_fact_count);

    // The page's keys reach the desktop State page's navigation (D-059, D-097), which its own
    // tests cover in full: Hero has the most edges, so it is the default focus; Right selects,
    // Enter recentres, Backspace goes back.
    const w = rt.window;
    const hero = rt.world.lookup_entity("Hero").?;
    const first = w.inspector_layout(rt.capture()).?;
    try testing.expectEqual(hero, first.center.entity);
    try testing.expectEqual(BrowserActionTag.inspector_navigated, try rt.dispatch_event(.{ .kind = .key_down, .key_code = InspectorKey.right }));
    try testing.expectEqual(@as(usize, 1), w.inspector_selected);
    _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = InspectorKey.enter });
    try testing.expectEqual(first.ring[1].entity, w.inspector_focus.?);
    _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = InspectorKey.backspace });
    try testing.expectEqual(hero, w.inspector_focus.?);

    // A click on a ring node recentres on it, where the desktop draws it.
    const ring0 = w.inspector_layout(rt.capture()).?.ring[0];
    try testing.expectEqual(BrowserActionTag.inspector_navigated, try rt.dispatch_event(.{ .kind = .pointer_down, .x = ring0.x, .y = ring0.y }));
    try testing.expectEqual(ring0.entity, w.inspector_focus.?);
    _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = InspectorKey.home });
    try testing.expect(w.inspector_focus == null);
    _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'F' });
    try testing.expectEqualStrings("BELIEFS", w.inspector_filter.label());

    // The overlay is drawn in its own panel: its header bar fills the panel's top.
    rt.render_frame();
    const drect = renderer.inspector_rect(CANVAS_WIDTH, CANVAS_HEIGHT);
    try testing.expectEqual(RgbaColor{ .r = 22, .g = 32, .b = 54 }, rt.pixel(drect.x + 6, drect.y + 6));

    _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'i' });
    try testing.expect(!rt.inspector_open and !rt.is_paused);
    try rt.step_tick();
    try testing.expect(rt.world.current_tick > tick);
}

test "D-071: the capped allocator refuses past its limit and counts frees back" {
    const testing = std.testing;
    var capped = CappedAllocator{ .child = testing.allocator, .limit = 1000 };
    const a = capped.allocator();
    const first = try a.alloc(u8, 600);
    try testing.expectError(error.OutOfMemory, a.alloc(u8, 600));
    a.free(first);
    try testing.expectEqual(@as(usize, 0), capped.used);
    const second = try a.alloc(u8, 900);
    defer a.free(second);
    try testing.expectEqual(@as(usize, 900), capped.used);
}

test "P39-02: the browser heap cap admits its last byte and refuses the next" {
    const testing = std.testing;
    var capped = CappedAllocator{ .child = testing.allocator, .limit = WASM_HEAP_LIMIT };
    const allocator = capped.allocator();
    const full = try allocator.alloc(u8, WASM_HEAP_LIMIT);
    defer allocator.free(full);
    try testing.expectError(error.OutOfMemory, allocator.alloc(u8, 1));
    try testing.expectEqual(WASM_HEAP_LIMIT, capped.used);
}

test "D-092: a verb on someone across the room walks the player over first, then acts" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero, Pilot
        \\  marks: Steps, Pier
        \\
        \\on cue TalksTo(Hero, Pilot):
        \\  say Pilot: "Ahoy."
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();
    const pilot = rt.world.lookup_entity("Pilot").?;
    const quay = rt.world.lookup_entity("Quay").?;
    const pier = rt.spatial.graph.find_waypoint_in_room(quay, "Pier").?;
    _ = try rt.spatial.transition_actor(pilot, quay, pier);

    // TALK from the steps: Hero sets off, and nothing is said yet.
    rt.active_verb = .talk_to;
    try testing.expectEqual(BrowserActionTag.walk_issued, (try rt.act_on(pilot, null)).?);
    try testing.expect(rt.approach != null);
    try testing.expect(std.mem.indexOf(u8, rt.get_banner(), "Ahoy.") == null);

    // Ticks walk him over; on arrival the held TALK fires and the Pilot answers.
    var guard: usize = 0;
    while (rt.approach != null and guard < 20) : (guard += 1) try rt.step_tick();
    try testing.expect(rt.approach == null);
    try testing.expectEqual(pier, rt.spatial.agents.get(rt.player_entity).?.current_wp);
    try testing.expect(std.mem.indexOf(u8, rt.get_banner(), "Ahoy.") != null);

    // LOOK acts from where the player stands, with no walk.
    _ = try rt.spatial.transition_actor(rt.player_entity, quay, rt.spatial.graph.find_waypoint_in_room(quay, "Steps").?);
    rt.active_verb = .look_at;
    try testing.expect((try rt.act_on(pilot, null)).? != .walk_issued);
    try testing.expect(rt.approach == null);
}

test "D-094: the item tray keeps its order, fits the canvas, and uses items alone, in hand, and in pairs" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero, Pilot
        \\  marks: Steps, Pier
        \\
        \\remember: Carries(Hero, Lantern)
        \\remember: Carries(Hero, Rope)
        \\remember: Carries(Hero, Hook)
        \\
        \\on cue Uses(Hero, Lantern):
        \\  say Hero: "Light."
        \\
        \\on cue Uses(Hero, Hook, Rope):
        \\  forget Carries(Hero, Hook)
        \\  forget Carries(Hero, Rope)
        \\  remember Carries(Hero, Grapnel)
        \\
        \\on cue Uses(Hero, Grapnel, Pilot):
        \\  say Pilot: "Mind my hat."
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();
    const name = struct {
        fn of(r: *WasmRuntime, slot: WasmRuntime.TraySlot) []const u8 {
            return r.world.get_entity_name(slot.item).?;
        }
    }.of;

    var slots: [WasmRuntime.MAX_TRAY]WasmRuntime.TraySlot = undefined;
    var laid = rt.tray_slots(&slots);
    try testing.expectEqual(@as(usize, 3), laid.len);
    try testing.expectEqualStrings("Lantern", name(rt, laid[0]));

    // An item the script answers on its own is used at once.
    try testing.expectEqual(BrowserActionTag.cue_fired, try rt.click_item(laid[0].item));
    try testing.expect(std.mem.indexOf(u8, rt.get_banner(), "Light.") != null);

    // An item with no use alone goes in hand; a second item combines with it in either order.
    const rope = laid[1].item;
    const hook = laid[2].item;
    try testing.expectEqual(BrowserActionTag.item_selected, try rt.click_item(rope));
    try testing.expectEqual(rope, rt.selected_item);
    try testing.expectEqual(WasmVerb.use_with, rt.active_verb);
    try testing.expectEqual(BrowserActionTag.cue_fired, try rt.click_item(hook));
    try testing.expectEqual(EntityId.none, rt.selected_item);
    laid = rt.tray_slots(&slots);
    try testing.expectEqual(@as(usize, 2), laid.len);
    // Lantern stays first: the order is the order items were named, not the fact arena's.
    try testing.expectEqualStrings("Lantern", name(rt, laid[0]));
    try testing.expectEqualStrings("Grapnel", name(rt, laid[1]));

    // An item in hand used on a person fires Uses(player, item, person).
    try testing.expectEqual(BrowserActionTag.item_selected, try rt.click_item(laid[1].item));
    rt.active_verb = .use_with;
    const pilot = rt.world.lookup_entity("Pilot").?;
    _ = try rt.act_now(pilot, null, rt.selected_item, true);
    try testing.expect(std.mem.indexOf(u8, rt.get_banner(), "Mind my hat.") != null);

    // A full tray of long names fits the desktop's tray (D-097), every box clickable.
    const carries = rt.world.lookup_relation("Carries").?;
    const hero = rt.world.lookup_entity("Hero").?;
    for ([_][]const u8{ "SignalLamp", "LedgerPages", "CopperWire", "BrassKeyRing", "TideChartRoll", "SpareLantern" }) |n| {
        try rt.world.remember(hero, carries, (try rt.world.intern_entity(n)).to_int(), 0);
    }
    laid = rt.tray_slots(&slots);
    try testing.expectEqual(@as(usize, 8), laid.len);
    for (laid) |slot| {
        try testing.expect(slot.x >= renderer.INVENTORY_X and slot.x + slot.w <= CANVAS_WIDTH);
        try testing.expectEqual(slot.item, rt.tray_hit(slot.x + 1, slot.y + 1).?);
    }
}

test "P74-09: the browser runtime takes a stored profile and flags a tick that changed it" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero
        \\  props: Key
        \\  marks: Gate
        \\  player Hero
        \\profile "quay"
        \\kept property Runs(who, n)
        \\on cue Count(Hero):
        \\  raise Runs(Hero) by 1
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();
    try testing.expectEqualStrings("quay", rt.profile.key());
    try testing.expect(rt.vm.profile == &rt.profile);
    const program = &rt.program.?;
    _ = try rt.vm.fire_cue(program, "Count", rt.world.lookup_entity("Hero").?, null, null);
    try rt.step_tick();
    try rt.step_tick();
    try testing.expect(rt.profile.changed);
    const stored = try testing.allocator.dupe(u8, rt.profile.bytes.items);
    defer testing.allocator.free(stored);

    // A new run of the same game: the page hands the stored profile over.
    const again = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(again);
    again.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer again.deinit();
    again.bind();
    const at = again.reserve_profile(stored.len).?;
    @memcpy(at[0..stored.len], stored);
    try testing.expect(again.load_profile(again.profile_in.items));
    try testing.expectEqual(@as(?u32, 1), again.world.get_property(again.world.lookup_entity("Hero").?, again.world.lookup_relation("Runs").?));
    // A damaged one is refused and leaves the profile read only.
    try testing.expect(!again.load_profile(stored[0 .. stored.len - 1]));
    try testing.expect(again.profile.read_only);
}

test "D-380: the clock keys answer only with the developer HUD, or in a game that opens with it" {
    const testing = std.testing;
    const script = "scene: Quay\ncast: Hero\nmarks: Pier\n";
    const decks = [_]Deck{
        script_deck_with("PLAYER", script, .{ .player = "Hero" }),
        script_deck_with("PROOF", script, .{ .player = "Hero", .dev_hud = true }),
    };
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();
    const Key = struct {
        fn press(r: *WasmRuntime, code: u32) !BrowserActionTag {
            return r.dispatch_event(.{ .kind = .key_down, .key_code = @intCast(code) });
        }
    };
    for (0..3) |_| try rt.step_tick();
    for ("rRnN ") |code| try testing.expectEqual(BrowserActionTag.none, try Key.press(rt, code));
    try testing.expectEqual(@as(u32, 3), rt.clock());
    try testing.expect(!rt.is_paused);
    // Space still reads a message.
    rt.queue_message("", "A gull lands.");
    try testing.expectEqual(BrowserActionTag.message_dismissed, try Key.press(rt, ' '));
    rt.window.toggle_dev_hud();
    try testing.expectEqual(BrowserActionTag.tick_stepped, try Key.press(rt, 'n'));
    try testing.expectEqual(BrowserActionTag.rewound, try Key.press(rt, 'r'));
    rt.window.toggle_dev_hud();
    try testing.expectEqual(BrowserActionTag.none, try Key.press(rt, 'n'));
    // A game that opens with the HUD keeps its keys when F8 hides it.
    try rt.load_deck(1);
    rt.window.toggle_dev_hud();
    try testing.expect(!rt.window.dev_hud);
    try testing.expectEqual(BrowserActionTag.tick_stepped, try Key.press(rt, 'n'));
}

test "P75-02: a player's pause holds the clock and every act until it is resumed" {
    const testing = std.testing;
    const body = "scene: Quay\ncast: Hero\nmarks: Pier\nbutton Wave: \"Wave\"\non cue Wave(Hero):\n  say Hero: \"Hello.\"\n";
    const decks = [_]Deck{
        script_deck_with("QUAY", body, .{ .player = "Hero", .command_bar = true }),
        script_deck_with("TURNS", "clock: turns\n" ++ body, .{ .player = "Hero" }),
        script_deck_with("OWN P", "scene: Quay\ncast: Hero\nmarks: Pier\nbutton Wave: \"Pray\" key P\non cue Wave(Hero):\n  say Hero: \"Hello.\"\n", .{ .player = "Hero" }),
        script_deck_with("PROOF", body, .{ .player = "Hero", .dev_hud = true }),
    };
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();
    const Do = struct {
        fn key(r: *WasmRuntime, code: u8) !BrowserActionTag {
            return r.dispatch_event(.{ .kind = .key_down, .key_code = code });
        }
    };
    rt.set_animation_clock(100);
    try testing.expect(rt.timer_ticks());
    try testing.expectEqual(BrowserActionTag.pause_toggled, try Do.key(rt, 'p'));
    try testing.expect(rt.window.menu.open and !rt.timer_ticks());
    // Nothing behind the sign answers, and nothing in the world has changed.
    const facts = rt.world.fact_count();
    for ("1hinr ") |code| try testing.expectEqual(BrowserActionTag.none, try Do.key(rt, code));
    try rt.press_button(0);
    const well = rt.projection().point(0, 0);
    try testing.expectEqual(BrowserActionTag.none, try rt.dispatch_event(.{ .kind = .pointer_down, .x = 40, .y = 600 }));
    try testing.expectEqual(BrowserActionTag.none, try rt.dispatch_event(.{ .kind = .right_click, .x = well.x, .y = well.y }));
    try testing.expectEqual(@as(u64, 0), rt.clock());
    try testing.expectEqual(facts, rt.world.fact_count());
    // The display clock waits, then goes on from where it stood.
    rt.set_animation_clock(400);
    try testing.expectEqual(@as(u64, 100), rt.window.animation_clock);
    // The menu draws, and its Resume row, the first, resumes.
    rt.render_frame();
    try testing.expect(rt.audio.music_held);
    const button = rt.window.menu.row_rect(0, CANVAS_WIDTH, CANVAS_HEIGHT);
    const green = rt.pixel(button.x + 4, button.y + 4);
    try testing.expectEqual(@as(u8, 101), green.g);
    try testing.expectEqual(BrowserActionTag.pause_toggled, try rt.dispatch_event(.{ .kind = .pointer_down, .x = button.x + 5, .y = button.y + 5 }));
    try testing.expect(rt.timer_ticks());
    rt.render_frame();
    try testing.expect(!rt.audio.music_held);
    rt.set_animation_clock(410);
    try testing.expectEqual(@as(u64, 110), rt.window.animation_clock);
    // P is a letter in the command bar; paused from the page's button, it resumes even there.
    rt.window.command_bar_focused = true;
    _ = try rt.dispatch_event(.{ .kind = .char, .key_code = 'p' });
    try testing.expect(!rt.window.menu.open);
    rt.toggle_menu();
    try testing.expectEqual(BrowserActionTag.pause_toggled, try Do.key(rt, 'p'));
    try testing.expect(!rt.window.menu.open);

    // Another game starts running, and a turn game has the menu too, though it has no clock to stop.
    rt.toggle_menu();
    try rt.load_deck(1);
    try testing.expect(!rt.window.menu.open);
    try testing.expectEqual(BrowserActionTag.pause_toggled, try Do.key(rt, 'p'));
    try testing.expect(rt.window.menu.open);
    // A button of the script's own keeps P; the page's button still pauses.
    try rt.load_deck(2);
    try testing.expectEqual(BrowserActionTag.none, try Do.key(rt, 'p'));
    rt.toggle_menu();
    try testing.expectEqual(BrowserActionTag.none, try Do.key(rt, 'p'));
    try testing.expect(rt.window.menu.open);
    // A host with the developer HUD resumes with Space, which its Pause button presses.
    try rt.load_deck(3);
    _ = try Do.key(rt, 'p');
    try testing.expectEqual(BrowserActionTag.pause_toggled, try Do.key(rt, ' '));
    try testing.expect(rt.timer_ticks());
}

test "P76-04: a text-first game has the menu, which starts and loads its transcript too" {
    const testing = std.testing;
    const script =
        \\clock: turns
        \\scene Quay:
        \\  cast: Hero
        \\  marks: Pier
        \\  player Hero
        \\
    ;
    const Text = struct {
        var opened: usize = 0;
        var reply_buf: [64]u8 = undefined;
        var reply: []const u8 = "";
        fn setup(_: *WasmRuntime) !void {
            opened += 1;
        }
        fn typed(rt: *WasmRuntime, _: []const u8) !void {
            try rt.step_tick();
        }
        fn loaded(_: *WasmRuntime, text: []const u8) !void {
            reply = try std.fmt.bufPrint(&reply_buf, "{s}", .{text});
        }
    };
    const decks = [_]Deck{script_deck_with("TEXT", script, .{
        .setup = Text.setup,
        .on_typed = Text.typed,
        .on_load = Text.loaded,
        .stage_chrome = false,
    })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();
    rt.slots_kept = menu_mod.SLOTS;
    try testing.expectEqual(@as(usize, 1), Text.opened);

    rt.toggle_menu();
    try testing.expect(rt.window.menu.open);
    _ = try rt.menu_choice(.{ .save_slot = 1 });
    rt.toggle_menu();
    try rt.submit_command("wave");
    try testing.expectEqual(@as(u32, 1), rt.clock());
    // Load tells the deck what the player reads, and the game is back where it was saved.
    rt.toggle_menu();
    _ = try rt.menu_choice(.{ .load_slot = 1 });
    try testing.expect(!rt.window.menu.open);
    try testing.expectEqual(@as(u32, 0), rt.clock());
    try testing.expectEqualStrings(phrase_mod.text(&rt.world, .game_restored), Text.reply);
    // Restart runs `setup` again, which prints the opening.
    try rt.submit_command("wave");
    _ = try rt.menu_choice(.restart);
    try testing.expectEqual(@as(usize, 2), Text.opened);
    try testing.expectEqual(@as(u32, 0), rt.clock());
}

test "P76-02: the browser's menu keeps four games, restarts, and asks the page for sound" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero
        \\  marks: Pier
        \\  player Hero
        \\property Coins(who, n)
        \\on cue Pay(Hero):
        \\  raise Coins(Hero) by 1
        \\on cue Restarted(Hero):
        \\  remember Again(Hero)
    ;
    const decks = [_]Deck{ script_deck_with("QUAY", script, .{ .player = "Hero" }), script_deck_with("NO SAVES", "phrase MenuSave: \"\"\nphrase MenuRestart: \"Begin again\"\n" ++ script, .{ .player = "Hero", .command_bar = true }) };
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    const Do = struct {
        fn keys(r: *WasmRuntime, codes: []const u8) !void {
            for (codes) |code| _ = try r.dispatch_event(.{ .kind = .key_down, .key_code = code });
        }
        fn coins(r: *WasmRuntime) i64 {
            const hero = r.world.lookup_entity("Hero").?;
            const v = r.world.get_property(hero, r.world.lookup_relation("Coins") orelse return 0) orelse return 0;
            return @intCast(v);
        }
        fn pay(r: *WasmRuntime) !void {
            _ = try r.vm.fire_cue(r.compiled_program().?, "Pay", r.player_entity, null, null);
            try r.step_tick();
        }
    };
    const down = 40;
    const enter = 13;
    // A page with no storage and no sound has neither row: Resume, Restart, Help.
    var buf: [menu_mod.MAX_ROWS]menu_mod.Row = undefined;
    try Do.keys(rt, "p");
    try testing.expectEqual(@as(usize, 3), rt.window.menu.rows(&buf).len);
    try Do.keys(rt, "p");
    rt.slots_kept = 4;
    rt.window.menu.offers.sound = true;

    // Save one coin to slot 2 from the menu, which stays open and says so.
    try Do.pay(rt);
    try testing.expectEqual(@as(i64, 1), Do.coins(rt));
    try Do.keys(rt, &.{ 'p', down, enter, '2' });
    try testing.expect(rt.window.menu.open);
    try testing.expectEqualStrings("[Game saved.]", rt.window.menu.status());
    try testing.expectEqual(@as(u8, 2), rt.slots_changed);
    try Do.keys(rt, "p");
    try Do.pay(rt);
    try testing.expectEqual(@as(i64, 2), Do.coins(rt));
    // Load it back: Resume, Save, Load is the third row. The game runs on.
    try Do.keys(rt, &.{ 'p', down, down, enter, '2' });
    try testing.expectEqual(@as(i64, 1), Do.coins(rt));
    try testing.expect(!rt.window.menu.open and rt.timer_ticks());

    // Bytes the page hands back show in the menu; damaged ones say so and load nothing.
    rt.slot_selected = 2;
    const good = rt.save_slots[1].items;
    @memcpy(rt.reserve_save(good.len).?[0..good.len], good);
    rt.slot_selected = 3;
    @memset(rt.reserve_save(40).?[0..40], 7);
    try Do.keys(rt, &.{ 'p', down, down, enter });
    try testing.expect(rt.saves.slots[2].occupied and !rt.saves.slots[2].corrupted);
    try testing.expect(rt.saves.slots[3].corrupted);
    try Do.keys(rt, "4");
    try testing.expect(rt.window.menu.open and rt.window.menu.status().len > 0);
    try testing.expectEqual(@as(i64, 1), Do.coins(rt));

    // Sound is the page's: the menu's switch only asks.
    rt.window.menu.close();
    try Do.keys(rt, &.{ 'p', down, down, down, down, enter, enter });
    try testing.expect(rt.sound_asked);
    // P76-03: the volumes are the engine's. Effects sit under the switch, as this game has no
    // music, and the page's kept ones hold until the player moves them.
    rt.set_volumes(4, 200);
    try testing.expectEqual(@as(u8, 4), rt.audio.player.music);
    try testing.expectEqual(@as(u8, 10), rt.audio.player.effects);
    rt.window.menu.sound.on = false;
    try Do.keys(rt, &.{ down, 37, 37, 39 });
    try testing.expectEqual(@as(u8, 9), rt.audio.player.effects);
    // The page stops its own sound, so the switch never mutes the synthesizer as well.
    try testing.expect(rt.audio.player.on);

    // Restart asks first, goes back to the start of play, fires `Restarted`, and keeps the saves.
    rt.window.menu.close();
    try Do.keys(rt, &.{ 'p', down, down, down, enter });
    try testing.expectEqual(menu_mod.Page.confirm_restart, rt.window.menu.page);
    try Do.keys(rt, &.{ down, enter });
    try testing.expect(!rt.window.menu.open);
    try testing.expectEqual(@as(usize, 0), rt.window.log_count);
    try testing.expectEqual(@as(i64, 0), Do.coins(rt));
    try rt.step_tick();
    const again = rt.world.lookup_relation("Again").?;
    try testing.expect(rt.world.has_fact(null, again, null));
    try testing.expect(rt.saves.slots[1].occupied);

    // A game that leaves Save out has no row for it, and SAVE is its script's word.
    try rt.load_deck(1);
    try Do.keys(rt, "p");
    try testing.expect(!rt.window.menu.shows(.save) and rt.window.menu.shows(.load));
    try testing.expectEqualStrings("Begin again", rt.window.menu.label(.restart));
    try testing.expect((try rt.typed_save("save")) == null);
}

test "P76-07: a page's game opens on its card and ends on one, and Undo takes back a click" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero
        \\  marks: Pier
        \\  player Hero
        \\property Coins(who, n)
        \\button Pays: "Pay" key y
        \\button Jumps: "Jump" key j
        \\on cue Pays(Hero):
        \\  raise Coins(Hero) by 1
        \\on cue Jumps(Hero):
        \\  raise Coins(Hero) by 50
        \\  game over "You fall."
    ;
    const decks = [_]Deck{ script_deck_with("QUAY", script, .{ .player = "Hero" }), script_deck_with("NAMED", "title \"The Quay\"\n" ++ script, .{ .player = "Hero" }), script_deck_with("NONE", "title: none\n" ++ script, .{ .player = "Hero" }) };
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    const Do = struct {
        fn key(r: *WasmRuntime, code: u8) !void {
            _ = try r.dispatch_event(.{ .kind = .key_down, .key_code = code });
        }
        fn coins(r: *WasmRuntime) i64 {
            const v = r.world.get_property(r.world.lookup_entity("Hero").?, r.world.lookup_relation("Coins") orelse return 0) orelse return 0;
            return @intCast(v);
        }
        fn end(r: *WasmRuntime) !void {
            try r.press_button(1);
            r.set_animation_clock(1000);
            r.render_frame();
            r.set_animation_clock(3000);
            r.render_frame();
        }
    };
    rt.slots_kept = 4;
    // The page's title names a game that gives none; the clock waits, and a key is the card's.
    try testing.expect(rt.use_cards("Page title", true));
    try testing.expectEqualStrings("Page title", rt.window.menu.title());
    try testing.expect(!rt.timer_ticks());
    try rt.press_button(0);
    try testing.expectEqual(@as(i64, 0), Do.coins(rt));
    try Do.key(rt, 13);
    try testing.expect(!rt.window.menu.open and rt.timer_ticks());

    // The end: no typed prompt, and the card says what the script said.
    try rt.press_button(0);
    try Do.end(rt);
    try testing.expectEqual(@as(?menu_mod.Card, .ending), rt.window.menu.card);
    try testing.expectEqualStrings("You fall.", rt.window.menu.ended());
    for (0..rt.window.log_count) |i| try testing.expect(std.mem.indexOf(u8, rt.window.log_line(i), "RESTART") == null);
    // Undo is the first row, and gives back the coin paid before the jump, not the start.
    try Do.key(rt, 13);
    try testing.expect(!rt.window.menu.open and !host_mod.game_over(&rt.world));
    try testing.expectEqual(@as(i64, 1), Do.coins(rt));
    // The undone game can end again.
    try Do.end(rt);
    try testing.expectEqual(@as(?menu_mod.Card, .ending), rt.window.menu.card);
    // Restart is under Undo unless the move is spent, and asks nothing.
    try Do.key(rt, 40);
    try Do.key(rt, 13);
    try testing.expect(!rt.window.menu.open and Do.coins(rt) == 0);

    // Each save is later than every one before it, so Continue finds it.
    for ([_]u8{ 3, 1, 2 }) |slot| _ = try rt.save_to(slot);
    try testing.expect(rt.use_cards("Page title", true));
    try testing.expectEqual(@as(?u8, 2), rt.window.menu.newest);

    // The script's own title wins, `none` has no card, and a game begun again goes straight in.
    try rt.load_deck(1);
    try testing.expect(!rt.use_cards("Page title", false));
    try testing.expect(rt.use_cards("Page title", true));
    try testing.expectEqualStrings("The Quay", rt.window.menu.title());
    try rt.load_deck(2);
    try testing.expect(!rt.use_cards("Page title", true) and !rt.window.menu.open);
}

test "P76-05: the phone panel has the window's words, and a press does what a click there does" {
    const testing = std.testing;
    const script =
        \\speech: click
        \\phrase TouchContinue: "Go on"
        \\scene Quay:
        \\  cast: Hero, Rook
        \\  props: Rope
        \\  marks: Pier
        \\  player Hero
        \\room Quay:
        \\  mark Pier at 60 120
        \\  prop Rope at 220 110
        \\remember Carries(Hero, Lamp)
        \\on cue Uses(Hero, Rope):
        \\  say Rook: "Not that rope."
        \\on cue Ask(Hero):
        \\  say Rook: "Which way?"
        \\  choice "East.":
        \\    remember Went(Hero, East)
        \\  choice "West.":
        \\    remember Went(Hero, West)
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero", .command_bar = true })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.slots_kept = 4;
    rt.window.menu.offers.sound = true;
    rt.window.set_dev_hud(false, false);

    const See = struct {
        rows: phone_panel.Rows = .{},
        fn row(self: *@This(), r: *WasmRuntime, kind: phone_panel.Kind, text: []const u8) ?phone_panel.Row {
            r.phone_rows(&self.rows);
            var it = phone_panel.Reader{ .rest = self.rows.bytes() };
            while (it.next()) |got| if (got.kind == kind and std.mem.eql(u8, got.text, text)) return got;
            return null;
        }
        fn press(self: *@This(), r: *WasmRuntime, kind: phone_panel.Kind, text: []const u8) !BrowserActionTag {
            const got = self.row(r, kind, text) orelse return error.TestExpectedRow;
            return try r.press_row(@intFromEnum(got.kind), got.arg, got.value);
        }
    };
    var see = See{};
    try testing.expect(see.row(rt, .type, "Type a command") != null);
    try testing.expectEqual(phone_panel.PICKED, see.row(rt, .verb, "WALK").?.flags);
    try testing.expectEqual(BrowserActionTag.item_selected, try see.press(rt, .item, "Lamp"));
    try testing.expectEqual(phone_panel.PICKED, see.row(rt, .item, "Lamp").?.flags);
    try testing.expectEqual(BrowserActionTag.verb_changed, try see.press(rt, .verb, "USE"));
    try testing.expectEqual(@as(u8, 0), see.row(rt, .item, "Lamp").?.flags);

    // A finger beside the rope uses it; a mouse there, or a finger far off, does not.
    const rope = renderer.prop_anchor(rt.window.art, rt.capture().hotspots[0], CANVAS_WIDTH, CANVAS_HEIGHT);
    var gap: i32 = 0;
    while (rt.tap_hits(rt.screen(rt.capture()), rt.capture(), .{ .x = rope.x + gap, .y = rope.y })) gap += 4;
    gap += 24;
    try testing.expectEqual(rope.x + gap, rt.tap_point(rope.x + gap, rope.y, 0).?.x);
    try testing.expect(rt.tap_point(rope.x + gap, rope.y, 75).?.x < rope.x + gap);
    try testing.expectEqual(rope.x + gap + 200, rt.tap_point(rope.x + gap + 200, rope.y, 10_000).?.x);
    _ = try rt.tap(rope.x + gap, rope.y, 75);
    for (0..12) |_| if (!rt.messages.pending()) try rt.step_tick();

    // Its reply waits to be read: the bars do nothing until it is.
    try testing.expect(see.row(rt, .speaker, "Rook") != null and see.row(rt, .line, "Not that rope.") != null);
    try testing.expectEqual(phone_panel.WAITS, see.row(rt, .verb, "LOOK").?.flags);
    try testing.expectEqual(BrowserActionTag.none, try see.press(rt, .verb, "LOOK"));
    while (rt.messages.pending()) try testing.expectEqual(BrowserActionTag.message_dismissed, try see.press(rt, .next, "Go on"));

    // A choice is answered from its row, never from the small card drawn on the picture.
    _ = try rt.vm.fire_cue(rt.compiled_program().?, "Ask", rt.player_entity, null, null);
    try rt.step_tick();
    while (rt.messages.pending()) _ = try see.press(rt, .next, "Go on");
    try testing.expectEqual(@as(u8, 1), see.row(rt, .choice, "West.").?.arg);
    const card = rt.dialogue_panel_now().?.rect;
    try testing.expectEqual(BrowserActionTag.none, try rt.tap(card.x + @divTrunc(card.w, 2), card.y + card.h - 20, 75));
    try testing.expectEqual(BrowserActionTag.none, try rt.press_row(@intFromEnum(phone_panel.Kind.choice), 9, 0));
    try testing.expectEqual(BrowserActionTag.dialogue_answered, try see.press(rt, .choice, "West."));
    try testing.expect(rt.world.has_fact(rt.player_entity, rt.world.lookup_relation("Went").?, rt.world.lookup_entity("West").?.to_int()));

    // The menu covers the game: its rows alone, and an empty slot has nothing to load.
    rt.toggle_menu();
    try testing.expect(see.row(rt, .title, "Paused") != null and see.row(rt, .verb, "LOOK") == null);
    try testing.expectEqual(BrowserActionTag.none, try rt.press_row(@intFromEnum(phone_panel.Kind.verb), 1, 0));
    _ = try see.press(rt, .entry, "Save");
    _ = try see.press(rt, .entry, "2. Empty");
    try testing.expect(see.row(rt, .note, "[Game saved.]") != null);
    _ = try see.press(rt, .entry, "Load");
    try testing.expectEqual(phone_panel.WAITS, see.row(rt, .entry, "1. Empty").?.flags & phone_panel.WAITS);
    _ = try see.press(rt, .entry, "Back");
    _ = try see.press(rt, .entry, "Sound");
    const effects = see.row(rt, .volume, "Effects").?;
    try testing.expectEqual(@as(u8, 10), effects.value);
    _ = try rt.press_row(@intFromEnum(effects.kind), effects.arg, 7);
    try testing.expectEqual(@as(u8, 7), rt.window.menu.sound.effects);
    _ = try rt.press_row(@intFromEnum(effects.kind), effects.arg, 255);
    try testing.expectEqual(@as(u8, 10), rt.window.menu.sound.effects);
    _ = try see.press(rt, .entry, "Back");
    _ = try see.press(rt, .entry, "Help");
    try testing.expect(see.row(rt, .note, "Pick a verb, then tap something in the picture.") != null);
    _ = try see.press(rt, .entry, "Back");
    _ = try see.press(rt, .entry, "Resume");
    try testing.expect(!rt.window.menu.open);
    try testing.expectEqual(BrowserActionTag.none, try rt.press_row(200, 0, 0));
}

test "P74-09: a number key never restarts a lone game, and a game started again keeps its profile" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero
        \\  props: Key
        \\  marks: Gate
        \\  player Hero
        \\profile "quay"
        \\kept property Runs(who, n)
        \\on cue Count(Hero):
        \\  raise Runs(Hero) by 1
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();
    _ = try rt.vm.fire_cue(&rt.program.?, "Count", rt.world.lookup_entity("Hero").?, null, null);
    try rt.step_tick();
    try rt.step_tick();
    const clock = rt.clock();
    try testing.expect(clock > 0);
    try testing.expectEqual(BrowserActionTag.none, try rt.dispatch_event(.{ .kind = .key_down, .key_code = '1' }));
    try testing.expectEqual(clock, rt.clock());

    try rt.load_deck(0);
    try testing.expectEqual(@as(?u32, 1), rt.world.get_property(rt.world.lookup_entity("Hero").?, rt.world.lookup_relation("Runs").?));
    // The page has not read the change yet, so it is still told of it.
    try testing.expect(rt.profile.changed);
    // A refused profile stays refused, so nothing is written over it.
    try testing.expect(!rt.load_profile("damaged"));
    try rt.load_deck(0);
    try testing.expect(rt.profile.read_only);
}

test "P74-09: a browser scrub keeps a kept relation's facts" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero
        \\  props: Key
        \\  marks: Gate
        \\  player Hero
        \\profile "quay"
        \\kept relation Unlocked(who, what)
        \\relation Lit(what)
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();
    const tick0 = rt.world.current_tick;
    rt.record_snapshot();
    const hero = rt.world.lookup_entity("Hero").?;
    const key = rt.world.lookup_entity("Key").?;
    try rt.world.remember(hero, rt.world.lookup_relation("Unlocked").?, key.to_int(), 0);
    try rt.world.remember(key, rt.world.lookup_relation("Lit").?, 0, 0);
    rt.scrub_to_tick(tick0);
    const k = rt.world.lookup_entity("Key").?;
    try testing.expect(rt.world.has_fact(rt.world.lookup_entity("Hero").?, rt.world.lookup_relation("Unlocked").?, k.to_int()));
    try testing.expect(!rt.world.has_fact(k, rt.world.lookup_relation("Lit").?, null));
}

test "D-235: a scrub whose tangent world cannot be read rebinds the VM to the real world" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero
        \\  props: Key
        \\  marks: Gate, Altar
        \\  player Hero
        \\branch Trial:
        \\  for Hero
        \\  keystone Key
        \\  converge at Quay Altar
        \\  lasts 50 ticks
        \\open branch Trial
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();
    try testing.expect(rt.hypervisor.?.branch_active);

    // A snapshot written before the branch opened, cut just after its "no branch" byte, so the
    // tangent section is freed and then fails to read.
    var writer: std.Io.Writer = .fixed(&rt.snapshot_bufs[0]);
    writer.writeInt(u32, rt.program_names, .little) catch return error.TestUnexpectedResult;
    writer.writeInt(u32, rt.program_names_crc, .little) catch return error.TestUnexpectedResult;
    rt.world.save_state_after(&writer, rt.program_names) catch return error.TestUnexpectedResult;
    save_mod.write_spatial_state(&writer, &rt.spatial, save_mod.SAVE_VERSION) catch return error.TestUnexpectedResult;
    save_mod.write_vm_state(&writer, &rt.vm, save_mod.SAVE_VERSION) catch return error.TestUnexpectedResult;
    writer.writeByte(0) catch return error.TestUnexpectedResult;
    rt.snapshot_lens[0] = writer.end;
    rt.snapshot_ticks[0] = 0;
    rt.snapshot_count = 1;
    rt.snapshot_head = 1;

    rt.scrub_to_tick(0);
    try testing.expect(rt.hypervisor.?.branch_world == null);
    try testing.expect(rt.vm.world == rt.active_world());
}

test "P48-22: a turn game in the browser ticks once per resolved command and not on the page's timer" {
    const testing = std.testing;
    const script =
        \\clock: turns
        \\scene Quay:
        \\  cast: Hero
        \\  props: Rope
        \\  marks: Steps, Pier
        \\
        \\command Takes: "take <thing>"
        \\
        \\routine Idle(Hero):
        \\  wait 1 ticks
        \\
        \\on cue Takes(Hero, Rope):
        \\  remember Carries(Hero, Rope)
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero", .command_bar = true })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();
    try testing.expect(rt.turn_clock());
    const start = rt.clock();
    // The page's timer does not move a turn clock while the player stands still.
    try testing.expect(!rt.clock_runs());
    // A refused command takes no turn; a resolved one takes exactly one.
    try rt.default_typed("xyzzy");
    try testing.expectEqual(start, rt.clock());
    try rt.default_typed("take the rope");
    try testing.expectEqual(start + 1, rt.clock());
    try testing.expect(rt.world.has_fact(rt.world.lookup_entity("Hero").?, rt.world.lookup_relation("Carries").?, rt.world.lookup_entity("Rope").?.to_int()));
}

test "P48-25: turn clock ticks once per clicked action, finishes walk-to-act, and wraps snapshots cleanly" {
    const testing = std.testing;
    const script =
        \\clock: turns
        \\scene Quay:
        \\  cast: Hero
        \\  props: Rope, Crate
        \\  marks: Steps, Pier
        \\
        \\relation Pulled(who)
        \\
        \\routine Idle(Hero):
        \\  wait 1 ticks
        \\
        \\on cue Takes(Hero, Rope):
        \\  remember Pulled(Hero)
        \\  say Hero: "Got the rope."
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero", .command_bar = false })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();

    // 1. Handled prop click ticks ONCE (not twice).
    const rope = rt.world.lookup_entity("Rope").?;
    const crate = rt.world.lookup_entity("Crate").?;
    const wp0 = rt.spatial.graph.waypoints.items[0].id;
    const wp1 = rt.spatial.graph.waypoints.items[1].id;
    const reach_wp = rt.reach_mark(rope).?;
    try rt.spatial.register_entity(rt.player_entity, reach_wp, 2);
    const t0 = rt.clock();
    rt.active_verb = .pick_up;
    const hs0_screen = renderer.world_to_screen(rt.spatial.hotspots.items[0].pos.x, rt.spatial.hotspots.items[0].pos.y, CANVAS_WIDTH, CANVAS_HEIGHT);
    const tag1 = try rt.dispatch_event(.{ .kind = .pointer_down, .x = hs0_screen.x, .y = hs0_screen.y });
    try testing.expectEqual(BrowserActionTag.cue_fired, tag1);
    try testing.expectEqual(t0 + 1, rt.clock());
    try testing.expect(rt.world.has_fact(rt.player_entity, rt.world.lookup_relation("Pulled").?, 0));

    // 2. Unhandled LOOK on Crate ticks once in clock: turns.
    const t1 = rt.clock();
    rt.active_verb = .look_at;
    _ = try rt.act_now(crate, "An old crate.", .none, true);
    try testing.expectEqual(t1 + 1, rt.clock());

    // 3. Walk-to-act keeps clock_runs() true until release_approach fires.
    const far_wp = if (reach_wp == wp0) wp1 else wp0;
    try rt.spatial.register_entity(rt.player_entity, far_wp, 100);
    rt.active_verb = .pick_up;
    try testing.expectEqual(BrowserActionTag.walk_issued, try rt.dispatch_event(.{ .kind = .pointer_down, .x = hs0_screen.x, .y = hs0_screen.y }));
    try testing.expect(rt.clock_runs());
    var guard: usize = 0;
    while (rt.clock_runs() and guard < 20) : (guard += 1) {
        try rt.step_tick();
    }
    try testing.expect(!rt.clock_runs());

    // 4. Snapshot ring wraps past 32 without losing recent history, and failed record_snapshot
    //    leaves existing slots intact.
    for (0..40) |_| try rt.step_tick();
    try testing.expectEqual(@as(usize, MAX_WASM_SNAPSHOTS), rt.snapshot_count);
    const newest_tick = rt.clock();
    rt.scrub_to_tick(newest_tick);
    try testing.expectEqual(newest_tick, rt.clock());
    // Scrubbing to an older retained tick (newest - 10) restores an earlier tick cleanly.
    rt.scrub_to_tick(newest_tick - 10);
    try testing.expectEqual(newest_tick - 10, rt.clock());

    // Simulate oversized snapshot isolation: fill slot at snapshot_head, make a huge fact string?
    // Even simpler: verify snapshot_bufs[snapshot_head] isn't zeroed/corrupted when snapshot fails
    // by testing with PendingWeavesNotDispatched (write_vm_state fails!).
    const slot_before = rt.snapshot_head;
    const len_before = rt.snapshot_lens[slot_before];
    const tick_before = rt.snapshot_ticks[slot_before];
    var saved_bytes: [64]u8 = undefined;
    const cmp_len = @min(len_before, saved_bytes.len);
    @memcpy(saved_bytes[0..cmp_len], rt.snapshot_bufs[slot_before][0..cmp_len]);
    try rt.vm.pending_weaves.append(.{ .caster = rt.player_entity, .draft = .none, .target = crate });
    defer rt.vm.pending_weaves.clearRetainingCapacity();
    rt.record_snapshot();
    try testing.expectEqual(slot_before, rt.snapshot_head);
    try testing.expectEqual(len_before, rt.snapshot_lens[slot_before]);
    try testing.expectEqual(tick_before, rt.snapshot_ticks[slot_before]);
    try testing.expectEqualSlices(u8, saved_bytes[0..cmp_len], rt.snapshot_bufs[slot_before][0..cmp_len]);

    // 5. Turn-clock walk unpauses after scrub_to_tick so a player click finishes the walk.
    rt.scrub_to_tick(newest_tick);
    try testing.expect(rt.is_paused);
    try rt.spatial.register_entity(rt.player_entity, far_wp, 100);
    try testing.expect(try rt.plan_walk(reach_wp));
    try testing.expect(!rt.is_paused);
    try testing.expect(rt.clock_runs());
}

test "D-283: in a real-time deck a walk click resumes the clock a scrub paused" {
    const testing = std.testing;
    const script =
        \\scene: Quay
        \\cast: Hero
        \\marks: Steps, Pier
        \\routine Idle(Hero):
        \\  wait 50 ticks
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();
    try testing.expect(!rt.turn_clock());

    rt.record_snapshot();
    rt.scrub_to_tick(rt.clock());
    try testing.expect(rt.is_paused);
    const pier = rt.spatial.graph.find_waypoint("Pier").?;
    try testing.expect(try rt.plan_walk(pier));
    try testing.expect(!rt.is_paused);

    // A walk over to act on something resumes it too.
    rt.scrub_to_tick(rt.clock());
    try testing.expect(rt.is_paused);
    const steps = rt.spatial.graph.find_waypoint("Steps").?;
    try testing.expect(try rt.plan_walk_to_act(steps));
    try testing.expect(!rt.is_paused);
}

test "D-138: watch_scene captures another room read-only without moving the VM scene" {
    const testing = std.testing;
    const script =
        \\scene FrontHall:
        \\  cast: Watcher, Guest
        \\  marks: Doorstep
        \\  props: Lamp
        \\
        \\scene BackRoom:
        \\  marks: EaselSpot
        \\  props: Easel
        \\
        \\routine WatcherLoop(Watcher):
        \\  wait 5 ticks
    ;
    const decks = [_]Deck{script_deck_with("WATCH", script, .{ .player = "Watcher" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();

    const front = rt.world.lookup_entity("FrontHall").?;
    const back = rt.world.lookup_entity("BackRoom").?;
    const easel = rt.world.lookup_entity("Easel").?;
    const easel_wp = rt.spatial.graph.find_waypoint_in_room(back, "EaselSpot").?;
    try rt.spatial.register_entity(try rt.world.intern_entity("Guest"), easel_wp, 5);
    try rt.vm.transition_to_scene(front);

    // Capturing normally shows FrontHall.
    try testing.expect(!rt.watching_other_scene());
    const front_frame = rt.capture();
    try testing.expectEqualStrings("FrontHall", front_frame.current_scene[0..front_frame.current_scene_len]);
    try testing.expectEqual(front, front_frame.scene_entity);

    // Watching BackRoom displays its cast and props without changing vm.current_scene.
    rt.watch_scene = back;
    try testing.expect(rt.watching_other_scene());
    const watched = rt.capture();
    try testing.expectEqualStrings("BackRoom", watched.current_scene[0..watched.current_scene_len]);
    try testing.expectEqual(back, watched.scene_entity);
    try testing.expectEqual(front, rt.vm.current_scene.?);
    try testing.expectEqual(@as(usize, 1), watched.hotspot_count);
    try testing.expectEqual(easel, watched.hotspots[0].entity);

    // Stage clicks stay read-only while watching another room.
    const hs_screen = renderer.world_to_screen(watched.hotspots[0].x, watched.hotspots[0].y, CANVAS_WIDTH, CANVAS_HEIGHT);
    try testing.expectEqual(BrowserActionTag.none, try rt.dispatch_event(.{ .kind = .pointer_down, .x = hs_screen.x, .y = hs_screen.y }));
    try testing.expect(std.mem.indexOf(u8, rt.get_banner(), "read-only") != null);

    // Reloading the deck clears watch_scene.
    try rt.load_deck(0);
    try testing.expectEqual(@as(?EntityId, null), rt.watch_scene);
}

test "P48-19: hint key steps tiers in the browser and feature queries work without tables" {
    const testing = std.testing;
    const script =
        \\scene: Store
        \\cast: Valerius, Hesper
        \\marks: Door
        \\
        \\relation Knows(who, what)
        \\relation Caught(who)
        \\relation Hearing(who)
        \\relation Solved(who)
        \\
        \\axis Justice between Cruelty and Leniency
        \\axis Mercy between Vengeance and Softness
        \\
        \\remember Justice(Valerius, 4)
        \\remember Mercy(Valerius, 3)
        \\remember Caught(Hesper)
        \\remember Knows(Valerius, Hear)
        \\
        \\decision Counsel:
        \\  actor Valerius
        \\  fires Counselled
        \\  requires Caught(Hesper)
        \\  option Hear:
        \\    picks 1 when Caught(Hesper)
        \\
        \\dilemma Bread:
        \\  actor Valerius
        \\  fires Judged
        \\  requires Hearing(Hesper)
        \\  weighs Justice against Mercy
        \\  strong Justice: "Lashes." -> Flog
        \\  moderate Justice: "Cells." -> Cells
        \\  neutral: "Why?" -> Weigh
        \\  moderate Mercy: "Work." -> Pardon
        \\  strong Mercy: "Go." -> Free
        \\
        \\goal ClearName:
        \\  need ObtainProof:
        \\    room Store
        \\    met Solved(Hesper)
        \\    hint 1 "Look around the Store."
        \\    hint 2 "Speak with Valerius."
        \\    hint 3 "Settle Hesper's trial."
        \\
        \\on cue Counselled(Valerius, Hear):
        \\  remember Hearing(Hesper)
    ;
    const decks = [_]Deck{script_deck_with("QUERY", script, .{ .player = "Hesper" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();

    // H steps through tiers 1 -> 2 -> 3 and wraps back to 1 on the banner.
    try testing.expectEqual(BrowserActionTag.hint_shown, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'h' }));
    try testing.expectEqualStrings("Look around the Store.", rt.get_banner());
    try testing.expectEqual(BrowserActionTag.hint_shown, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'H' }));
    try testing.expectEqualStrings("Speak with Valerius.", rt.get_banner());
    try testing.expectEqual(BrowserActionTag.hint_shown, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'h' }));
    try testing.expectEqualStrings("Settle Hesper's trial.", rt.get_banner());
    try testing.expectEqual(BrowserActionTag.hint_shown, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'h' }));
    try testing.expectEqualStrings("Look around the Store.", rt.get_banner());

    // Feature queries work through WasmRuntime without tables.
    var out: [256]u8 = undefined;
    var out_len: usize = 0;
    const h_len = rt.query_hint(2, &out);
    try testing.expectEqualStrings("Speak with Valerius.", out[0..h_len]);
    try testing.expectEqual(@as(usize, 0), rt.query_hint(0, &out));

    // Tick into Counsel -> Hear, then Bread -> Weigh.
    try rt.step_tick();
    try testing.expectEqual(@as(i32, 1), rt.query_decision("Counsel", &out, &out_len));
    try testing.expectEqualStrings("Hear", out[0..out_len]);

    try rt.step_tick();
    try rt.step_tick();
    try testing.expectEqual(@as(i32, 2), rt.query_dilemma("Bread", &out, &out_len));
    try testing.expectEqualStrings("Weigh", out[0..out_len]);

    // Before learning Mercy of Valerius, query_known_value hides it; once known, returns 3.
    try testing.expectEqual(UNKNOWN_VALUE, rt.query_known_value("Valerius", "Mercy"));
    const hesper = rt.world.lookup_entity("Hesper").?;
    try rt.world.remember(hesper, rt.world.lookup_relation("Knows").?, (try rt.world.intern_entity("Mercy of Valerius")).to_int(), 0);
    try testing.expectEqual(@as(i32, 3), rt.query_known_value("Valerius", "Mercy"));
}

test "P48-21: browser runtime draws accented display names distinctly and measures by characters" {
    const testing = std.testing;
    const accented_script =
        "scene: Bistro\n" ++
        "cast: Mireille\n" ++
        "props: Espresso\n" ++
        "marks: Terrace\n" ++
        "name Bistro: \"Caf\xc3\xa9 de l'\xc5\x92il\"\n" ++
        "name Mireille: \"H\xc3\xa9l\xc3\xa8ne\"\n" ++
        "name Espresso: \"Caf\xc3\xa9 cr\xc3\xa8me\"\n\n" ++
        "routine Idle(Mireille):\n" ++
        "  wait 5 ticks\n";
    const qmark_script =
        \\scene: Bistro
        \\cast: Mireille
        \\props: Espresso
        \\marks: Terrace
        \\name Bistro: "Caf? de l'?il"
        \\name Mireille: "H?l?ne"
        \\name Espresso: "Caf? cr?me"
        \\
        \\routine Idle(Mireille):
        \\  wait 5 ticks
    ;

    const a_decks = [_]Deck{script_deck_with("ACCENT", accented_script, .{ .player = "Mireille" })};
    const q_decks = [_]Deck{script_deck_with("QMARK", qmark_script, .{ .player = "Mireille" })};

    defer dialogue_panel.clear_display_names();
    const font_mod = @import("display/font.zig");
    var text = canvas_mod.TextProbe{};
    var rect = canvas_mod.RectProbe{};
    var a_hash: u64 = 0;
    {
        const a_rt = try testing.allocator.create(WasmRuntime);
        defer testing.allocator.destroy(a_rt);
        a_rt.* = try WasmRuntime.init(testing.allocator, &a_decks, 0);
        defer a_rt.deinit();
        a_rt.bind();
        a_rt.render_frame_probed(.{ .text = &text, .rect = &rect });
        a_hash = std.hash.Wyhash.hash(0, a_rt.framebuffer[0 .. CANVAS_WIDTH * CANVAS_HEIGHT * 4]);
    }

    var q_hash: u64 = 0;
    {
        const q_rt = try testing.allocator.create(WasmRuntime);
        defer testing.allocator.destroy(q_rt);
        q_rt.* = try WasmRuntime.init(testing.allocator, &q_decks, 0);
        defer q_rt.deinit();
        q_rt.bind();
        q_rt.render_frame();
        q_hash = std.hash.Wyhash.hash(0, q_rt.framebuffer[0 .. CANVAS_WIDTH * CANVAS_HEIGHT * 4]);
    }

    try testing.expect(a_hash != q_hash);

    var found_helene = false;
    for (text.draws[0..text.count]) |d| {
        if (std.mem.eql(u8, d.get_text(), "H\xc3\xa9l\xc3\xa8ne")) {
            found_helene = true;
            try testing.expectEqual(font_mod.text_width("H\xc3\xa9l\xc3\xa8ne", 2), d.w);
        }
    }
    try testing.expect(found_helene);
}

test "WasmRuntime.init_in_place binds internal pointers without bind() and cleans up on failing deck load" {
    const testing = std.testing;
    const pixels = try testing.allocator.alloc(u8, FRAMEBUFFER_BYTES);
    defer testing.allocator.free(pixels);

    const ok_decks = [_]Deck{.{
        .title = "OK",
        .load = struct {
            fn load(_: *WasmRuntime) anyerror!void {}
        }.load,
    }};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    try rt.init_in_place(testing.allocator, &ok_decks, 0, pixels, dice_mod.DEFAULT_SEED);
    defer rt.deinit();
    try testing.expect(rt.vm.world == &rt.world);
    try testing.expect(rt.vm.spatial == &rt.spatial);
    try testing.expect(rt.window.audio_bridge == &rt.audio);

    const fail_decks = [_]Deck{.{
        .title = "FAIL",
        .load = struct {
            fn load(_: *WasmRuntime) anyerror!void {
                return error.OutOfMemory;
            }
        }.load,
    }};
    const bad_rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(bad_rt);
    try testing.expectError(error.OutOfMemory, bad_rt.init_in_place(testing.allocator, &fail_decks, 0, pixels, dice_mod.DEFAULT_SEED));
}

test "P49-01: desktop and browser draw identical cycled frames and leave world and saves unchanged" {
    const testing = std.testing;
    const row = "  \"" ++ &@as([320]u8, @splat('a')) ++ "\"\n";
    const rows = comptime blk: {
        var acc: []const u8 = "";
        for (0..180) |_| acc = acc ++ row;
        break :blk acc;
    };
    const script =
        \\scene TidePool:
        \\  cast: Hero
        \\  marks: Rock
        \\  backdrop: PoolBg
        \\palette:
        \\  "." transparent
        \\  "a" 10 20 30
        \\  "b" 40 50 60
        \\  "c" 70 80 90
        \\cycle "a" "b" "c" every 8
        \\image PoolBg:
        \\
    ++ rows ++
        \\image HeroDot:
        \\  "bb"
        \\  "bb"
        \\sprite Hero: HeroDot
        \\routine Wait(Hero):
        \\  wait 1 ticks
    ;
    const decks = [_]Deck{script_deck("POOL", script)};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();

    var desktop = try renderer.DisplayWindow.init_offscreen(testing.io, CANVAS_WIDTH, CANVAS_HEIGHT);
    defer desktop.deinit();

    const facts0 = rt.world.fact_count();
    var buf0: [65536]u8 = undefined;
    var w0: std.Io.Writer = .fixed(&buf0);
    try rt.world.save_state(&w0);

    var hashes: [2]u64 = undefined;
    for ([_]u64{ 0, 8 }, 0..) |clock, idx| {
        rt.window.animation_clock = clock;
        rt.render_frame();
        const browser_hash = std.hash.Wyhash.hash(0, rt.framebuffer);
        hashes[idx] = browser_hash;

        const frame = rt.capture();
        const shown = rt.screen(frame);
        desktop.theme = shown.theme;
        desktop.art = shown.art;
        desktop.animation_clock = shown.animation_clock;
        desktop.footer_text = shown.footer_text;
        desktop.backdrop_color = shown.backdrop_color;
        desktop.active_verb = shown.active_verb;
        desktop.messages = shown.messages;
        desktop.cue_banner_text = shown.cue_banner_text;
        desktop.cue_banner_len = shown.cue_banner_len;
        desktop.log_text = shown.log_text;
        desktop.log_len = shown.log_len;
        desktop.log_count = shown.log_count;
        desktop.command_bar_enabled = shown.command_bar_enabled;
        desktop.command_bar_focused = shown.command_bar_focused;
        desktop.command_input = shown.command_input;
        desktop.command_len = shown.command_len;
        desktop.dev_hud = shown.dev_hud;
        desktop.log_visible = shown.log_visible;
        desktop.render_frame(frame, rt.is_paused);
        try testing.expectEqual(browser_hash, desktop.frame_hash().?);
        try testing.expectEqualSlices(u8, desktop.canvas.?.pixels, rt.framebuffer);
        const px = rt.pixel(20, 120);
        if (clock == 0) {
            try testing.expectEqual(RgbaColor{ .r = 10, .g = 20, .b = 30, .a = 255 }, px);
        } else {
            try testing.expectEqual(RgbaColor{ .r = 70, .g = 80, .b = 90, .a = 255 }, px);
        }
    }
    try testing.expect(hashes[0] != hashes[1]);

    try testing.expectEqual(facts0, rt.world.fact_count());
    var buf8: [65536]u8 = undefined;
    var w8: std.Io.Writer = .fixed(&buf8);
    try rt.world.save_state(&w8);
    try testing.expectEqualSlices(u8, w0.buffered(), w8.buffered());
}

test "P49-02: submit_command runs on_typed and default_typed and honours turn clocks" {
    const testing = std.testing;
    const script =
        \\clock: turns
        \\scene Shore:
        \\  cast: Hero
        \\  props: Lamp
        \\  marks: Pier
        \\command Surveys: "look"
        \\on cue Surveys(Hero):
        \\  remember Looked(Hero)
    ;
    const Hooks = struct {
        var seen: usize = 0;
        fn typed(rt: *WasmRuntime, line: []const u8) anyerror!void {
            seen += line.len;
            try rt.default_typed(line);
        }
    };
    Hooks.seen = 0;
    const decks = [_]Deck{
        script_deck_with("HOOKED", script, .{ .on_typed = Hooks.typed }),
        script_deck("DEFAULT", script),
    };
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();

    // Unknown command takes no turn; valid command runs hook and advances one turn.
    try rt.submit_command("xyzzy");
    try testing.expectEqual(@as(usize, 5), Hooks.seen);
    try testing.expectEqual(@as(u64, 0), rt.world.current_tick);

    try rt.submit_command("look");
    try testing.expectEqual(@as(usize, 9), Hooks.seen);
    try testing.expectEqual(@as(u64, 1), rt.world.current_tick);

    // Default deck without on_typed still resolves via default_typed.
    try rt.load_deck(1);
    try rt.submit_command("look");
    try testing.expectEqual(@as(u64, 1), rt.world.current_tick);
}

test "P74-10: an ask opens the bar in a deck without one, holds the clock, and takes SAVE as its answer" {
    const testing = std.testing;
    const script =
        \\player Hero
        \\entity Scene
        \\scene Shore:
        \\  cast: Hero
        \\  marks: Pier
        \\property Name(who, text)
        \\transition to scene Shore
        \\routine Hi(Hero):
        \\  ask Hero "Your name?" into Name
        \\  say Hero: "I am {Name(Hero)}."
    ;
    const decks = [_]Deck{script_deck("ASK", script)};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.slots_kept = 1;
    const hero = rt.world.lookup_entity("Hero").?;

    try testing.expect(!rt.command_bar_on());
    var ticks: usize = 0;
    while (!host_mod.asking(&rt.world) and ticks < 4) : (ticks += 1) try rt.step_tick();
    try testing.expect(host_mod.asking(&rt.world));
    rt.render_frame();
    // The bar opens, focused, in a deck that has none, and the page's timer stops.
    try testing.expect(rt.command_bar_on() and rt.window.command_bar_focused);
    try testing.expect(!rt.timer_ticks());
    // It takes printable ASCII up to 24 characters and ignores other keys.
    for ("abcdefghijklmnopqrstuvwxyz") |ch| _ = try rt.dispatch_event(.{ .kind = .char, .key_code = ch });
    _ = try rt.dispatch_event(.{ .kind = .char, .key_code = 7 });
    try testing.expectEqual(@as(usize, 24), rt.window.command_len);
    // Esc clears the line and asks again; the bar keeps focus.
    _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = 27 });
    try testing.expect(rt.window.command_len == 0 and rt.window.command_bar_focused);

    // SAVE is the answer while the ask is open, not a save.
    rt.slots_changed = 0;
    try rt.submit_command("SAVE");
    try testing.expect(rt.slots_changed == 0 and !host_mod.asking(&rt.world));
    const name_rel = rt.world.lookup_relation("Name").?;
    try testing.expectEqualStrings("#text:SAVE", rt.world.get_entity_name(EntityId.from_int(rt.world.get_property(hero, name_rel).?)).?);
    rt.render_frame();
    try testing.expect(!rt.command_bar_on() and rt.timer_ticks());
}

test "P59-07: typed SAVE and RESTORE keep one slot, game over offers RESTORE, and bad bytes are refused" {
    const testing = std.testing;
    const script =
        \\clock: turns
        \\player Hero
        \\scene Shore:
        \\  cast: Hero
        \\  props: Lamp, Shell
        \\  marks: Pier
        \\on cue Takes(Hero, Lamp):
        \\  remember Lit(Lamp)
        \\on cue Takes(Hero, Shell):
        \\  game over "The sea takes you."
    ;
    const decks = [_]Deck{script_deck("SAVES", script)};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    const lamp = rt.world.lookup_entity("Lamp").?;
    const hero = rt.world.lookup_entity("Hero").?;
    const lit = struct {
        fn f(r: *WasmRuntime, l: EntityId) bool {
            const rel = r.world.lookup_relation("Lit") orelse return false;
            return r.world.find_first(l, rel, null) != null;
        }
    }.f;

    // Until the page turns saves on, SAVE is the script's word.
    try testing.expect((try rt.typed_save("save")) == null);
    rt.slots_kept = 1;
    try testing.expectEqualStrings("There is no saved game to restore.", (try rt.typed_save("restore")).?);
    try testing.expectEqualStrings("[Game saved.]", (try rt.typed_save("SAVE")).?);
    try testing.expect(rt.slots_changed == 1);
    try testing.expect((try rt.typed_save("save the lamp")) == null);

    try rt.submit_command("take lamp");
    try testing.expect(lit(rt, lamp));
    try testing.expectEqualStrings("[Game restored.]", (try rt.typed_save("restore")).?);
    try testing.expect(!lit(rt, lamp));

    // After game over the prompt offers RESTORE, and RESTORE loads the slot.
    try rt.submit_command("take shell");
    try testing.expect(host_mod.game_over(&rt.world));
    // The page shows the prompt itself, once, and its clock stops (jam F10, D-351).
    try testing.expect(rt.game_over_shown);
    try testing.expect(std.mem.indexOf(u8, &rt.banner_buf, "RESTART") != null);
    try testing.expect(!rt.timer_ticks());
    var buf: [160]u8 = undefined;
    const prompt = try rt.run_turn(&rt.command_interp, hero, "look", &buf);
    try testing.expectEqualStrings("Would you like to RESTART, RESTORE a saved game, or UNDO your last move?", prompt.text.?);
    try testing.expect((try rt.typed_save("save")) == null);
    try testing.expectEqualStrings("[Game restored.]", (try rt.run_turn(&rt.command_interp, hero, "restore", &buf)).text.?);
    try testing.expect(!host_mod.game_over(&rt.world));

    // Bytes from the page that are not this build's save are refused whole.
    const tick = rt.world.current_tick;
    const ptr = rt.reserve_save(16).?;
    @memset(ptr[0..16], 0xAB);
    try testing.expectEqualStrings("That saved game cannot be restored here.", (try rt.typed_save("restore")).?);
    try testing.expectEqual(tick, rt.world.current_tick);
    try testing.expect(rt.reserve_save(0) == null);
    try testing.expect(rt.reserve_save(WasmRuntime.MAX_SAVE_BYTES + 1) == null);
}

test "P68-01 / D-319: browser runtime switches to custom verbset by Verbs fact, clicks custom verb, and restores stock" {
    const testing = std.testing;
    const script =
        \\scene Reef:
        \\  cast: Hero
        \\  props: Rope
        \\  marks: Bottom
        \\  player Hero
        \\room Reef:
        \\  mark Bottom at 60 120
        \\  prop Rope at 220 110
        \\verbset Drowning:
        \\  verb Dive: "DIVE"
        \\  verb Grab: "GRAB" word "Grab" at range
        \\remember Verbs(Drowning)
        \\on cue Grab(Hero, Rope):
        \\  remember Grabbed(Rope)
        \\on cue Restores(Hero):
        \\  forget Verbs(Drowning)
    ;
    const decks = [_]Deck{script_deck_with("REEF", script, .{ .player = "Hero" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();

    const frame = rt.capture();
    try testing.expect(rt.sync_verbset(frame) != null);
    try testing.expectEqual(@as(u8, 0), rt.active_custom_verb);

    // Click slot 1 ("GRAB") on the verb bar, then right-click wraps back to 0 and again to 1.
    const bar_y = renderer.bar_band_top(CANVAS_HEIGHT) + 10;
    try testing.expectEqual(BrowserActionTag.verb_changed, try rt.dispatch_event(.{ .kind = .pointer_down, .x = 114, .y = bar_y }));
    try testing.expectEqual(@as(u8, 1), rt.active_custom_verb);
    try testing.expectEqual(BrowserActionTag.verb_changed, try rt.dispatch_event(.{ .kind = .right_click }));
    try testing.expectEqual(@as(u8, 0), rt.active_custom_verb);
    try testing.expectEqual(BrowserActionTag.verb_changed, try rt.dispatch_event(.{ .kind = .right_click }));
    try testing.expectEqual(@as(u8, 1), rt.active_custom_verb);

    // Click Rope with Grab (`at range`): fires Grab(Hero, Rope) immediately without walking.
    const pt = renderer.prop_anchor(rt.window.art, frame.hotspots[0], CANVAS_WIDTH, CANVAS_HEIGHT);
    try testing.expectEqual(BrowserActionTag.cue_fired, try rt.dispatch_event(.{ .kind = .pointer_down, .x = pt.x, .y = pt.y }));
    const rope = rt.world.lookup_entity("Rope").?;
    const grabbed = rt.world.lookup_relation("Grabbed").?;
    try testing.expect(rt.world.has_fact(rope, grabbed, null));

    // Forgetting Verbs restores the stock 5-verb bar.
    _ = try rt.vm.fire_cue(&rt.program.?, "Restores", rt.player_entity, null, null);
    try rt.step_tick();
    try testing.expect(rt.sync_verbset(rt.capture()) == null);
}

test "P74-29 / P76-06: hiding a fading log boxes speech and holds the clock; a log that stays has no switch" {
    const testing = std.testing;
    const body = "scene: Quay\ncast: Hero, Rook\nmarks: Pier\nroutine Talk(Rook):\n  wait 2 ticks\n  say Rook: \"Tide's in.\"\n  wait 1 ticks\n  say Rook: \"Tide's out.\"\n";
    inline for (.{ "log: stays\n" ++ body, body }, 0..) |source, i| {
        const decks = [_]Deck{script_deck("QUAY", source)};
        const rt = try testing.allocator.create(WasmRuntime);
        defer testing.allocator.destroy(rt);
        rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
        defer rt.deinit();
        rt.bind();
        try testing.expectEqual(i == 1, rt.window.log_toggles());
        _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'l' });
        try testing.expectEqual(i == 1, rt.window.log_hidden);
        while (std.mem.indexOf(u8, rt.get_banner(), "Tide's in.") == null and rt.clock() < 8) try rt.step_tick();
        try testing.expectEqual(i == 1, rt.messages.pending());
        try testing.expectEqual(i == 1, rt.reading());
        if (i == 0) continue;
        // The box carries its speaker, as under `speech: click`.
        try testing.expectEqualStrings("Rook", rt.messages.front().?.speaker());
        _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = 13 });
        _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'L' });
        try testing.expect(rt.window.log_visible);
        while (std.mem.indexOf(u8, rt.get_banner(), "Tide's out.") == null and rt.clock() < 12) try rt.step_tick();
        try testing.expect(!rt.messages.pending());
    }
}

test "P76-06: a log with nothing said about it fades, but not once the game is over" {
    const testing = std.testing;
    const script = "scene: Quay\ncast: Hero\nprops: Bell\nmarks: Pier\nplayer Hero\non cue LooksAt(who, Bell):\n  narrate \"A brass bell.\"\non cue Takes(who, Bell):\n  game over \"It falls on you.\"\n";
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero", .command_bar = true })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();
    rt.set_animation_clock(0);
    try rt.submit_command("look at bell");
    rt.render_frame();
    try testing.expectEqual(@as(u8, 255), rt.window.log_opacity());
    rt.set_animation_clock(2000);
    rt.render_frame();
    try testing.expectEqual(@as(u8, 0), rt.window.log_opacity());
    // "look" typed before Enter: its L brings the log back, and a second one hides nothing (D-389).
    for ("ll") |ch| _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = ch });
    try testing.expect(!rt.window.log_hidden and rt.window.log_opacity() == 255);

    try rt.submit_command("take bell");
    try testing.expect(host_mod.game_over(&rt.world));
    rt.render_frame();
    rt.set_animation_clock(9000);
    rt.render_frame();
    try testing.expectEqual(@as(u8, 255), rt.window.log_opacity());
}

test "D-374: a verb set's LooksAt verb reads a prop's look line in the browser" {
    const testing = std.testing;
    const script =
        \\scene Reef:
        \\  cast: Hero
        \\  props: Rope
        \\  marks: Bottom
        \\  player Hero
        \\room Reef:
        \\  mark Bottom at 60 120
        \\  prop Rope at 220 110
        \\look Rope: "A frayed rope, green with weed."
        \\verbset Seated:
        \\  verb LooksAt: "LOOK" at range
        \\  verb Grab: "GRAB" at range
        \\remember Verbs(Seated)
    ;
    const decks = [_]Deck{script_deck_with("REEF", script, .{ .player = "Hero" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();

    const frame = rt.capture();
    try testing.expect(rt.sync_verbset(frame) != null);
    const pt = renderer.prop_anchor(rt.window.art, frame.hotspots[0], CANVAS_WIDTH, CANVAS_HEIGHT);
    try testing.expectEqual(BrowserActionTag.hotspot_inspected, try rt.dispatch_event(.{ .kind = .pointer_down, .x = pt.x, .y = pt.y }));
    try testing.expectEqualStrings("A frayed rope, green with weed.", rt.get_banner());

    // GRAB has no handler and no look line of its own: "Nothing happens."
    try testing.expectEqual(BrowserActionTag.verb_changed, try rt.dispatch_event(.{ .kind = .right_click }));
    try testing.expectEqual(BrowserActionTag.cue_fired, try rt.dispatch_event(.{ .kind = .pointer_down, .x = pt.x, .y = pt.y }));
    try testing.expectEqualStrings("Nothing happens.", rt.get_banner());
}

test "D-375: an unseen player is not drawn or hit, never walks from a click, and acts in place" {
    const testing = std.testing;
    const script =
        \\scene Reef:
        \\  cast: Hero
        \\  props: Rope
        \\  marks: Bottom, Ledge
        \\  player Hero unseen
        \\room Reef:
        \\  mark Bottom at 40 150
        \\  mark Ledge at 280 150
        \\  prop Rope at 280 110
        \\on cue Uses(Hero, Rope):
        \\  remember Grabbed(Rope)
    ;
    const decks = [_]Deck{script_deck_with("REEF", script, .{ .player = "Hero" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();

    const frame = rt.capture();
    try testing.expect(frame.player_unseen);
    try testing.expect(renderer.player_on_stage(frame) == null);
    // A click where the player stands hits no one.
    const hero = for (frame.entities[0..frame.entity_count], 0..) |e, i| {
        if (e.entity == rt.player_entity) break i;
    } else unreachable;
    const at = renderer.get_entity_screen_pos(hero, frame.entities[0..frame.entity_count], CANVAS_WIDTH, CANVAS_HEIGHT);
    try testing.expect(renderer.hit_test_actor_in(at.x, at.y, frame, CANVAS_WIDTH, CANVAS_HEIGHT, rt.window.art) == null);

    // WALK on the far mark starts no walk.
    var ledge = frame.waypoints[0];
    for (frame.waypoints[0..frame.waypoint_count]) |wp| if (wp.x > ledge.x) {
        ledge = wp;
    };
    const mark_at = renderer.world_to_screen(ledge.x, ledge.y, CANVAS_WIDTH, CANVAS_HEIGHT);
    _ = try rt.dispatch_event(.{ .kind = .pointer_down, .x = mark_at.x, .y = mark_at.y });
    try testing.expect(!rt.spatial.is_moving(rt.player_entity));

    // USE on the far prop fires at once, from where the player is.
    rt.active_verb = .use_with;
    const pt = renderer.prop_anchor(rt.window.art, frame.hotspots[0], CANVAS_WIDTH, CANVAS_HEIGHT);
    try testing.expectEqual(BrowserActionTag.cue_fired, try rt.dispatch_event(.{ .kind = .pointer_down, .x = pt.x, .y = pt.y }));
    try testing.expect(!rt.spatial.is_moving(rt.player_entity));
    try testing.expect(rt.world.has_fact(rt.world.lookup_entity("Rope").?, rt.world.lookup_relation("Grabbed").?, null));
}

test "P68-02 / D-320: HudHidden passes clicks through hidden verb bar and fires direct modal Uses" {
    const testing = std.testing;
    const script =
        \\scene Hall:
        \\  cast: Hero
        \\  marks: Door
        \\scene Terminal:
        \\  props: ExitBtn
        \\  marks: Desk
        \\  player Hero
        \\room Terminal:
        \\  mark Desk at 60 120
        \\  prop ExitBtn at 40 165
        \\remember HudHidden(Terminal)
        \\on cue Uses(Hero, ExitBtn):
        \\  remember Exited(Terminal)
        \\on cue Leave(Hero):
        \\  transition to scene Hall at Door
    ;
    const decks = [_]Deck{script_deck_with("TERM", script, .{ .player = "Hero" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();

    const terminal = rt.world.lookup_entity("Terminal").?;
    try rt.vm.transition_to_scene(terminal);
    const frame = rt.capture();
    try testing.expect(!rt.window.chrome_visible(frame));

    const pt = renderer.prop_anchor(rt.window.art, frame.hotspots[0], CANVAS_WIDTH, CANVAS_HEIGHT);
    try testing.expectEqual(BrowserActionTag.cue_fired, try rt.dispatch_event(.{ .kind = .pointer_down, .x = pt.x, .y = pt.y }));
    const exited = rt.world.lookup_relation("Exited").?;
    try testing.expect(rt.world.has_fact(terminal, exited, null));

    _ = try rt.vm.fire_cue(&rt.program.?, "Leave", rt.player_entity, null, null);
    try rt.step_tick();
    try testing.expect(rt.window.chrome_visible(rt.capture()));
}

test "P68-03 / D-321: browser runtime updates portraits from InParty and auto-switches when current leaves" {
    const testing = std.testing;
    const script =
        \\scene Street:
        \\  cast: Rosa, Joey
        \\  marks: Curb
        \\player Rosa
        \\on cue Join(Rosa):
        \\  remember InParty(Joey)
        \\on cue DropRosa(Rosa):
        \\  forget InParty(Rosa)
    ;
    const decks = [_]Deck{script_deck_with("STREET", script, .{ .player = "Rosa" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();

    const rosa = rt.world.lookup_entity("Rosa").?;
    const joey = rt.world.lookup_entity("Joey").?;
    try testing.expectEqual(@as(usize, 1), rt.capture().party_count);
    try testing.expect(!(try rt.switch_member(1)));

    _ = try rt.vm.fire_cue(&rt.program.?, "Join", rosa, null, null);
    try rt.step_tick();
    try testing.expectEqual(@as(usize, 2), rt.capture().party_count);
    try testing.expect(try rt.switch_member(1));
    try testing.expectEqual(joey, rt.player_entity);
    try testing.expect(try rt.switch_member(0));
    try testing.expectEqual(rosa, rt.player_entity);

    _ = try rt.vm.fire_cue(&rt.program.?, "DropRosa", rosa, null, null);
    try rt.step_tick();
    try testing.expectEqual(joey, rt.player_entity);
    try testing.expectEqual(@as(usize, 1), rt.capture().party_count);
}

test "P68-04 / D-322: USE on a Usable actor selects them as a tool and fires Uses(Player, Actor, Target)" {
    const testing = std.testing;
    const script =
        \\scene Office:
        \\  cast: Sam, Max
        \\  props: Door
        \\  marks: Curb, Rug
        \\  player Sam
        \\room Office:
        \\  mark Curb at 60 120
        \\  mark Rug at 200 120
        \\  prop Door at 64 110
        \\  walkway Curb to Rug
        \\remember Usable(Max)
        \\on cue TalksTo(Sam, Max):
        \\  remember Talked(Max)
        \\on cue Uses(Sam, Max, Door):
        \\  remember Opened(Door)
    ;
    const decks = [_]Deck{script_deck_with("OFFICE", script, .{ .player = "Sam" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();

    const max = rt.world.lookup_entity("Max").?;
    const door = rt.world.lookup_entity("Door").?;
    const office = rt.world.lookup_entity("Office").?;
    const rug = rt.spatial.graph.find_waypoint_in_room(office, "Rug").?;
    try testing.expect(try rt.spatial.transition_actor(max, office, rug));

    // Find Max and Door positions on screen.
    var frame = rt.capture();
    var max_idx: usize = 0;
    for (frame.entities[0..frame.entity_count], 0..) |e, i| {
        if (e.entity == max) max_idx = i;
    }
    const max_pt = renderer.get_entity_screen_pos(max_idx, frame.entities[0..frame.entity_count], CANVAS_WIDTH, CANVAS_HEIGHT);
    const door_pt = renderer.prop_anchor(rt.window.art, frame.hotspots[0], CANVAS_WIDTH, CANVAS_HEIGHT);

    // USE on Max selects Max as tool; clicking Max again cancels; selecting again then clicking Door fires Uses(Sam, Max, Door).
    rt.active_verb = .use_with;
    try testing.expectEqual(BrowserActionTag.item_selected, try rt.dispatch_event(.{ .kind = .pointer_down, .x = max_pt.x, .y = max_pt.y }));
    try testing.expectEqual(max, rt.selected_item);
    try testing.expectEqual(@as(?EntityId, max), rt.screen(rt.capture()).selected_tool_actor);

    try testing.expectEqual(BrowserActionTag.item_selected, try rt.dispatch_event(.{ .kind = .pointer_down, .x = max_pt.x, .y = max_pt.y }));
    try testing.expectEqual(EntityId.none, rt.selected_item);

    try testing.expectEqual(BrowserActionTag.item_selected, try rt.dispatch_event(.{ .kind = .pointer_down, .x = max_pt.x, .y = max_pt.y }));
    try testing.expectEqual(BrowserActionTag.cue_fired, try rt.dispatch_event(.{ .kind = .pointer_down, .x = door_pt.x, .y = door_pt.y }));
    try testing.expectEqual(EntityId.none, rt.selected_item);
    const opened = rt.world.lookup_relation("Opened").?;
    try testing.expect(rt.world.has_fact(door, opened, null));
}

test "P69-01: browser runtime supports 8-note C5 drafts via key 8 and panel click while 7-note decks keep 7 slots" {
    const testing = std.testing;
    const seven_script =
        \\scene Yard:
        \\  cast: Maren
        \\  props: Bell
        \\  marks: Porch
        \\draft Tune(C, D, E, C)
        \\on cue Weave(Maren, Tune, Bell):
        \\  say Maren: "Seven notes."
    ;
    const seven_decks = [_]Deck{script_deck_with("YARD", seven_script, .{ .player = "Maren" })};
    const rt7 = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt7);
    rt7.* = try WasmRuntime.init(testing.allocator, &seven_decks, 0);
    defer rt7.deinit();
    try testing.expectEqual(@as(u8, 7), rt7.capture().distaff.effective_slots());

    const eight_script =
        \\scene Belfry:
        \\  cast: Maren
        \\  props: Prism
        \\  marks: Bench
        \\room Belfry:
        \\  mark Bench at 60 120
        \\  prop Prism at 160 90
        \\relation Glowing(target)
        \\draft Ascend(C, E, G, C5) reverse Descend
        \\on cue Weave(Maren, Ascend, Prism):
        \\  remember Glowing(Prism)
    ;
    const eight_decks = [_]Deck{script_deck_with("BELFRY", eight_script, .{ .player = "Maren" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &eight_decks, 0);
    defer rt.deinit();
    rt.bind();

    const frame = rt.capture();
    try testing.expect(frame.distaff.enabled);
    try testing.expectEqual(@as(u8, 8), frame.distaff.reach);
    try testing.expectEqual(@as(u8, 8), frame.distaff.effective_slots());

    const prism = rt.world.lookup_entity("Prism").?;
    rt.distaff.target = prism;
    try testing.expectEqual(BrowserActionTag.note_played, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'c' }));
    try testing.expectEqual(BrowserActionTag.note_played, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'e' }));
    try testing.expectEqual(BrowserActionTag.note_played, try rt.dispatch_event(.{ .kind = .key_down, .key_code = 'g' }));
    // Click button 7 (C5) on the 8-slot panel to complete the phrase and weave Ascend.
    const panel = renderer.get_distaff_panel_rect(CANVAS_WIDTH, CANVAS_HEIGHT);
    const c5_btn = renderer.get_distaff_note_button_rect_for(7, 8, panel);
    try testing.expectEqual(BrowserActionTag.note_played, try rt.dispatch_event(.{
        .kind = .pointer_down,
        .x = c5_btn.x + @divTrunc(c5_btn.w, 2),
        .y = c5_btn.y + @divTrunc(c5_btn.h, 2),
    }));
    const glowing = rt.world.lookup_relation("Glowing").?;
    try testing.expect(rt.world.has_fact(prism, glowing, null));

    // Also verify pressing key '8' plays C5 directly into the phrase buffer.
    try testing.expectEqual(BrowserActionTag.note_played, try rt.dispatch_event(.{ .kind = .key_down, .key_code = '8' }));
    try testing.expectEqual(@as(u8, 1), rt.distaff.len);
    try testing.expectEqual(draft_mod.Note.C5, rt.distaff.played[0]);
}

test "P69-02 / D-328: DistaffMode hides clues in browser render and echo plays draft and literal motifs" {
    const testing = std.testing;
    const script =
        \\scene BellTower:
        \\  cast: Lyra
        \\  props: BronzeBell
        \\  marks: Nave
        \\  player Lyra
        \\room BellTower:
        \\  mark Nave at 80 120
        \\  prop BronzeBell at 120 120
        \\relation Distaff(actor)
        \\relation Reach(actor, number)
        \\remember Distaff(Lyra)
        \\remember Reach(Lyra, 8)
        \\remember DistaffMode(Standard)
        \\draft Chime(C, E, G, C5) reverse Quench
        \\on cue LooksAt(Lyra, BronzeBell):
        \\  echo Chime
        \\on cue Uses(Lyra, BronzeBell):
        \\  remember DistaffMode(Expert)
        \\  echo(D, F, A, B)
    ;
    const decks = [_]Deck{script_deck_with("EAR", script, .{ .player = "Lyra" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();

    // Standard mode reaches RenderDistaff, and render_frame draws cleanly.
    try testing.expectEqual(draft_mod.DistaffMode.standard, rt.capture().distaff.mode);
    rt.render_frame();

    const lyra = rt.world.lookup_entity("Lyra").?;
    const bell = rt.world.lookup_entity("BronzeBell").?;
    _ = try rt.vm.fire_cue(&rt.program.?, "LooksAt", lyra, bell, null);
    try rt.step_tick();

    var pcm: [64]i16 = undefined;
    rt.audio.render_samples(&pcm);
    try testing.expectEqual([4]u8{ 0, 2, 4, 7 }, rt.audio.synth.motif_notes);
    try testing.expectEqual(@as(u8, 1), rt.audio.synth.motif_pos);

    // Switching to Expert via cue and echoing literal notes updates HUD mode and audio motif.
    _ = try rt.vm.fire_cue(&rt.program.?, "Uses", lyra, bell, null);
    try rt.step_tick();
    try testing.expectEqual(draft_mod.DistaffMode.expert, rt.capture().distaff.mode);
    rt.render_frame();
    rt.audio.render_samples(&pcm);
    try testing.expectEqual([4]u8{ 1, 3, 5, 6 }, rt.audio.synth.motif_notes);
}

test "P69-03 / D-329: browser runtime resolves constrained random drafts, echoes them, and weaves resolved notes" {
    const testing = std.testing;
    const script =
        \\scene Nave:
        \\  cast: Maren
        \\  props: Prism, Organ
        \\  marks: Porch
        \\  player Maren
        \\room Nave:
        \\  mark Porch at 60 120
        \\  prop Prism at 120 120
        \\  prop Organ at 160 120
        \\relation Distaff(actor)
        \\relation Reach(actor, number)
        \\relation Glowing(target)
        \\remember Distaff(Maren)
        \\remember Reach(Maren, 8)
        \\draft Ascend random palindrome needs C5
        \\on cue LooksAt(Maren, Organ):
        \\  echo Ascend
        \\on cue Weave(Maren, Ascend, Prism):
        \\  remember Glowing(Prism)
    ;
    const decks = [_]Deck{script_deck_with("RAND", script, .{ .player = "Maren" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();

    try testing.expectEqual(@as(u8, 8), rt.capture().distaff.effective_slots());
    const ascend = rt.world.lookup_entity("Ascend").?;
    const resolved = rt.program.?.draft_notes_for(&rt.world, ascend).?;
    try testing.expect(draft_mod.is_palindrome(resolved));

    const maren = rt.world.lookup_entity("Maren").?;
    const organ = rt.world.lookup_entity("Organ").?;
    const prism = rt.world.lookup_entity("Prism").?;
    _ = try rt.vm.fire_cue(&rt.program.?, "LooksAt", maren, organ, null);
    try rt.step_tick();

    var pcm: [64]i16 = undefined;
    rt.audio.render_samples(&pcm);
    var expected_echo: [4]u8 = undefined;
    for (resolved, 0..) |n, i| expected_echo[i] = @intFromEnum(n);
    try testing.expectEqual(expected_echo, rt.audio.synth.motif_notes);

    rt.distaff.target = prism;
    const key_chars = "CDEFGAB8";
    for (resolved) |n| {
        try testing.expectEqual(BrowserActionTag.note_played, try rt.dispatch_event(.{ .kind = .key_down, .key_code = key_chars[@intFromEnum(n)] }));
    }
    try testing.expect(rt.world.has_fact(prism, rt.world.lookup_relation("Glowing").?, null));
}

test "P69-04 / D-330: browser runtime captures Portrait facts and renders dialogue close-up inset" {
    const testing = std.testing;
    const image_mod = @import("image.zig");
    const script =
        \\scene Cloister:
        \\  cast: Lyra, Elder
        \\  marks: Porch
        \\  player Lyra
        \\room Cloister:
        \\  mark Porch at 60 120
        \\  start Elder at Porch
        \\relation Greeted(who)
        \\remember Portrait(Elder, ElderFace)
        \\on cue TalksTo(Lyra, Elder):
        \\  say Elder: "Seek the four notes."
        \\  choice "Ask about the bell.":
        \\    remember Greeted(Elder)
    ;
    const decks = [_]Deck{script_deck_with("PORT", script, .{ .player = "Lyra" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();

    const teal = image_mod.Pixel{ .r = 20, .g = 180, .b = 170, .a = 255 };
    const amber = image_mod.Pixel{ .r = 230, .g = 140, .b = 40, .a = 255 };
    const px = [_]image_mod.Pixel{
        teal, teal,  teal,  teal,  teal,  teal,  teal,  teal,
        teal, amber, amber, amber, amber, amber, amber, teal,
        teal, amber, amber, amber, amber, amber, amber, teal,
        teal, amber, amber, amber, amber, amber, amber, teal,
        teal, amber, amber, amber, amber, amber, amber, teal,
        teal, amber, amber, amber, amber, amber, amber, teal,
        teal, amber, amber, amber, amber, amber, amber, teal,
        teal, teal,  teal,  teal,  teal,  teal,  teal,  teal,
    };
    const portrait_img = image_mod.Image{
        .name = "ElderFace",
        .width = 8,
        .height = 8,
        .frame_width = 8,
        .frame_height = 8,
        .pixels = &px,
    };
    const art = image_mod.Art{ .images = &.{portrait_img} };
    rt.window.set_art(&art);
    rt.bind();

    const lyra = rt.world.lookup_entity("Lyra").?;
    const elder = rt.world.lookup_entity("Elder").?;
    try rt.vm.set_dialogue_speaker(lyra, elder);
    _ = try rt.vm.fire_cue(&rt.program.?, "TalksTo", lyra, elder, null);
    try rt.step_tick();

    const frame = rt.capture();
    try testing.expectEqualStrings("ElderFace", display_mod.portrait_of(frame, elder).?);
    rt.render_frame();
    const dpanel = rt.window.dialogue_panel_for(&rt.window.active_balloon.?);
    try testing.expectEqual(renderer.DIALOGUE_PORTRAIT_PX, dpanel.layout.inset_w);
    const cv = rt.window.canvas.?;
    const px_mid = cv.get_pixel(dpanel.rect.x + 12 + @divTrunc(renderer.DIALOGUE_PORTRAIT_PX, 2), dpanel.rect.y + 12 + @divTrunc(renderer.DIALOGUE_PORTRAIT_PX, 2));
    try testing.expectEqual(@as(u8, amber.r), px_mid.r);
    try testing.expectEqual(@as(u8, amber.g), px_mid.g);

    // Clicking the choice text triggers option 0 cleanly.
    const click_x = dpanel.rect.x + dpanel.layout.text_x + 4;
    const click_y = dpanel.rect.y + dpanel.layout.choice_top[0] + 4;
    try testing.expectEqual(BrowserActionTag.dialogue_answered, try rt.dispatch_event(.{ .kind = .pointer_down, .x = click_x, .y = click_y }));
    try testing.expect(rt.world.has_fact(elder, rt.world.lookup_relation("Greeted").?, null));
}

test "D-332: speech: click boxes each line and holds the clock; timed closes the box on its own" {
    const testing = std.testing;
    const body =
        \\scene Quay:
        \\  cast: Hero, Pilot
        \\  marks: Steps
        \\
        \\routine Talk(Pilot):
        \\  say Pilot: "Mind the gap."
        \\  say Pilot: "Over the water."
    ;
    {
        const decks = [_]Deck{script_deck("QUAY", "speech: click\n" ++ body)};
        const rt = try testing.allocator.create(WasmRuntime);
        defer testing.allocator.destroy(rt);
        rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
        defer rt.deinit();
        try testing.expectEqual(compiler_mod.codegen.SpeechMode.click, rt.speech());
        while (!rt.messages.pending() and rt.clock() < 6) try rt.step_tick();
        try testing.expect(rt.messages.pending());
        try testing.expectEqualStrings("Mind the gap.", rt.messages.front().?.text());
        try testing.expect(std.mem.indexOf(u8, rt.get_banner(), "Over the water.") != null);
        // The page's timer does nothing while the player reads.
        try testing.expect(rt.reading());
        try testing.expect(!rt.timer_ticks());
        // A click shows the next line, and the last one released lets the clock run.
        while (rt.messages.pending()) _ = try rt.dispatch_event(.{ .kind = .key_down, .key_code = 13 });
        try testing.expect(!rt.reading() and rt.timer_ticks());
    }
    {
        const decks = [_]Deck{script_deck("QUAY", "speech: timed\n" ++ body)};
        const rt = try testing.allocator.create(WasmRuntime);
        defer testing.allocator.destroy(rt);
        rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
        defer rt.deinit();
        while (!rt.messages.pending() and rt.clock() < 6) try rt.step_tick();
        try testing.expect(rt.messages.pending());
        try testing.expect(!rt.reading());
        rt.window.animation_clock = 1000;
        rt.render_frame();
        try testing.expect(rt.messages.pending());
        // The box closes on its own, so it asks for no click (D-332).
        const w = rt.screen(rt.capture());
        try testing.expect(w.messages.timed);
        const panel = renderer.get_message_panel_inset(w.messages.front().?, w.messages.hint(), CANVAS_WIDTH, CANVAS_HEIGHT, false, 0);
        for (panel.layout.slice()) |row| try testing.expect(row.kind != .hint);
        rt.window.animation_clock = 1000 + talk_mod.frames_for("Mind the gap.".len);
        rt.render_frame();
        try testing.expectEqualStrings("Over the water.", rt.messages.front().?.text());
    }
    {
        // The default keeps the log alone, as before 1.10.
        const decks = [_]Deck{script_deck("QUAY", body)};
        const rt = try testing.allocator.create(WasmRuntime);
        defer testing.allocator.destroy(rt);
        rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
        defer rt.deinit();
        for (0..4) |_| try rt.step_tick();
        try testing.expect(!rt.messages.pending());
    }
}

test "D-352: speech: above draws each line over its speaker, and a speaker off the stage gets a box" {
    const testing = std.testing;
    const body =
        \\speech: above
        \\scene Quay:
        \\  cast: Hero, Pilot
        \\  marks: Steps
        \\
        \\routine Talk(Pilot):
        \\  say Pilot: "Mind the gap."
        \\  say Scene: "The tide turns."
    ;
    const decks = [_]Deck{script_deck("QUAY", body)};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    try testing.expectEqual(compiler_mod.codegen.SpeechMode.above, rt.speech());
    while (rt.window.balloons.count == 0 and rt.clock() < 6) try rt.step_tick();
    // The speaker's line is a balloon, not a box. Narration is the Scene's, who is not on the
    // stage, so it spills into a box when drawn.
    try testing.expectEqual(@as(usize, 2), rt.window.balloons.count);
    try testing.expectEqualStrings("Pilot", rt.window.balloons.items[0].who());
    try testing.expectEqualStrings("Mind the gap.", rt.window.balloons.items[0].text());
    try testing.expect(!rt.messages.pending());
    // A balloon neither holds the clock nor waits for a click.
    try testing.expect(!rt.reading());
    rt.window.animation_clock = 500;
    rt.render_frame();
    try testing.expect(!rt.window.balloons.items[0].boxed);
    try testing.expect(rt.window.balloons.items[1].boxed);
    try testing.expectEqualStrings("The tide turns.", rt.messages.front().?.text());
    // After its talk time and the linger, the balloon is gone.
    rt.window.animation_clock = 500 + talk_mod.frames_for("Mind the gap.".len) + balloons_mod.LINGER_FRAMES;
    rt.render_frame();
    try testing.expectEqual(@as(usize, 0), rt.window.balloons.count);

    // A line said by someone who is not on the stage opens a box instead of vanishing.
    _ = rt.window.say_above("Nobody", "Is anyone there?");
    rt.render_frame();
    try testing.expectEqual(@as(usize, 0), rt.window.spilled.count);
    var found = false;
    var k: usize = 0;
    while (k < rt.messages.count) : (k += 1) {
        if (std.mem.eql(u8, rt.messages.items[(rt.messages.head + k) % beats_mod.CAPACITY].text(), "Is anyone there?")) found = true;
    }
    try testing.expect(found);
}

test "D-333: a game starts with the player HUD; replies open boxes unless it uses speech: log" {
    const testing = std.testing;
    const body =
        \\scene Quay:
        \\  cast: Hero, Pilot
        \\  marks: Steps
        \\
        \\routine Wait(Hero):
        \\  wait 1 ticks
    ;
    {
        const decks = [_]Deck{script_deck("QUAY", "speech: click\n" ++ body)};
        const rt = try testing.allocator.create(WasmRuntime);
        defer testing.allocator.destroy(rt);
        rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
        defer rt.deinit();
        try testing.expect(!rt.window.dev_hud and !rt.window.log_visible);
        rt.set_banner("Nothing happens.");
        try testing.expectEqualStrings("Nothing happens.", rt.messages.front().?.text());
        _ = rt.messages.advance();
        rt.notice("Walking to Steps...");
        try testing.expect(!rt.messages.pending());
    }
    {
        const decks = [_]Deck{script_deck("QUAY", body)};
        const rt = try testing.allocator.create(WasmRuntime);
        defer testing.allocator.destroy(rt);
        rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
        defer rt.deinit();
        try testing.expect(!rt.window.dev_hud and rt.window.log_visible);
        rt.set_banner("Nothing happens.");
        try testing.expect(!rt.messages.pending());
    }
    {
        const decks = [_]Deck{script_deck_with("QUAY", "speech: click\n" ++ body, .{ .dev_hud = true })};
        const rt = try testing.allocator.create(WasmRuntime);
        defer testing.allocator.destroy(rt);
        rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
        defer rt.deinit();
        try testing.expect(rt.window.dev_hud and rt.window.log_visible);
    }
}

test "P74-14 / D-363: an outgrown moment is noticed once and pauses recording until a load or restart" {
    const testing = std.testing;
    const decks = [_]Deck{script_deck("QUAY", "scene Quay:\n  cast: Hero\n  marks: Steps\n\nroutine Wait(Hero):\n  wait 1 ticks\n")};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    _ = try rt.save_to(0);
    const kept = rt.snapshot_count;
    try testing.expect(kept > 0 and !rt.snapshot_overflowed);

    // Three long names outgrow one 128 KiB slot.
    const long = try testing.allocator.alloc(u8, 50_000);
    defer testing.allocator.free(long);
    for (0..3) |i| {
        @memset(long, 'A' + @as(u8, @intCast(i)));
        _ = try rt.world.intern_entity(long);
    }
    rt.record_snapshot();
    try testing.expect(rt.snapshot_overflowed);
    try testing.expectEqualStrings("This moment is too large to keep for rewinding.", rt.get_banner());
    try testing.expectEqual(kept, rt.snapshot_count);

    // The next moment is skipped without a second notice.
    rt.notice("Walking to Steps...");
    rt.record_snapshot();
    try testing.expectEqualStrings("Walking to Steps...", rt.get_banner());
    try testing.expectEqual(kept, rt.snapshot_count);

    // A load clears the pause, and the restored run records again.
    _ = try rt.restore_slot(0);
    try testing.expect(!rt.snapshot_overflowed);
    rt.record_snapshot();
    try testing.expect(!rt.snapshot_overflowed);
    try testing.expectEqual(@as(usize, 1), rt.snapshot_count);

    // So does a restart.
    for (0..3) |i| {
        @memset(long, 'a' + @as(u8, @intCast(i)));
        _ = try rt.world.intern_entity(long);
    }
    rt.record_snapshot();
    try testing.expect(rt.snapshot_overflowed);
    try rt.load_deck(0);
    try testing.expect(!rt.snapshot_overflowed);
    try testing.expectEqual(@as(usize, 1), rt.snapshot_count);
}

/// Writes a script shaped like T.R.S. as Phase 74's scoping measured it (2026-12-13): 196 events
/// of three choices each, about 160 KB of prose, three ranged stats, and 109 kept case files.
/// Every line is distinct, so each one interns its own name as the port's would (D-007).
fn trs_sized_script(gpa: std.mem.Allocator) ![]u8 {
    const words = [_][]const u8{ "the", "night", "shift", "ward", "nurse", "monitor", "alarm", "quiet", "family", "chart", "breath", "corridor", "doctor", "pager", "rain", "window", "coffee", "hands", "voice", "silence" };
    var out: std.Io.Writer.Allocating = .init(gpa);
    errdefer out.deinit();
    const w = &out.writer;
    try w.writeAll("speech: log\nprofile \"trs-measure\"\n\nscene Shiftroom:\n  cast: Player, Charge\n  marks: Desk\n\n");
    try w.writeAll("property Rep(who, value) from 0 to 100\nproperty Mask(who, value) from 0 to 100\nproperty Stress(who, value) from 0 to 100\nrelation Seen(event)\nkept relation CaseFile(slot)\n\n");
    // Each event is a block of the shift's routine; a `dialogue` run by `talk` compiles to the
    // same lines in place (D-206), so the measure holds for either form.
    try w.writeAll("remember Rep(Player, 50)\nremember Mask(Player, 50)\nremember Stress(Player, 10)\n\nroutine Shift(Player):\n  wait 1 ticks\n");
    for (1..197) |n| {
        for (0..2) |line| {
            try w.print("  say Charge: \"Event {d}, part {d}:", .{ n, line });
            var len: usize = 0;
            var k: usize = n * 7 + line;
            while (len < 180) : (k += 1) {
                const word = words[(k * 13 + n) % words.len];
                try w.print(" {s}", .{word});
                len += word.len + 1;
            }
            try w.writeAll(".\"\n");
        }
        for (0..3) |c| {
            try w.print("  choice \"Option {d} of event {d}: {s} the {s}.\":\n", .{ c + 1, n, words[(n + c) % words.len], words[(n * 3 + c) % words.len] });
            const stat = [_][]const u8{ "Rep", "Mask", "Stress" };
            try w.print("    raise {s}(Player) by {d}\n", .{ stat[c], (n + c) % 5 + 1 });
            try w.print("    lower {s}(Player) by {d}\n", .{ stat[(c + 1) % 3], (n * c) % 4 + 1 });
            try w.print("    remember Seen(Case{d})\n", .{n});
            if (n <= 109 and c == 0) try w.print("    remember CaseFile(Case{d})\n", .{n});
            try w.print("    say Charge: \"Outcome {d} of event {d}: the {s} and the {s} settle, and the {s} goes on.\"\n", .{ c + 1, n, words[(n + c * 5) % words.len], words[(n * 2 + c) % words.len], words[(n + 11) % words.len] });
        }
    }
    return out.toOwnedSlice();
}

test "P74-16 / P74-15: a T.R.S.-sized program fits the browser runtime's World arena, heap, and rewind slots" {
    const testing = std.testing;
    const source = try trs_sized_script(testing.allocator);
    defer testing.allocator.free(source);

    var built: std.Io.Writer.Allocating = .init(testing.allocator);
    defer built.deinit();
    {
        var world = try World.init(testing.allocator, 4 * 1024 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var compiled = try compiler_mod.compile_source(testing.allocator, &world, &spatial, source);
        defer compiled.deinit();
        try package_mod.save_package(testing.allocator, &built.writer, &compiled, &world, &spatial);
    }
    const Handed = struct {
        var bytes: []const u8 = &.{};
        fn load(rt: *WasmRuntime) anyerror!void {
            try rt.load_package_bytes(bytes);
        }
    };
    Handed.bytes = built.written();

    var capped = CappedAllocator{ .child = testing.allocator, .limit = 64 * 1024 * 1024 };
    const decks = [_]Deck{.{ .title = "TRS", .load = Handed.load }};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(capped.allocator(), &decks, 0);
    defer rt.deinit();

    // The browser borrows the frame and the rewinding slots from static memory; a test runtime
    // allocates both, so they come off the heap figure.
    const fixed: usize = (if (rt.owns_framebuffer) rt.framebuffer.len else 0) + (if (rt.owns_snapshots) @as(usize, @sizeOf(SnapshotStorage)) else 0);
    const arena_loaded = rt.world.fba.end_index;
    const overflowed_at_load = rt.snapshot_overflowed;
    var name_bytes: usize = 0;
    for (rt.world.entity_names.items) |name| name_bytes += name.len;
    const heap_loaded = capped.used - fixed;

    const moment = try testing.allocator.alloc(u8, 4 * 1024 * 1024);
    defer testing.allocator.free(moment);
    var moment_max: usize = 0;
    var full_max: usize = 0;
    var arena_max = arena_loaded;
    var heap_max = heap_loaded;
    var answered: usize = 0;
    var ticks: usize = 0;
    while (answered < 196 and ticks < 4000) : (ticks += 1) {
        if (dialogue_mod.view(rt.active_world()) != null) {
            try rt.answer(answered % 3);
            answered += 1;
        } else try rt.step_tick();
        var writer: std.Io.Writer = .fixed(moment);
        try rt.write_moment(&writer);
        moment_max = @max(moment_max, writer.end);
        var full: std.Io.Writer = .fixed(moment);
        try rt.world.save_state(&full);
        full_max = @max(full_max, full.end);
        arena_max = @max(arena_max, rt.world.fba.end_index);
        heap_max = @max(heap_max, capped.used - fixed);
    }
    // Measured 2026-12-16: the empty World takes 221,472 bytes (the preallocated fact rows), the
    // loaded program 654,453 of 1 MiB, and play adds about 2 KB; the heap holds 1.48 MB of
    // 16 MiB. A full World snapshot is 158,098 bytes, 149,549 of them the program's names; a
    // rewind moment leaves those out (P74-15, D-365) and is 5,211 bytes, so every slot fills.
    // The bounds leave room for the port to grow and fail if the runtime's own share does.
    try testing.expect(arena_max < 768 * 1024);
    try testing.expect(heap_max < 4 * 1024 * 1024);
    try testing.expect(!overflowed_at_load and !rt.snapshot_overflowed);
    try testing.expectEqual(MAX_WASM_SNAPSHOTS, rt.snapshot_count);
    try testing.expect(full_max > 128 * 1024 and moment_max < 32 * 1024);
    try testing.expectEqual(@as(usize, 196), answered);
}

test "P74-15 / D-365: a rewind moment leaves out the program's names, restores later ones, and refuses another build's" {
    const testing = std.testing;
    const decks = [_]Deck{script_deck("QUAY", "scene Quay:\n  cast: Hero, Pilot\n  marks: Steps\n\nroutine Wait(Hero):\n  wait 1 ticks\n")};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    const program_names: u32 = @intCast(rt.world.entity_names.items.len);
    try testing.expectEqual(program_names, rt.program_names);
    try testing.expectEqual(rt.world.names_checksum(program_names).?, rt.program_names_crc);

    // A name interned after load rides in the moment; the program's names do not.
    _ = try rt.world.intern_entity("#text:Mara");
    try rt.step_tick();
    const slot = (rt.snapshot_head + MAX_WASM_SNAPSHOTS - 1) % MAX_WASM_SNAPSHOTS;
    const moment = rt.snapshot_bufs[slot][0..rt.snapshot_lens[slot]];
    try testing.expect(std.mem.indexOf(u8, moment, "#text:Mara") != null);
    try testing.expect(std.mem.indexOf(u8, moment, "Pilot") == null);
    const at = rt.clock();

    // A later name goes when the rewind returns to the moment, and the program's stay.
    try rt.step_tick();
    try rt.step_tick();
    _ = try rt.world.intern_entity("#text:Later");
    rt.scrub_to_tick(at);
    try testing.expectEqual(at, rt.clock());
    try testing.expect(rt.world.lookup_entity("#text:Later") == null);
    try testing.expect(rt.world.lookup_entity("#text:Mara") != null);
    try testing.expect(rt.world.lookup_entity("Pilot") != null);

    // A moment whose checksum names other program names is refused before the World changes.
    try rt.step_tick();
    const tick = rt.clock();
    const facts = rt.world.fact_count();
    std.mem.writeInt(u32, rt.snapshot_bufs[slot][4..8], rt.program_names_crc ^ 1, .little);
    rt.scrub_to_tick(at);
    try testing.expectEqualStrings("That moment belongs to an older build.", rt.get_banner());
    try testing.expectEqual(tick, rt.clock());
    try testing.expectEqual(facts, rt.world.fact_count());
}

test "P74-15 / D-365: a branch world's moment leaves out the program's names and restores the branch" {
    const testing = std.testing;
    const script =
        \\scene Quay:
        \\  cast: Hero
        \\  props: Key
        \\  marks: Gate, Altar
        \\  player Hero
        \\branch Trial:
        \\  for Hero
        \\  keystone Key
        \\  converge at Quay Altar
        \\  lasts 50 ticks
        \\open branch Trial
    ;
    const decks = [_]Deck{script_deck_with("QUAY", script, .{ .player = "Hero" })};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    rt.bind();
    const hv = rt.hypervisor.?;
    try testing.expect(hv.branch_world != null);

    // A name the branch interns after load rides in the branch's part of the moment.
    _ = try hv.branch_world.?.intern_entity("#text:Echo");
    rt.record_snapshot();
    const slot = (rt.snapshot_head + MAX_WASM_SNAPSHOTS - 1) % MAX_WASM_SNAPSHOTS;
    const moment = rt.snapshot_bufs[slot][0..rt.snapshot_lens[slot]];
    try testing.expect(std.mem.indexOf(u8, moment, "#text:Echo") != null);
    try testing.expect(std.mem.indexOf(u8, moment, "Altar") == null);
    // Keep only that moment, so the scrub takes it.
    @memcpy(rt.snapshot_bufs[0][0..moment.len], moment);
    rt.snapshot_lens[0] = moment.len;
    rt.snapshot_ticks[0] = rt.clock();
    rt.snapshot_count = 1;
    rt.snapshot_head = 1;
    const at = rt.clock();

    try rt.step_tick();
    _ = try hv.branch_world.?.intern_entity("#text:Later");
    rt.scrub_to_tick(at);
    const branch = &hv.branch_world.?;
    try testing.expect(branch.lookup_entity("#text:Echo") != null);
    try testing.expect(branch.lookup_entity("#text:Later") == null);
    try testing.expect(branch.lookup_entity("Altar") != null);
}

test "P74-17 / D-366: the browser marks a cut choice and banner, and logs a dropped message" {
    const testing = std.testing;
    const choice_text = "Option " ++ @as([170]u8, @splat('c'));
    const decks = [_]Deck{script_deck("QUAY", "scene Quay:\n  cast: Hero, Pilot\n  marks: Steps\n\nroutine Ask(Hero):\n  wait 1 ticks\n  choice \"" ++ choice_text ++ "\":\n    say Pilot: \"Done.\"\n")};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    var ticks: usize = 0;
    while (dialogue_mod.view(rt.active_world()) == null and ticks < 5) : (ticks += 1) try rt.step_tick();
    const shown = rt.capture().dialogue.get_choice(0);
    try testing.expectEqual(text_limits.CHOICE_TEXT, shown.len);
    try testing.expect(std.mem.startsWith(u8, shown, "Option cc") and std.mem.endsWith(u8, shown, "..."));

    rt.notice(&@as([600]u8, @splat('b')));
    try testing.expectEqual(text_limits.LOG_LINE, rt.get_banner().len);
    try testing.expect(std.mem.endsWith(u8, rt.get_banner(), "..."));

    for (0..text_limits.MESSAGE_QUEUE) |_| rt.queue_message("Pilot", "Steady.");
    rt.queue_or_log("Pilot", "Touche.");
    try testing.expectEqual(@as(u32, 1), rt.messages.dropped);
    try testing.expectEqualStrings("Pilot: Touche.", rt.get_banner());
}

test "P74-18 / D-367: the browser frame and panel carry a script prompt's heading and body" {
    const testing = std.testing;
    const decks = [_]Deck{script_deck("QUAY", "scene Quay:\n  cast: Hero, Pilot\n  marks: Steps\n\nroutine Ask(Hero):\n  wait 1 ticks\n  prompt \"Night Shift\": \"Two calls wait. Which first?\"\n  choice \"The first.\":\n    say Pilot: \"Done.\"\n")};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    var ticks: usize = 0;
    while (dialogue_mod.view(rt.active_world()) == null and ticks < 5) : (ticks += 1) try rt.step_tick();
    const frame = rt.capture();
    try testing.expectEqualStrings("Night Shift", frame.dialogue.get_heading());
    try testing.expectEqualStrings("Two calls wait. Which first?", frame.dialogue.get_prompt());
    // Choosing closes the set, and the next set begun without a prompt shows none.
    _ = try rt.answer(0);
    try rt.step_tick();
    try testing.expect(dialogue_mod.view(rt.active_world()) == null);
}

test "P74-19 / D-368: the browser frame carries the scene's status line, filled from facts" {
    const testing = std.testing;
    const decks = [_]Deck{script_deck("QUAY", "status: \"GOLD {Gold(Hero)}\"\nscene Quay:\n  cast: Hero, Pilot\n  marks: Steps\n\nproperty Gold(who, value)\n\nroutine Go(Hero):\n  remember Gold(Hero, 4)\n")};
    const rt = try testing.allocator.create(WasmRuntime);
    defer testing.allocator.destroy(rt);
    rt.* = try WasmRuntime.init(testing.allocator, &decks, 0);
    defer rt.deinit();
    try rt.step_tick();
    try rt.step_tick();
    try testing.expectEqualStrings("GOLD 4", rt.capture().get_status());
}
