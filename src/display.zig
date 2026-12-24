const std = @import("std");
const world_mod = @import("world.zig");
const spatial_mod = @import("spatial.zig");
const vm_mod = @import("vm.zig");

pub const World = world_mod.World;
pub const EntityId = world_mod.EntityId;
pub const SpatialSystem = spatial_mod.SpatialSystem;
pub const WaypointId = spatial_mod.WaypointId;
pub const VM = vm_mod.VM;
pub const EmittedCue = vm_mod.EmittedCue;
const draft_mod = @import("draft.zig");
pub const DistaffInput = draft_mod.DistaffInput;
const command_mod = @import("command.zig");
const dialogue_mod = @import("dialogue.zig");
const ask_mod = @import("ask.zig");
const mml_mod = @import("mml.zig");
const music_clock_mod = @import("music_clock.zig");
const image_mod = @import("image.zig");
const facing_mod = @import("facing.zig");
const walk_area_mod = @import("walk_area.zig");
const camera_mod = @import("camera.zig");
const shake_mod = @import("shake.zig");
const height_mod = @import("height.zig");
const MotorAgent = spatial_mod.MotorAgent;
const reserved = @import("reserved.zig");
pub const WeaveOutcome = draft_mod.WeaveOutcome;

pub const font = @import("display/font.zig");
const text_limits = @import("text_limits.zig");
const status_mod = @import("status.zig");
pub const canvas = @import("display/canvas.zig");
pub const text_layout = @import("display/text_layout.zig");
/// Word-wrapped dialogue panel layout shared by the window and the browser (D-077).
pub const dialogue_panel = @import("display/dialogue_panel.zig");
pub const beats = @import("display/beats.zig");
/// Who is talking, timed by each line's length (P62-04, D-298).
pub const talk = @import("display/talk.zig");
/// Speech drawn over the speaker's head under `speech: above` (P72-04, D-352).
pub const balloons = @import("display/balloons.zig");
/// Palette blends and room fades as the window draws them (P62-05, D-299).
pub const effects = @import("display/effects.zig");
pub const TextLayoutResolver = text_layout.TextLayoutResolver;
pub const renderer = @import("display/renderer.zig");
/// The message band rule both golden tests apply to a drawn frame (D-124, D-127, P43-05).
pub const band = @import("display/band.zig");
/// The game menu both hosts share (P76-02, D-384).
pub const menu = @import("display/menu.zig");
pub const state_graph = @import("display/state_graph.zig");
pub const DisplayWindow = renderer.DisplayWindow;
pub const UserAction = renderer.UserAction;
pub const Theme = renderer.Theme;
pub const Canvas = canvas.Canvas;
pub const Color = canvas.Color;
pub const audio = @import("audio.zig");
pub const AudioBridge = audio.AudioBridge;
pub const SoundEffectKind = audio.SoundEffectKind;
pub const Sound = audio.Sound;
pub const Soundtrack = audio.Soundtrack;
pub const ChiptuneSynth = audio.ChiptuneSynth;

/// A lightweight, read-only representation of an entity for display peripherals (D-001, P5-01).
pub const RenderEntity = struct {
    entity: EntityId,
    name: [32]u8,
    name_len: u8,
    x: i32,
    y: i32,
    current_wp: WaypointId,
    is_moving: bool,
    /// How far the walker moves in a tick, in world units (D-312): the window glides a move no
    /// longer than this and snaps a longer one, such as `place`.
    speed: u32 = 0,
    /// How a person walks or stands (P46-03, D-281): toward the next mark on its path in eight
    /// directions and four, or, standing still, the way its `Faces` fact says. It picks a
    /// sprite's loop and nothing else.
    pose: image_mod.Pose = .{},
    /// True when `Usable(<entity>)` holds for actor-as-tool USE selection (P68-04, D-322).
    usable: bool = false,

    pub fn get_name(self: *const RenderEntity) []const u8 {
        return self.name[0..self.name_len];
    }
};

/// A read-only representation of a waypoint node for peripheral rendering (D-001, D-005, P6-02).
pub const RenderWaypoint = struct {
    id: WaypointId,
    room: EntityId,
    x: i32,
    y: i32,
    name: [32]u8,
    name_len: u8,

    pub fn get_name(self: *const RenderWaypoint) []const u8 {
        return self.name[0..self.name_len];
    }
};

/// A read-only representation of a corridor/edge between waypoints (D-001, D-005, P6-02).
pub const RenderEdge = struct {
    from: WaypointId,
    to: WaypointId,
};

/// A read-only representation of a scene hotspot / inspectable prop (P7-01, D-009).
pub const RenderHotspot = struct {
    entity: EntityId,
    room: EntityId,
    x: i32,
    y: i32,
    radius: u32,
    name: [32]u8,
    name_len: u8,
    examine_text: [128]u8,
    examine_len: u8,

    pub fn get_name(self: *const RenderHotspot) []const u8 {
        return self.name[0..self.name_len];
    }

    pub fn get_examine_text(self: *const RenderHotspot) []const u8 {
        return self.examine_text[0..self.examine_len];
    }
};

/// An external visual/audio cue emitted during a simulation tick (D-001).
pub const RenderCue = struct {
    cue_id: u16,
    args: [4]u32,
    arg_count: u8,
};

/// An inventory item held by the player (P7-03, D-007).
pub const RenderInventoryItem = struct {
    entity: EntityId,
    name: [32]u8,
    name_len: u8,

    pub fn get_name(self: *const RenderInventoryItem) []const u8 {
        return self.name[0..self.name_len];
    }
};

/// A party member in a multi-protagonist scenario (P21-01, D-025).
pub const MAX_PARTY_MEMBERS = 4;
/// `Looks` facts copied into each frame (P48-11); a scene with more draws the rest as sprites.
/// `Looks` and `Portrait` facts a frame carries (D-181, D-330).
pub const MAX_FRAME_LOOKS = 64;
pub const PORTRAIT_RELATION = "Portrait";
pub const MAX_FRAME_PORTRAITS = 32;

pub const RenderLook = struct {
    entity: EntityId,
    name: [64]u8 = undefined,
    len: u8 = 0,
};

pub const RenderPortrait = struct {
    entity: EntityId,
    speaker: [32]u8 = undefined,
    speaker_len: u8 = 0,
    name: [64]u8 = undefined,
    len: u8 = 0,

    pub fn get_speaker(self: *const RenderPortrait) []const u8 {
        return self.speaker[0..self.speaker_len];
    }

    pub fn get_name(self: *const RenderPortrait) []const u8 {
        return self.name[0..self.len];
    }
};

/// The look `entity` shows in `frame`, by name, or null (D-181).
pub fn look_of(frame: *const RenderFrame, entity: EntityId) ?[]const u8 {
    for (frame.looks[0..frame.look_count]) |*look| {
        if (look.entity == entity) return look.name[0..look.len];
    }
    return null;
}

/// The dialogue portrait `look` or `image` name for `entity`, or null (P69-04, D-330).
pub fn portrait_of(frame: *const RenderFrame, entity: EntityId) ?[]const u8 {
    for (frame.portraits[0..frame.portrait_count]) |*p| {
        if (p.entity == entity) return p.get_name();
    }
    return null;
}

/// The dialogue portrait `look` or `image` name for `speaker_name` (including off-screen speakers), or null.
pub fn portrait_named(frame: *const RenderFrame, speaker_name: []const u8) ?[]const u8 {
    if (speaker_name.len == 0) return null;
    for (frame.portraits[0..frame.portrait_count]) |*p| {
        if (std.mem.eql(u8, p.get_speaker(), speaker_name)) return p.get_name();
    }
    return null;
}

/// Fills `out` with the World's `Portrait(Speaker, Art)` facts when owned by the engine (D-180, D-330).
pub fn capture_portraits(world: *const World, out: []RenderPortrait) usize {
    if (!reserved.engine_may_use(world, PORTRAIT_RELATION)) return 0;
    const relation = world.lookup_relation(PORTRAIT_RELATION) orelse return 0;
    var count: usize = 0;
    const slice = world.facts.slice();
    for (0..world.facts.len) |i| {
        if (count == out.len) break;
        if (slice.items(.relation)[i] != relation) continue;
        const art_name = world.get_entity_name(EntityId.from_int(slice.items(.object_or_value)[i])) orelse continue;
        if (art_name.len > out[count].name.len) continue;
        const speaker_id = slice.items(.subject)[i];
        const sp_name = world.get_entity_name(speaker_id) orelse "";
        out[count] = .{ .entity = speaker_id };
        const slen = @min(sp_name.len, out[count].speaker.len);
        if (slen > 0) @memcpy(out[count].speaker[0..slen], sp_name[0..slen]);
        out[count].speaker_len = @intCast(slen);
        @memcpy(out[count].name[0..art_name.len], art_name);
        out[count].len = @intCast(art_name.len);
        count += 1;
    }
    return count;
}

/// Fills `out` with the World's `Looks(Thing, Look)` facts (D-181). Returns the count.
pub fn capture_looks(world: *const World, out: []RenderLook) usize {
    const relation = world.lookup_relation("Looks") orelse return 0;
    var count: usize = 0;
    const slice = world.facts.slice();
    for (0..world.facts.len) |i| {
        if (count == out.len) break;
        if (slice.items(.relation)[i] != relation) continue;
        const name = world.get_entity_name(EntityId.from_int(slice.items(.object_or_value)[i])) orelse continue;
        if (name.len > out[count].name.len) continue;
        out[count] = .{ .entity = slice.items(.subject)[i] };
        @memcpy(out[count].name[0..name.len], name);
        out[count].len = @intCast(name.len);
        count += 1;
    }
    return count;
}

/// The most `Raised` or `Lowered` things a frame carries (D-309).
pub const MAX_FRAME_HEIGHTS = 32;

/// One thing a fact draws above or below the floor, in art pixels (D-309).
pub const RenderHeight = struct { entity: EntityId, height: i16 };

/// The height a fact gives `entity` in `frame`, in art pixels, or null when no fact says (D-309).
pub fn height_of(frame: *const RenderFrame, entity: EntityId) ?i16 {
    for (frame.heights[0..frame.height_count]) |h| if (h.entity == entity) return h.height;
    return null;
}

/// Fills `out` with each thing a `Raised` or `Lowered` fact lifts or sinks (D-309), once each,
/// in fact order. Returns the count.
pub fn capture_heights(world: *const World, out: []RenderHeight) usize {
    const up = world.lookup_relation(height_mod.RAISED_RELATION);
    const down = world.lookup_relation(height_mod.LOWERED_RELATION);
    if (up == null and down == null) return 0;
    var count: usize = 0;
    const slice = world.facts.slice();
    for (0..world.facts.len) |i| {
        if (count == out.len) break;
        const rel = slice.items(.relation)[i];
        if (!(up != null and rel == up.?) and !(down != null and rel == down.?)) continue;
        const subject = slice.items(.subject)[i];
        const seen = for (out[0..count]) |h| {
            if (h.entity == subject) break true;
        } else false;
        if (seen) continue;
        const height = height_mod.fact_height(world, subject) orelse continue;
        out[count] = .{ .entity = subject, .height = height };
        count += 1;
    }
    return count;
}

/// The most shut walk areas a frame carries (D-297).
pub const MAX_SHUT_AREAS = 16;

/// The most `say` lines a frame carries for talk loops (D-298); further lines in one tick
/// start no talking.
pub const MAX_TALKERS = 8;
/// The cue `say` fires, as `host.SAY_CUE_ID` names it (D-009).
const SAY_CUE_ID = @import("host.zig").SAY_CUE_ID;

/// The `say` lines of the VM's latest tick, by speaker and length in bytes (D-298).
pub fn capture_talkers(world: *const World, vm: *const VM, out: []talk.Talker) usize {
    var n: usize = 0;
    for (vm.emitted_cues.items) |cue| {
        if (n == out.len) break;
        if (cue.cue_id != SAY_CUE_ID or cue.arg_count < 2) continue;
        const text = world.get_entity_name(EntityId.from_int(cue.args[1])) orelse "";
        out[n] = .{ .entity = EntityId.from_int(cue.args[0]), .len = @intCast(@min(text.len, std.math.maxInt(u16))) };
        n += 1;
    }
    return n;
}

/// The entities `AreaShut` facts name (D-297), into `out`; the count filled.
pub fn capture_shut_areas(world: *const World, out: []EntityId) usize {
    const relation = world.lookup_relation(walk_area_mod.AREA_SHUT_RELATION) orelse return 0;
    var count: usize = 0;
    const slice = world.facts.slice();
    for (0..world.facts.len) |i| {
        if (count == out.len) break;
        if (slice.items(.relation)[i] != relation) continue;
        out[count] = slice.items(.subject)[i];
        count += 1;
    }
    return count;
}

/// The most shades and second palettes a frame carries as on (D-299).
pub const MAX_SHADED = 64;
pub const MAX_PALETTES_ON = 16;
/// The most active `Verbs(<Name>)` facts a frame carries (P68-01, D-319).
pub const MAX_VERBS_ON = 8;

/// The subjects of every fact of the relation named `relation_name`, into `out`; the count.
pub fn capture_subjects(world: *const World, relation_name: []const u8, out: []EntityId) usize {
    const relation = world.lookup_relation(relation_name) orelse return 0;
    var count: usize = 0;
    const slice = world.facts.slice();
    for (0..world.facts.len) |i| {
        if (count == out.len) break;
        if (slice.items(.relation)[i] != relation) continue;
        out[count] = slice.items(.subject)[i];
        count += 1;
    }
    return count;
}

/// Facts copied into each frame for the inspectors (D-058; was 32).
pub const MAX_DEBUG_FACTS = 128;

/// Relations the engine itself fills with numbers, never entity ids, whatever the number
/// happens to equal (D-058).
const VALUE_RELATIONS = [_][]const u8{
    "CellFlammable",  "CellLiquid",          "CellBlocking",         "CellBurning",
    "CellSmoke",      "Volume",              "#DialogueOpen",         "#DialogueFiber",
    "#DialogueEnd",    "#DialogueRevision",    "#DialogueBody",         "#DialogueAction",
    "#DialogueChosen", "#DialogueBranchCount", "#DialogueBranchActive",
};

/// Copies the World's facts for the inspectors (P9-01, D-011, D-058): live facts first, then the
/// ones that expired this tick, up to `out.len`. Returns the count. The browser runtime calls this
/// too, so both inspectors read the same capture (P30-04, D-070).
/// The story's facts come first and the engine's `#` bookkeeping after (D-180), so a full
/// capture drops bookkeeping before story, and `story_fact_count` finds where the story ends.
pub fn capture_debug_facts(world: *const World, out: []RenderDebugFact) usize {
    var count: usize = 0;
    const slice = world.facts.slice();
    for ([_]bool{ false, true }) |engine| {
        for (0..world.facts.len) |fi| {
            if (count == out.len) break;
            if (is_engine_relation(world, slice.items(.relation)[fi]) != engine) continue;
            out[count] = debug_fact(world, slice.get(fi), false);
            count += 1;
        }
        for (world.get_recently_expired()) |fact| {
            if (count == out.len) break;
            if (is_engine_relation(world, fact.relation) != engine) continue;
            out[count] = debug_fact(world, fact, true);
            count += 1;
        }
    }
    return count;
}

/// Engine bookkeeping is named with a leading `#`, which no script identifier can spell (D-180).
pub fn is_engine_relation(world: *const World, relation: world_mod.RelationKind) bool {
    const meta = world.get_relation_meta(relation) orelse return false;
    return meta.name.len > 0 and meta.name[0] == '#';
}

/// How many of a capture's facts are the story's: the ones before the first `#` relation.
pub fn story_fact_count(facts: []const RenderDebugFact) usize {
    for (facts, 0..) |f, i| {
        if (f.relation_len > 0 and f.relation_name[0] == '#') return i;
    }
    return facts.len;
}

fn debug_fact(world: *const World, fact: world_mod.Fact, expired: bool) RenderDebugFact {
    var df = RenderDebugFact{
        .subject_name = undefined,
        .subject_len = 0,
        .relation_name = undefined,
        .relation_len = 0,
        .object_name = undefined,
        .object_len = 0,
        .expires_at_tick = fact.expires_at_tick,
        .subject = fact.subject,
        .object_raw = fact.object_or_value,
        .recently_expired = expired,
    };
    if (world.get_entity_name(fact.subject)) |sn| {
        const len = @min(sn.len, df.subject_name.len);
        @memcpy(df.subject_name[0..len], sn[0..len]);
        df.subject_len = @intCast(len);
    }
    var value_relation = false;
    if (world.get_relation_meta(fact.relation)) |rm| {
        const len = @min(rm.name.len, df.relation_name.len);
        @memcpy(df.relation_name[0..len], rm.name[0..len]);
        df.relation_len = @intCast(len);
        if (rm.object_kind == .number) value_relation = true;
        for (VALUE_RELATIONS) |v| if (std.mem.eql(u8, v, rm.name)) {
            value_relation = true;
        };
    }
    // A bounded relation holds a signed value (D-144), never an entity, so the inspector lists
    // it as a number: `Justice 8`, `Mercy -3`.
    const bound = world.value_bound(fact.relation);
    const bounded = bound != null;
    if (bounded) value_relation = true;
    const object_name = if (value_relation or fact.object_or_value == 0) null else world.get_entity_name(EntityId.from_int(fact.object_or_value));
    if (object_name) |on| {
        const len = @min(on.len, df.object_name.len);
        @memcpy(df.object_name[0..len], on[0..len]);
        df.object_len = @intCast(len);
        df.object_is_entity = true;
    } else {
        var num_buf: [16]u8 = undefined;
        const formatted = if (bound != null and bound.?.signed())
            std.fmt.bufPrint(&num_buf, "{d}", .{@as(i32, @bitCast(fact.object_or_value))}) catch "?"
        else
            std.fmt.bufPrint(&num_buf, "{d}", .{fact.object_or_value}) catch "?";
        const len = @min(formatted.len, df.object_name.len);
        @memcpy(df.object_name[0..len], formatted[0..len]);
        df.object_len = @intCast(len);
    }
    return df;
}
pub const RenderPartyMember = struct {
    entity: EntityId,
    name: [32]u8 = undefined,
    name_len: u8 = 0,
    is_active: bool = false,

    pub fn get_name(self: *const RenderPartyMember) []const u8 {
        return self.name[0..self.name_len];
    }
};

/// Debug information for an active relational fact (P9-01, D-011).
pub const RenderDebugFact = struct {
    subject_name: [24]u8,
    subject_len: u8,
    relation_name: [24]u8,
    relation_len: u8,
    object_name: [24]u8,
    object_len: u8,
    expires_at_tick: u64,
    /// State inspector fields (P27-01, D-058).
    subject: EntityId = .none,
    object_raw: u32 = 0,
    /// The object names an entity, so the inspector draws the fact as an edge.
    object_is_entity: bool = false,
    /// Copied from `World.recently_expired`: gone this tick, drawn grey.
    recently_expired: bool = false,

    pub fn get_subject(self: *const RenderDebugFact) []const u8 {
        return self.subject_name[0..self.subject_len];
    }
    pub fn get_relation(self: *const RenderDebugFact) []const u8 {
        return self.relation_name[0..self.relation_len];
    }
    pub fn get_object(self: *const RenderDebugFact) []const u8 {
        return self.object_name[0..self.object_len];
    }
};

/// Debug information for an active fiber and its call/interrupt stack (P9-01, D-011).
pub const RenderDebugFiber = struct {
    id: u32,
    owner_name: [24]u8,
    owner_len: u8,
    pc: usize,
    sp: usize,
    interrupt_depth: usize,
    priority: u16,
    state_name: [24]u8,
    state_len: u8,

    pub fn get_owner(self: *const RenderDebugFiber) []const u8 {
        return self.owner_name[0..self.owner_len];
    }
    pub fn get_state(self: *const RenderDebugFiber) []const u8 {
        return self.state_name[0..self.state_len];
    }
};

/// Pre-cognitive Fourth-Dimensional vector conduit render slice (P31-02, D-027).
pub const RenderVectorConduit = struct {
    entity: EntityId = EntityId.from_int(0),
    points_x: [16]i32 = @as([16]i32, @splat(0)),
    points_y: [16]i32 = @as([16]i32, @splat(0)),
    point_count: usize = 0,
    terminal_wp: WaypointId = 0,
    color_r: u8 = 100,
    color_g: u8 = 200,
    color_b: u8 = 255,
    alpha: u8 = 160,
};

/// Distaff staff HUD snapshot (P22-02, D-029). Copied by value from the host's `DistaffInput`
/// so the renderer never reads input state the host is mutating. Zeroed frames are disabled.
pub const RenderDistaff = struct {
    enabled: bool = false,
    mode: draft_mod.DistaffMode = .practice,
    played: [draft_mod.DRAFT_LEN]u8 = @as([draft_mod.DRAFT_LEN]u8, @splat(0)),
    played_len: u8 = 0,
    reach: u8 = 0,
    slots: u8 = draft_mod.BASE_NOTES,
    outcome: WeaveOutcome = .none,
    target_name: [24]u8 = @as([24]u8, @splat(0)),
    target_len: u8 = 0,

    pub fn effective_slots(self: *const RenderDistaff) u8 {
        return if (self.slots >= draft_mod.MAX_NOTES or self.reach >= draft_mod.MAX_NOTES) draft_mod.MAX_NOTES else draft_mod.BASE_NOTES;
    }

    pub fn get_played(self: *const RenderDistaff) []const u8 {
        return self.played[0..self.played_len];
    }

    pub fn get_target(self: *const RenderDistaff) []const u8 {
        return self.target_name[0..self.target_len];
    }
};

/// One source-order branch of the open dialogue, including rejected choices (P27-02, D-058).
pub const RenderDialogueBranch = struct {
    active: bool = false,
    text: [80]u8 = undefined,
    text_len: u8 = 0,
    failure: [96]u8 = undefined,
    failure_len: u8 = 0,

    pub fn get_text(self: *const RenderDialogueBranch) []const u8 {
        return self.text[0..self.text_len];
    }

    pub fn get_failure(self: *const RenderDialogueBranch) []const u8 {
        return self.failure[0..self.failure_len];
    }
};

/// A read-only snapshot of the open dialogue set (P32-30, D-046). The engine owns the facts;
/// the host renders this channel. `revision` changes when a new set opens.
pub const RenderDialogue = struct {
    active: bool = false,
    revision: u32 = 0,
    speaker: EntityId = EntityId.from_int(0),
    x: i32 = 0,
    y: i32 = 0,
    speaker_name: [32]u8 = undefined,
    speaker_name_len: u8 = 0,
    prompt: [text_limits.PROMPT_TEXT]u8 = undefined,
    /// u16: a prompt holds up to 480 bytes (P74-18, D-367).
    prompt_len: u16 = 0,
    /// A script prompt's heading (P74-18, D-367); empty when none.
    heading: [text_limits.PROMPT_HEADING]u8 = undefined,
    heading_len: u8 = 0,
    /// Room for a long reply; the panel wraps it (D-077), and a longer one ends in "..." (D-366).
    choices: [dialogue_mod.MAX_CHOICES][text_limits.CHOICE_TEXT]u8 = undefined,
    choice_lens: [dialogue_mod.MAX_CHOICES]u8 = @as([dialogue_mod.MAX_CHOICES]u8, @splat(0)),
    choice_count: u8 = 0,
    /// Source-order active and pruned branches for the paused inspector (P27-02, D-058).
    branches: [dialogue_mod.MAX_CHOICES]RenderDialogueBranch = @as([dialogue_mod.MAX_CHOICES]RenderDialogueBranch, @splat(.{})),
    branch_count: u8 = 0,

    pub fn get_speaker_name(self: *const RenderDialogue) []const u8 {
        return self.speaker_name[0..self.speaker_name_len];
    }

    pub fn get_prompt(self: *const RenderDialogue) []const u8 {
        return self.prompt[0..self.prompt_len];
    }

    pub fn get_heading(self: *const RenderDialogue) []const u8 {
        return self.heading[0..self.heading_len];
    }

    pub fn get_choice(self: *const RenderDialogue, index: usize) []const u8 {
        if (index >= self.choice_count) return "";
        return self.choices[index][0..self.choice_lens[index]];
    }
};

/// A double-buffered render state slice captured at a discrete simulation tick (D-001, P5-01, P6-02).
pub const RenderFrame = struct {
    tick: u64,
    entities: [64]RenderEntity,
    entity_count: usize,
    waypoints: [32]RenderWaypoint,
    waypoint_count: usize,
    edges: [64]RenderEdge,
    edge_count: usize,
    hotspots: [16]RenderHotspot,
    hotspot_count: usize,
    inventory: [8]RenderInventoryItem,
    inventory_count: usize,
    cues: [16]RenderCue,
    cue_count: usize,
    fact_count: usize,
    /// Profile entries from another build, kept unread (P74-09, D-360), and whether the profile
    /// is not being written (damaged, newer, over its caps, or a failed write).
    profile_unknown: u32 = 0,
    profile_unsaved: bool = false,
    /// The current scene's status line, formatted from facts (P74-19, D-368); empty when the
    /// scene shows none. Drawn in the HUD band while the developer HUD is off.
    status: [text_limits.STATUS_TEXT]u8 = undefined,
    status_len: u16 = 0,
    /// The open `ask`'s prompt (P74-10, D-362), which the command bar shows while the ask is
    /// open; empty when none is. Cut to the buffer; the narrated line carries it whole.
    ask_prompt: [text_limits.ASK_PROMPT]u8 = undefined,
    ask_prompt_len: usize = 0,
    vector_conduits: [4]RenderVectorConduit = @as([4]RenderVectorConduit, @splat(.{})),
    vector_conduit_count: usize = 0,
    // Multi-character party coordination state (P21-01, D-025)
    party: [MAX_PARTY_MEMBERS]RenderPartyMember = @as([MAX_PARTY_MEMBERS]RenderPartyMember, @splat(.{ .entity = EntityId.from_int(0) })),
    party_count: usize = 0,
    active_party_index: usize = 0,
    /// The character the player controls, when the host names one (D-092): the window walks it
    /// to what the player acts on before handing the action to the host.
    player: ?EntityId = null,
    /// `player <Name> unseen` (D-375): the window never draws `player`, never hits it, and
    /// never walks it, so `player_on_stage` answers null and every action happens at once.
    player_unseen: bool = false,
    // Distaff staff HUD for musical drafts (P22-02, D-029)
    distaff: RenderDistaff = .{},
    // Executable dialogue channel (P32-30, D-046)
    dialogue: RenderDialogue = .{},
    debug_facts: [MAX_DEBUG_FACTS]RenderDebugFact,
    debug_fact_count: usize,
    /// Each thing's `Looks` fact this frame (P48-11, D-181), so the renderer draws the look a
    /// script picked; a thing with none shows its sprite.
    looks: [MAX_FRAME_LOOKS]RenderLook = undefined,
    look_count: usize = 0,
    /// Speaker close-up `Portrait` facts this frame (P69-04, D-330).
    portraits: [MAX_FRAME_PORTRAITS]RenderPortrait = undefined,
    portrait_count: usize = 0,
    /// Things a `Raised` or `Lowered` fact draws off the floor (D-309).
    heights: [MAX_FRAME_HEIGHTS]RenderHeight = undefined,
    height_count: usize = 0,
    debug_fibers: [8]RenderDebugFiber,
    debug_fiber_count: usize,
    current_scene: [32]u8 = undefined,
    current_scene_len: u8 = 0,
    /// The captured room itself, so declared art finds its backdrop by entity rather than by a
    /// name the 32-byte label may cut (P46-03).
    scene_entity: EntityId = .none,
    /// The walk areas `AreaShut` facts shut (P62-03, D-297), by name, so a click never walks
    /// into one; at most `MAX_SHUT_AREAS`.
    shut_areas: [MAX_SHUT_AREAS]EntityId = undefined,
    shut_area_count: u8 = 0,
    /// The camera's left edge over a wide room, in art pixels (D-308); 0 in a room one
    /// screen wide. The display eases toward it between ticks.
    camera_x: u32 = 0,
    /// The screen shake under way (P64-04, D-310): ticks left and strength.
    shake: shake_mod.State = .{},
    /// This tick's `say` lines, by speaker and length (P62-04, D-298), so the window can start
    /// each speaker's talk loop; at most `MAX_TALKERS`.
    talkers: [MAX_TALKERS]talk.Talker = undefined,
    talker_count: u8 = 0,
    /// The shades `Shaded` facts turn on and the palettes `Palette` facts pick (P62-05, D-299),
    /// by name; the window turns them into the frame's colours.
    shaded: [MAX_SHADED]EntityId = undefined,
    shaded_count: u8 = 0,
    palettes_on: [MAX_PALETTES_ON]EntityId = undefined,
    palettes_on_count: u8 = 0,
    /// Active `Verbs(<Name>)` subjects for custom stage verb sets (P68-01, D-319).
    verbs_on: [MAX_VERBS_ON]EntityId = undefined,
    verbs_on_count: u8 = 0,
    /// True when `HudHidden(<active_scene>)` holds (P68-02, D-320).
    hud_hidden: bool = false,
    /// The script score that should play (P28-03, D-062): the `play score` override, else the
    /// current scene's `SceneScore`; empty when neither names one.
    current_score: [32]u8 = undefined,
    current_score_len: u8 = 0,
    /// The score the world's music clock sounds, which `music_clock`, `music_armed`, and
    /// `music_layers` describe; it differs from `current_score` while a change waits for a mark
    /// (P63-05, D-304).
    music_score: [32]u8 = undefined,
    music_score_len: u8 = 0,
    /// The world's music position for that score, when it has marks (P63-02, D-300).
    music_clock: ?music_clock_mod.Position = null,
    /// Which of its jumps are armed (P63-03, D-302); in a turn game the only music state.
    music_armed: u32 = 0,
    /// The score's layers as `music_clock.layer_bits` reads them (P63-04, D-303).
    music_layers: ?u8 = null,
    /// The score's fades (P63-06, D-305), as `fade_report` reads them.
    music_fades: ?audio.FadeReport = null,
    max_history_tick: u64,
    /// The host's own status for its presentation (P32-03b, D-041): bytes the engine never
    /// reads, filled by the bridge's status hook and read back typed with `host_status`.
    host_status_bytes: [HOST_STATUS_BYTES]u8 align(8) = @as([HOST_STATUS_BYTES]u8, @splat(0)),

    /// The host status block as the host's own type. `T` must fit the block and must be valid
    /// when every byte is zero, which is how the block starts.
    pub fn host_status(self: *const RenderFrame, comptime T: type) *const T {
        comptime check_host_status(T);
        return @ptrCast(@alignCast(&self.host_status_bytes));
    }

    pub fn host_status_mut(self: *RenderFrame, comptime T: type) *T {
        comptime check_host_status(T);
        return @ptrCast(@alignCast(&self.host_status_bytes));
    }

    /// The open ask's prompt, or empty (P74-10, D-362).
    pub fn get_ask_prompt(self: *const RenderFrame) []const u8 {
        return self.ask_prompt[0..self.ask_prompt_len];
    }

    /// Whether an ask is open, so the command bar takes the next line as its answer.
    pub fn asking(self: *const RenderFrame) bool {
        return self.ask_prompt_len > 0;
    }

    pub fn get_status(self: *const RenderFrame) []const u8 {
        return self.status[0..self.status_len];
    }

    pub fn get_current_scene(self: *const RenderFrame) []const u8 {
        return self.current_scene[0..self.current_scene_len];
    }

    pub fn get_music_score(self: *const RenderFrame) []const u8 {
        return self.music_score[0..self.music_score_len];
    }

    pub fn get_current_score(self: *const RenderFrame) []const u8 {
        return self.current_score[0..self.current_score_len];
    }
};

/// The active `verbset` for `frame`: the first set in declaration order whose entity appears in
/// `frame.verbs_on`, or null when the stock 5-verb bar is active (P68-01, D-319).
pub fn active_verbset(verbsets: []const command_mod.VerbSetDecl, frame: *const RenderFrame) ?*const command_mod.VerbSetDecl {
    for (verbsets) |*vs| {
        for (frame.verbs_on[0..frame.verbs_on_count]) |on| {
            if (vs.entity == on) return vs;
        }
    }
    return null;
}

/// Size of `RenderFrame.host_status_bytes`.
pub const HOST_STATUS_BYTES: usize = 2048;

fn check_host_status(comptime T: type) void {
    if (@sizeOf(T) > HOST_STATUS_BYTES) @compileError("host status type is larger than HOST_STATUS_BYTES");
    if (@alignOf(T) > 8) @compileError("host status type needs more than 8-byte alignment");
}

/// Fills the host's status block from the world after the engine has captured a frame; the
/// frame's entities, scene, and other engine fields are already set. Must only read the world.
pub const StatusHook = *const fn (world: *const World, frame: *RenderFrame) void;

fn capture_distaff(world: *const World, maybe_input: ?*const DistaffInput) RenderDistaff {
    const input = maybe_input orelse return .{};
    var out = RenderDistaff{
        .enabled = true,
        .mode = draft_mod.distaff_mode_from(world),
        .played_len = input.len,
        .reach = input.reach,
        .slots = input.slot_count(),
        .outcome = input.outcome,
    };
    for (input.current(), 0..) |n, i| out.played[i] = @intFromEnum(n);
    if (input.target != .none) {
        if (world.get_entity_name(input.target)) |name| {
            const len = @min(name.len, out.target_name.len);
            @memcpy(out.target_name[0..len], name[0..len]);
            out.target_len = @intCast(len);
        }
    }
    return out;
}

/// Double-buffered display bridge separating simulation spine from peripheral consumers (D-001, P5-01).
/// Publishes the open dialogue set, if any, into the frame channel (P32-30, D-046). Reads only
/// World facts, so it is safe on a capture tick with no host involvement.
fn capture_dialogue(world: *const World, frame: *RenderFrame) void {
    frame.dialogue = .{};
    const open = dialogue_mod.view(world) orelse return;

    var speaker_name: []const u8 = world.get_entity_name(open.display_speaker) orelse "";
    var x: i32 = 0;
    var y: i32 = 0;
    for (frame.entities[0..frame.entity_count]) |entity| {
        if (entity.entity != open.display_speaker) continue;
        speaker_name = entity.get_name();
        x = entity.x;
        y = entity.y;
        break;
    }

    var out = &frame.dialogue;
    out.active = true;
    out.revision = open.revision;
    out.speaker = open.display_speaker;
    out.x = x;
    out.y = y;

    const nlen = @min(speaker_name.len, out.speaker_name.len);
    @memcpy(out.speaker_name[0..nlen], speaker_name[0..nlen]);
    out.speaker_name_len = @intCast(nlen);

    out.prompt_len = @intCast(text_limits.fit(&out.prompt, open.prompt).len);
    out.heading_len = @intCast(text_limits.fit(&out.heading, open.heading).len);

    for (0..open.count) |i| {
        out.choice_lens[i] = @intCast(text_limits.fit(&out.choices[i], open.text(i)).len);
    }
    out.choice_count = @intCast(open.count);

    for (0..open.branch_count) |i| {
        const branch = open.branch(i);
        out.branches[i].active = branch.active;
        const text_len = @min(branch.text.len, out.branches[i].text.len);
        @memcpy(out.branches[i].text[0..text_len], branch.text[0..text_len]);
        out.branches[i].text_len = @intCast(text_len);
        const failure_len = @min(branch.failure.len, out.branches[i].failure.len);
        @memcpy(out.branches[i].failure[0..failure_len], branch.failure[0..failure_len]);
        out.branches[i].failure_len = @intCast(failure_len);
    }
    out.branch_count = @intCast(open.branch_count);
}

/// Passes the frame's music position to the synthesizer (P63-02, D-300).
pub fn follow_music_clock(ab: *audio.AudioBridge, score_name: []const u8, clock: ?music_clock_mod.Position, armed: u32, layers: ?u8, fades: ?audio.FadeReport) void {
    const position: ?audio.ClockPosition = if (clock) |c| .{ .looping = c.looping, .tick = c.tick, .tempo = c.tempo } else null;
    ab.follow_music_clock(score_name, position, armed, layers, fades);
}

/// The world's fades for the score sounding (P63-06, D-305); null while nothing is faded and no
/// fade line holds, so a score without fades reports as before.
pub fn fade_report(world: *const World, sound: EntityId) ?audio.FadeReport {
    const fades = music_clock_mod.fades_of(world, sound) orelse return null;
    const lines = music_clock_mod.fade_lines(world, sound);
    const plain = music_clock_mod.default_fades();
    if (lines == 0 and std.meta.eql(fades, plain)) return null;
    var out = audio.FadeReport{ .at = undefined, .to = undefined, .step = undefined, .lines = lines };
    for (fades, 0..) |f, i| {
        out.at[i] = f.at;
        out.to[i] = f.to;
        out.step[i] = f.step;
    }
    return out;
}

/// The score a script wants now: the `PlayingScore` property of `Music` if set, else the
/// `SceneScore` of the current scene (P28-03, D-062). Null without script music.
pub fn current_score_entity(world: *const world_mod.World, scene: ?EntityId) ?EntityId {
    if (world.lookup_relation(mml_mod.PLAYING_RELATION)) |rel| {
        if (world.lookup_entity(mml_mod.MUSIC_ENTITY)) |music| {
            if (world.get_property(music, rel)) |raw| return EntityId.from_int(raw);
        }
    }
    const scene_id = scene orelse return null;
    const rel = world.lookup_relation(mml_mod.SCENE_RELATION) orelse return null;
    const fact = world.find_first(scene_id, rel, null) orelse return null;
    return EntityId.from_int(fact.object_or_value);
}

/// How an agent walks or stands (P46-03, D-281): walking, toward the next mark on its path in
/// eight directions, with the 1.0 four-way direction (the larger world-axis distance,
/// horizontal on a tie) as the fallback; standing, the way its `Faces` fact says.
fn pose_of(world: *const World, spatial: *const SpatialSystem, agent: *const MotorAgent) image_mod.Pose {
    // A walk area with a facing (stairs, a ladder) shows its way's loop whatever the heading
    // (P62-03, D-297); a diagonal falls back to its left or right half.
    if (facing_mod.heading(spatial, agent) != null) if (spatial.area_facing(agent)) |dir| return .{ .walk = dir, .walk4 = dir.horizontal() };
    if (facing_mod.heading(spatial, agent)) |walk| {
        const next = agent.next_point(&spatial.graph).?;
        return .{ .walk = walk, .walk4 = image_mod.Direction.four_way(next.x - agent.pos.x, next.y - agent.pos.y) };
    }
    return .{ .face = facing_mod.facing(world, agent.entity) };
}

pub const DisplayBridge = struct {
    front_buffer: RenderFrame,
    back_buffer: RenderFrame,
    audio_bridge: ?*audio.AudioBridge = null,
    status_hook: ?StatusHook = null,
    distaff: ?*const DistaffInput = null,
    active_player_character: ?EntityId = null,
    /// Set by the host from its program's `player_unseen` (D-375).
    player_unseen: bool = false,
    active_party_index: ?usize = null,
    party: [MAX_PARTY_MEMBERS]EntityId = @as([MAX_PARTY_MEMBERS]EntityId, @splat(EntityId.from_int(0))),
    party_count: usize = 0,

    pub fn init() DisplayBridge {
        return DisplayBridge{
            .front_buffer = std.mem.zeroes(RenderFrame),
            .back_buffer = std.mem.zeroes(RenderFrame),
            .audio_bridge = null,
            .active_player_character = null,
            .active_party_index = null,
            .party = @as([MAX_PARTY_MEMBERS]EntityId, @splat(EntityId.from_int(0))),
            .party_count = 0,
        };
    }

    /// Registers party members for multi-protagonist party management (P21-01, D-025).
    pub fn set_party(self: *DisplayBridge, members: []const EntityId) void {
        const count = @min(members.len, self.party.len);
        for (0..count) |i| {
            self.party[i] = members[i];
        }
        self.party_count = count;
        if (count > 0 and self.active_player_character == null) {
            self.active_player_character = members[0];
            self.active_party_index = 0;
        }
    }

    /// Explicitly sets the active party member index (P21-01, D-025).
    pub fn set_active_party_index(self: *DisplayBridge, idx: usize) void {
        self.active_party_index = idx;
    }

    /// Sets the active player-controlled protagonist in the party (P21-01, D-025).
    pub fn set_active_character(self: *DisplayBridge, id: EntityId) void {
        self.active_player_character = id;
        for (self.party[0..self.party_count], 0..) |pid, idx| {
            if (pid == id) {
                self.active_party_index = idx;
                break;
            }
        }
    }

    /// Attaches an optional peripheral audio bridge to consume cues (P16-01, D-001).
    pub fn attach_audio_bridge(self: *DisplayBridge, ab: *audio.AudioBridge) void {
        self.audio_bridge = ab;
    }

    /// Attaches the host's distaff phrase buffer so frames carry the staff HUD (P22-02, D-029).
    pub fn attach_distaff(self: *DisplayBridge, input: *const DistaffInput) void {
        self.distaff = input;
    }

    /// Sets the maximum simulation tick reached in recorded history for the timeline scrubber (P9-02, D-011).
    pub fn set_max_history_tick(self: *DisplayBridge, max_tick: u64) void {
        self.back_buffer.max_history_tick = max_tick;
        self.front_buffer.max_history_tick = max_tick;
    }

    /// Registers the host's status capture, called at the end of every `capture_frame`
    /// (P32-03b, D-041). The block is not cleared between frames, so status a host sets
    /// directly on `back_buffer` persists until the hook or the host changes it.
    pub fn set_status_hook(self: *DisplayBridge, hook: ?StatusHook) void {
        self.status_hook = hook;
    }

    /// Explicitly registers a pre-cognitive vector conduit into the back buffer (P31-02, D-027).
    pub fn add_vector_conduit(self: *DisplayBridge, conduit: spatial_mod.VectorConduit) void {
        if (self.back_buffer.vector_conduit_count >= self.back_buffer.vector_conduits.len) return;
        var rc = &self.back_buffer.vector_conduits[self.back_buffer.vector_conduit_count];
        rc.entity = conduit.entity;
        rc.terminal_wp = conduit.terminal_waypoint;
        rc.point_count = @min(conduit.point_count, 16);
        for (0..rc.point_count) |i| {
            rc.points_x[i] = conduit.points[i].x;
            rc.points_y[i] = conduit.points[i].y;
        }
        self.back_buffer.vector_conduit_count += 1;
    }

    /// Captures a read-only snapshot of the VM's current scene into the back buffer (D-001, P6-02).
    pub fn capture_frame(
        self: *DisplayBridge,
        world: *const World,
        spatial: *const SpatialSystem,
        vm: *const VM,
    ) void {
        self.capture_scene(world, spatial, vm, vm.current_scene);
    }

    /// Captures a named room into the back buffer without moving the VM (P44-06, D-138). The frame
    /// is labelled as that room and carries its `SceneScore`, so the renderer, theme, and audio
    /// treat it as that room. A null scene captures every room, as `capture_frame` does before a
    /// scene is set. Read-only: the VM's scene, fibers, and rules are untouched.
    pub fn capture_scene(
        self: *DisplayBridge,
        world: *const World,
        spatial: *const SpatialSystem,
        vm: *const VM,
        scene: ?EntityId,
    ) void {
        const prev_max_history = self.back_buffer.max_history_tick;
        self.back_buffer.tick = world.current_tick;
        self.back_buffer.fact_count = world.fact_count();
        self.back_buffer.profile_unknown = if (vm.profile) |p| p.unknown_count else 0;
        self.back_buffer.profile_unsaved = if (vm.profile) |p| p.read_only or p.over_cap or p.write_failed else false;
        self.back_buffer.ask_prompt_len = 0;
        if (ask_mod.view(world)) |open_ask| {
            // An empty prompt still opens the bar, so it is shown as one space.
            const text = if (open_ask.prompt.len > 0) open_ask.prompt else " ";
            self.back_buffer.ask_prompt_len = text_limits.fit(&self.back_buffer.ask_prompt, text).len;
        }
        const active_scene_id = scene;
        self.back_buffer.status_len = 0;
        if (vm.status_lines.len > 0) {
            const scene_name = if (scene) |s| world.get_entity_name(s) orelse "" else "";
            if (status_mod.pick(vm.status_lines, scene_name)) |template| {
                self.back_buffer.status_len = @intCast(status_mod.format(world, template, &self.back_buffer.status).len);
            }
        }

        // 1. Capture entities and positions (scoped to active scene if set)
        const usable_rel = world.lookup_relation(command_mod.USABLE_RELATION);
        var e_count: usize = 0;
        var it = spatial.agents.iterator();
        while (it.next()) |entry| {
            if (e_count >= self.back_buffer.entities.len) break;
            const agent = entry.value_ptr;

            if (active_scene_id) |cur_sc| {
                if (spatial.graph.get_waypoint(agent.current_wp)) |wp| {
                    if (wp.room != cur_sc) continue;
                }
            }

            var re = RenderEntity{
                .entity = agent.entity,
                .name = undefined,
                .name_len = 0,
                .x = agent.pos.x,
                .y = agent.pos.y,
                .current_wp = agent.current_wp,
                .is_moving = agent.is_moving,
                .speed = agent.speed,
                .pose = pose_of(world, spatial, agent),
                .usable = if (usable_rel) |rel| world.has_fact(agent.entity, rel, null) else false,
            };
            if (world.get_entity_name(agent.entity)) |n| {
                const len = @min(n.len, re.name.len);
                @memcpy(re.name[0..len], n[0..len]);
                re.name_len = @intCast(len);
            }
            self.back_buffer.entities[e_count] = re;
            e_count += 1;
        }
        self.back_buffer.entity_count = e_count;
        capture_dialogue(world, &self.back_buffer);

        // 2. Capture spatial waypoints (scoped to active scene if set)
        var wp_count: usize = 0;
        for (spatial.graph.waypoints.items) |wp| {
            if (wp_count >= self.back_buffer.waypoints.len) break;
            if (active_scene_id) |cur_sc| {
                if (wp.room != cur_sc) continue;
            }

            var rw = RenderWaypoint{
                .id = wp.id,
                .room = wp.room,
                .x = wp.pos.x,
                .y = wp.pos.y,
                .name = undefined,
                .name_len = 0,
            };
            const len = @min(wp.name.len, rw.name.len);
            @memcpy(rw.name[0..len], wp.name[0..len]);
            rw.name_len = @intCast(len);
            self.back_buffer.waypoints[wp_count] = rw;
            wp_count += 1;
        }
        self.back_buffer.waypoint_count = wp_count;

        // 3. Capture spatial edges (scoped to active scene if set)
        var edge_count: usize = 0;
        for (spatial.graph.edges.items) |e| {
            if (edge_count >= self.back_buffer.edges.len) break;
            if (active_scene_id) |cur_sc| {
                const wp_a = spatial.graph.get_waypoint(e.from);
                const wp_b = spatial.graph.get_waypoint(e.to);
                if (wp_a == null or wp_b == null or wp_a.?.room != cur_sc or wp_b.?.room != cur_sc) {
                    continue;
                }
            }

            self.back_buffer.edges[edge_count] = .{
                .from = e.from,
                .to = e.to,
            };
            edge_count += 1;
        }
        self.back_buffer.edge_count = edge_count;

        // 4. Capture spatial hotspots (scoped to active scene if set)
        var hs_count: usize = 0;
        for (spatial.hotspots.items) |hs| {
            if (hs_count >= self.back_buffer.hotspots.len) break;
            if (active_scene_id) |cur_sc| {
                if (hs.room != cur_sc) continue;
            }

            var rh = RenderHotspot{
                .entity = hs.entity,
                .room = hs.room,
                .x = hs.pos.x,
                .y = hs.pos.y,
                .radius = hs.radius,
                .name = undefined,
                .name_len = 0,
                .examine_text = undefined,
                .examine_len = 0,
            };
            const n_len = @min(hs.name.len, rh.name.len);
            @memcpy(rh.name[0..n_len], hs.name[0..n_len]);
            rh.name_len = @intCast(n_len);

            const e_len = @min(hs.examine_text.len, rh.examine_text.len);
            @memcpy(rh.examine_text[0..e_len], hs.examine_text[0..e_len]);
            rh.examine_len = @intCast(e_len);

            self.back_buffer.hotspots[hs_count] = rh;
            hs_count += 1;
        }
        self.back_buffer.hotspot_count = hs_count;

        // 5. Capture emitted cues
        var c_count: usize = 0;
        for (vm.emitted_cues.items) |cue| {
            if (c_count >= self.back_buffer.cues.len) break;
            self.back_buffer.cues[c_count] = .{
                .cue_id = cue.cue_id,
                .args = cue.args,
                .arg_count = cue.arg_count,
            };
            c_count += 1;
        }
        self.back_buffer.cue_count = c_count;

        // 5e. Capture party coordination state (P21-01, D-025)
        var p_count: usize = 0;
        var active_p_idx: usize = 0;
        for (self.party[0..self.party_count], 0..) |pid, idx| {
            if (p_count >= self.back_buffer.party.len) break;
            const is_act = if (self.active_party_index) |api|
                (idx == api)
            else
                ((self.active_player_character != null and self.active_player_character.? == pid) or (self.active_player_character == null and idx == 0));
            var member = RenderPartyMember{
                .entity = pid,
                .name = undefined,
                .name_len = 0,
                .is_active = is_act,
            };
            if (is_act) {
                active_p_idx = idx;
            }
            if (world.get_entity_name(pid)) |n| {
                const len = @min(n.len, member.name.len);
                @memcpy(member.name[0..len], n[0..len]);
                member.name_len = @intCast(len);
            }
            self.back_buffer.party[p_count] = member;
            p_count += 1;
        }
        self.back_buffer.party_count = p_count;
        self.back_buffer.active_party_index = active_p_idx;

        // Capture active pre-cognitive vector conduits from moving or designated actors (P31-02, D-027)
        self.back_buffer.vector_conduit_count = 0;
        if (spatial.agents.count() > 0) {
            var it_agents = spatial.agents.iterator();
            while (it_agents.next()) |entry| {
                if (self.back_buffer.vector_conduit_count >= self.back_buffer.vector_conduits.len) break;
                if (spatial.get_agent_vector_conduit(entry.key_ptr.*)) |conduit| {
                    var rc = &self.back_buffer.vector_conduits[self.back_buffer.vector_conduit_count];
                    rc.entity = conduit.entity;
                    rc.terminal_wp = conduit.terminal_waypoint;
                    rc.point_count = @min(conduit.point_count, 16);
                    for (0..rc.point_count) |ci| {
                        rc.points_x[ci] = conduit.points[ci].x;
                        rc.points_y[ci] = conduit.points[ci].y;
                    }
                    self.back_buffer.vector_conduit_count += 1;
                }
            }
        }

        // 6. Capture player inventory (P7-03, D-007, D-025)
        var inv_count: usize = 0;
        // The host names its player (`set_party` or `set_active_character`); the engine no
        // longer guesses one from a list of proof characters (P32-03b).
        const player_id = self.active_player_character;
        self.back_buffer.player = player_id;
        self.back_buffer.player_unseen = self.player_unseen and player_id != null;
        if (player_id) |pid| {
            if (world.lookup_relation("InInventory")) |inv_rel| {
                var it_inv = world.query(pid, inv_rel, null);
                while (it_inv.next()) |f| {
                    if (inv_count >= self.back_buffer.inventory.len) break;
                    var item = RenderInventoryItem{
                        .entity = EntityId.from_int(f.object_or_value),
                        .name = undefined,
                        .name_len = 0,
                    };
                    if (world.get_entity_name(item.entity)) |n| {
                        const len = @min(n.len, item.name.len);
                        @memcpy(item.name[0..len], n[0..len]);
                        item.name_len = @intCast(len);
                    }
                    self.back_buffer.inventory[inv_count] = item;
                    inv_count += 1;
                }
            }
            if (world.lookup_relation("Carries")) |carries_rel| {
                var it_carr = world.query(pid, carries_rel, null);
                while (it_carr.next()) |f| {
                    if (inv_count >= self.back_buffer.inventory.len) break;
                    var item = RenderInventoryItem{
                        .entity = EntityId.from_int(f.object_or_value),
                        .name = undefined,
                        .name_len = 0,
                    };
                    if (world.get_entity_name(item.entity)) |n| {
                        const len = @min(n.len, item.name.len);
                        @memcpy(item.name[0..len], n[0..len]);
                        item.name_len = @intCast(len);
                    }
                    self.back_buffer.inventory[inv_count] = item;
                    inv_count += 1;
                }
            }
        }
        self.back_buffer.inventory_count = inv_count;

        // 7. Capture relational facts for the inspectors (P9-01, D-011, D-058): live facts first,
        // then the ones that expired this tick, up to MAX_DEBUG_FACTS.
        self.back_buffer.debug_fact_count = capture_debug_facts(world, &self.back_buffer.debug_facts);
        self.back_buffer.look_count = capture_looks(world, &self.back_buffer.looks);
        self.back_buffer.portrait_count = capture_portraits(world, &self.back_buffer.portraits);
        self.back_buffer.height_count = capture_heights(world, &self.back_buffer.heights);
        self.back_buffer.shut_area_count = @intCast(capture_shut_areas(world, &self.back_buffer.shut_areas));
        // The camera's facts are the player's room's; a watched room is drawn from its left edge.
        self.back_buffer.camera_x = camera_mod.x_in(world, active_scene_id);
        self.back_buffer.shake = shake_mod.state_of(world);
        self.back_buffer.talker_count = @intCast(capture_talkers(world, vm, &self.back_buffer.talkers));
        self.back_buffer.shaded_count = @intCast(capture_subjects(world, image_mod.SHADED_RELATION, &self.back_buffer.shaded));
        self.back_buffer.palettes_on_count = @intCast(capture_subjects(world, image_mod.PALETTE_RELATION, &self.back_buffer.palettes_on));
        self.back_buffer.verbs_on_count = @intCast(capture_subjects(world, command_mod.VERBS_RELATION, &self.back_buffer.verbs_on));
        self.back_buffer.hud_hidden = if (world.lookup_relation(command_mod.HUD_HIDDEN_RELATION)) |rel|
            active_scene_id != .none and world.has_fact(active_scene_id, rel, null)
        else
            false;

        // 8. Capture active fibers for debug inspector (P9-01, D-011)
        var fib_count: usize = 0;
        for (vm.fibers.items) |f| {
            if (fib_count >= self.back_buffer.debug_fibers.len) break;
            var dfib = RenderDebugFiber{
                .id = f.id,
                .owner_name = undefined,
                .owner_len = 0,
                .pc = f.pc,
                .sp = f.sp,
                .interrupt_depth = f.interrupt_stack.items.len,
                .priority = f.active_priority,
                .state_name = undefined,
                .state_len = 0,
            };

            if (world.get_entity_name(f.owner)) |on| {
                const len = @min(on.len, dfib.owner_name.len);
                @memcpy(dfib.owner_name[0..len], on[0..len]);
                dfib.owner_len = @intCast(len);
            }

            const s_tag = std.meta.activeTag(f.state);
            const s_str = @tagName(s_tag);
            const slen = @min(s_str.len, dfib.state_name.len);
            @memcpy(dfib.state_name[0..slen], s_str[0..slen]);
            dfib.state_len = @intCast(slen);

            self.back_buffer.debug_fibers[fib_count] = dfib;
            fib_count += 1;
        }
        self.back_buffer.debug_fiber_count = fib_count;

        // 8. Capture the scene label (P12-03, D-014): the captured room, which is the VM's own
        // scene through `capture_frame` and may differ through `capture_scene` (P44-06).
        self.back_buffer.scene_entity = scene orelse .none;
        if (scene) |scene_id| {
            if (world.get_entity_name(scene_id)) |sname| {
                const len = @min(sname.len, self.back_buffer.current_scene.len);
                @memcpy(self.back_buffer.current_scene[0..len], sname[0..len]);
                self.back_buffer.current_scene_len = @intCast(len);
            } else {
                self.back_buffer.current_scene_len = 0;
            }
        } else {
            self.back_buffer.current_scene_len = 0;
        }

        // 8a. Choose script music from World facts alone (P28-03, D-062), so a restored save
        // or rewind brings its music back without the compiled program.
        self.back_buffer.current_score_len = 0;
        self.back_buffer.music_clock = null;
        self.back_buffer.music_armed = 0;
        self.back_buffer.music_layers = null;
        self.back_buffer.music_fades = null;
        self.back_buffer.music_score_len = 0;
        if (music_clock_mod.sounding(world)) |sound_id| if (world.get_entity_name(sound_id)) |name| {
            self.back_buffer.music_clock = music_clock_mod.position(world, sound_id);
            self.back_buffer.music_armed = music_clock_mod.armed_jumps(world, sound_id);
            self.back_buffer.music_layers = music_clock_mod.layer_bits(world, sound_id);
            self.back_buffer.music_fades = fade_report(world, sound_id);
            const len = @min(name.len, self.back_buffer.music_score.len);
            @memcpy(self.back_buffer.music_score[0..len], name[0..len]);
            self.back_buffer.music_score_len = @intCast(len);
        };
        if (current_score_entity(world, scene)) |score_id| {
            if (world.get_entity_name(score_id)) |name| {
                const len = @min(name.len, self.back_buffer.current_score.len);
                @memcpy(self.back_buffer.current_score[0..len], name[0..len]);
                self.back_buffer.current_score_len = @intCast(len);
            }
        }

        self.back_buffer.max_history_tick = prev_max_history;

        // 8b. Capture distaff staff HUD (P22-02, D-029)
        self.back_buffer.distaff = capture_distaff(world, self.distaff);

        // 8c. The host's own status, after every engine field is set (P32-03b, D-041)
        if (self.status_hook) |hook| hook(world, &self.back_buffer);

        // 9. Forward scene and cues to attached audio bridge (P16-01, P16-03, D-019)
        if (self.audio_bridge) |ab| {
            ab.process_scene_and_cues(self.back_buffer.get_current_scene(), self.back_buffer.get_current_score());
            follow_music_clock(ab, self.back_buffer.get_music_score(), self.back_buffer.music_clock, self.back_buffer.music_armed, self.back_buffer.music_layers, self.back_buffer.music_fades);
        }
    }

    /// Swaps front and back buffers so display consumer reads the latest completed tick (D-001).
    pub fn swap(self: *DisplayBridge) void {
        const temp = self.front_buffer;
        self.front_buffer = self.back_buffer;
        self.back_buffer = temp;
    }

    /// Gets read-only reference to current display frame.
    pub fn get_frame(self: *const DisplayBridge) *const RenderFrame {
        return &self.front_buffer;
    }

    /// Built-in text/terminal renderer displaying tavern waypoints and actor positions (P5-01).
    pub fn render_terminal(self: *const DisplayBridge, writer: anytype) !void {
        const f = &self.front_buffer;
        try writer.print("+-------------------------------------------------------------------+\n", .{});
        try writer.print("| [Tick {d:>3}] Active Facts: {d:<3}                                           |\n", .{ f.tick, f.fact_count });
        try writer.print("+-------------------------------------------------------------------+\n", .{});
        try writer.print("| Hearth (0,0)  <===========>  Bar (20,0)  <===========>  Cellar (40,0) |\n", .{});
        try writer.print("|                                                                   |\n", .{});

        for (f.entities[0..f.entity_count]) |e| {
            const name = e.get_name();
            const status = if (e.is_moving) "in transit" else "at waypoint";
            try writer.print("| Actor: {s:<10} Pos: ({d:>2}, {d:>2}) | Status: {s:<14}            |\n", .{
                name,
                e.x,
                e.y,
                status,
            });
        }

        if (f.cue_count > 0) {
            try writer.print("| Cues Emitted: {d} cue event(s)                                      |\n", .{f.cue_count});
        }
        try writer.print("+-------------------------------------------------------------------+\n", .{});
    }
};

test "P48-10: a capture lists the story's facts before the engine's bookkeeping" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    _ = try world.remember(hero, try world.intern_relation("#DialogueOpen", .property), 1, 0);
    _ = try world.remember(hero, try world.intern_relation("Ready", .set), 0, 0);
    var out: [8]RenderDebugFact = undefined;
    const count = capture_debug_facts(&world, &out);
    try testing.expectEqual(@as(usize, 2), count);
    try testing.expectEqualStrings("Ready", out[0].relation_name[0..out[0].relation_len]);
    try testing.expectEqual(@as(usize, 1), story_fact_count(out[0..count]));
}

test "P5-01: display bridge captures double-buffered render frames" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const tavern = EntityId.from_int(1);
    const guard = try world.intern_entity("Guard");
    const wp1 = try spatial.graph.add_waypoint(tavern, 0, 0, "Hearth");
    try spatial.register_entity(guard, wp1, 5);

    var chunk = vm_mod.BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    var bridge = DisplayBridge.init();

    // Capture initial frame
    bridge.capture_frame(&world, &spatial, &vm);
    bridge.swap();

    const frame = bridge.get_frame();
    try testing.expectEqual(@as(u64, 0), frame.tick);
    try testing.expectEqual(@as(usize, 1), frame.entity_count);
    try testing.expectEqualStrings("Guard", frame.entities[0].get_name());
    try testing.expectEqual(@as(i32, 0), frame.entities[0].x);
    try testing.expectEqual(@as(usize, 1), frame.waypoint_count);
    try testing.expectEqualStrings("Hearth", frame.waypoints[0].get_name());
}

test "P12-03: DisplayBridge.capture_frame scopes waypoints, hotspots, and entities to active scene" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const room_a = try world.intern_entity("RoomA");
    const room_b = try world.intern_entity("RoomB");

    const wp_a = try spatial.graph.add_waypoint(room_a, 0, 0, "WP_A");
    const wp_b = try spatial.graph.add_waypoint(room_b, 10, 0, "WP_B");

    const prop_a = try world.intern_entity("PropA");
    const prop_b = try world.intern_entity("PropB");
    try spatial.add_hotspot(prop_a, room_a, .{ .x = 0, .y = -5 }, 5, "PropA", "Prop in Room A");
    try spatial.add_hotspot(prop_b, room_b, .{ .x = 10, .y = -5 }, 5, "PropB", "Prop in Room B");

    const actor_a = try world.intern_entity("ActorA");
    const actor_b = try world.intern_entity("ActorB");
    try spatial.register_entity(actor_a, wp_a, 5);
    try spatial.register_entity(actor_b, wp_b, 5);

    var chunk = vm_mod.BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    var bridge = DisplayBridge.init();

    // 1. Scoped to RoomA
    vm.current_scene = room_a;
    bridge.capture_frame(&world, &spatial, &vm);
    bridge.swap();
    const frame_a = bridge.get_frame();
    try testing.expectEqual(@as(usize, 1), frame_a.waypoint_count);
    try testing.expectEqualStrings("WP_A", frame_a.waypoints[0].get_name());
    try testing.expectEqual(@as(usize, 1), frame_a.hotspot_count);
    try testing.expectEqualStrings("PropA", frame_a.hotspots[0].get_name());
    try testing.expectEqual(@as(usize, 1), frame_a.entity_count);
    try testing.expectEqualStrings("ActorA", frame_a.entities[0].get_name());

    // 2. Scoped to RoomB
    vm.current_scene = room_b;
    bridge.capture_frame(&world, &spatial, &vm);
    bridge.swap();
    const frame_b = bridge.get_frame();
    try testing.expectEqual(@as(usize, 1), frame_b.waypoint_count);
    try testing.expectEqualStrings("WP_B", frame_b.waypoints[0].get_name());
    try testing.expectEqual(@as(usize, 1), frame_b.hotspot_count);
    try testing.expectEqualStrings("PropB", frame_b.hotspots[0].get_name());
    try testing.expectEqual(@as(usize, 1), frame_b.entity_count);
    try testing.expectEqualStrings("ActorB", frame_b.entities[0].get_name());

    // 3. Unscoped (vm.current_scene == null, e.g. Tavern Heist overview)
    vm.current_scene = null;
    bridge.capture_frame(&world, &spatial, &vm);
    bridge.swap();
    const frame_all = bridge.get_frame();
    try testing.expectEqual(@as(usize, 2), frame_all.waypoint_count);
    try testing.expectEqual(@as(usize, 2), frame_all.hotspot_count);
    try testing.expectEqual(@as(usize, 2), frame_all.entity_count);
}

test "P44-06: capture_scene shows another room without moving the VM" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const gallery = try world.intern_entity("Gallery");
    const studio = try world.intern_entity("Studio");
    const wp_gallery = try spatial.graph.add_waypoint(gallery, 0, 0, "Window");
    const wp_studio = try spatial.graph.add_waypoint(studio, 10, 0, "Easel");
    const painter = try world.intern_entity("Painter");
    const visitor = try world.intern_entity("Visitor");
    try spatial.register_entity(visitor, wp_gallery, 5);
    try spatial.register_entity(painter, wp_studio, 5);
    try spatial.add_hotspot(try world.intern_entity("Canvas"), studio, .{ .x = 10, .y = -5 }, 5, "Canvas", "A wet canvas.");
    const track = try world.intern_entity("StudioTheme");
    try world.remember(studio, try world.intern_relation(mml_mod.SCENE_RELATION, .property), track.to_int(), 0);

    var chunk = vm_mod.BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();
    vm.current_scene = gallery;

    // A routine owned by the room the player is in must stay paused through a watched capture.
    const fiber_id = try vm.spawn_routine(gallery, 0);
    for (vm.fibers.items) |*fiber| {
        if (fiber.id == fiber_id) fiber.state = .{ .paused = {} };
    }

    var bridge = DisplayBridge.init();
    bridge.capture_scene(&world, &spatial, &vm, studio);
    bridge.swap();
    const frame = bridge.get_frame();
    try testing.expectEqualStrings("Studio", frame.get_current_scene());
    try testing.expectEqualStrings("StudioTheme", frame.get_current_score());
    try testing.expectEqual(@as(usize, 1), frame.waypoint_count);
    try testing.expectEqualStrings("Easel", frame.waypoints[0].get_name());
    try testing.expectEqual(@as(usize, 1), frame.hotspot_count);
    try testing.expectEqualStrings("Canvas", frame.hotspots[0].get_name());
    try testing.expectEqual(@as(usize, 1), frame.entity_count);
    try testing.expectEqualStrings("Painter", frame.entities[0].get_name());

    // The capture read the studio; it did not take the VM there.
    try testing.expectEqual(gallery, vm.current_scene.?);

    // A camera over a wide gallery moves only the gallery: the watched studio is drawn from its
    // left edge (D-308).
    const camera = try world.intern_entity(camera_mod.CAMERA_ENTITY);
    try world.remember(camera, try world.intern_relation_kind(camera_mod.SCENE_RELATION, .property, .entity), gallery.to_int(), 0);
    try world.remember(camera, try world.intern_relation_kind(camera_mod.X_RELATION, .property, .number), 200, 0);
    bridge.capture_scene(&world, &spatial, &vm, studio);
    bridge.swap();
    try testing.expectEqual(@as(u32, 0), bridge.get_frame().camera_x);
    bridge.capture_frame(&world, &spatial, &vm);
    bridge.swap();
    try testing.expectEqual(@as(u32, 200), bridge.get_frame().camera_x);
    for (vm.fibers.items) |fiber| {
        if (fiber.id == fiber_id) try testing.expectEqual(vm_mod.FiberStateTag.paused, std.meta.activeTag(fiber.state));
    }
}

test "P16-01: DisplayBridge attaches AudioBridge and forwards scene context" {
    const testing = std.testing;
    var db = DisplayBridge.init();
    var ab = audio.AudioBridge.init();
    db.attach_audio_bridge(&ab);

    try testing.expect(db.audio_bridge != null);
    try testing.expectEqual(@as(*audio.AudioBridge, &ab), db.audio_bridge.?);
}

test "P21-01: DisplayBridge captures multi-character party state and active inventory" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();

    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const room = try world.intern_entity("Workshop");
    const wp = try spatial.graph.add_waypoint(room, 0, 0, "WP1");

    const past_hero = try world.intern_entity("PastHero");
    const present_hero = try world.intern_entity("PresentHero");
    const future_hero = try world.intern_entity("FutureHero");
    const battery = try world.intern_entity("Battery");
    const flyer = try world.intern_entity("Flyer");

    try spatial.register_entity(past_hero, wp, 4);
    try spatial.register_entity(present_hero, wp, 4);
    try spatial.register_entity(future_hero, wp, 4);

    const carries = try world.intern_relation("Carries", .set);
    _ = try world.remember(past_hero, carries, battery.to_int(), 0);
    _ = try world.remember(present_hero, carries, flyer.to_int(), 0);

    var chunk = vm_mod.BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    var bridge = DisplayBridge.init();
    const party_members = [_]EntityId{ past_hero, present_hero, future_hero };
    bridge.set_party(&party_members);
    bridge.set_active_character(past_hero);

    bridge.capture_frame(&world, &spatial, &vm);
    bridge.swap();

    const frame1 = bridge.get_frame();
    try testing.expectEqual(@as(usize, 3), frame1.party_count);
    try testing.expectEqual(@as(usize, 0), frame1.active_party_index);
    try testing.expectEqualStrings("PastHero", frame1.party[0].get_name());
    try testing.expect(frame1.party[0].is_active);
    try testing.expectEqualStrings("PresentHero", frame1.party[1].get_name());
    try testing.expect(!frame1.party[1].is_active);
    try testing.expectEqualStrings("FutureHero", frame1.party[2].get_name());
    try testing.expect(!frame1.party[2].is_active);

    // PastHero has Battery in inventory
    try testing.expectEqual(@as(usize, 1), frame1.inventory_count);
    try testing.expectEqualStrings("Battery", frame1.inventory[0].get_name());

    // Switch active protagonist to PresentHero
    bridge.set_active_character(present_hero);
    bridge.capture_frame(&world, &spatial, &vm);
    bridge.swap();

    const frame2 = bridge.get_frame();
    try testing.expectEqual(@as(usize, 1), frame2.active_party_index);
    try testing.expect(!frame2.party[0].is_active);
    try testing.expect(frame2.party[1].is_active);

    // PresentHero has Flyer in inventory
    try testing.expectEqual(@as(usize, 1), frame2.inventory_count);
    try testing.expectEqualStrings("Flyer", frame2.inventory[0].get_name());
}

test {
    _ = renderer;
    _ = font;
    _ = dialogue_panel;
    _ = beats;
}

test "P22-02: DisplayBridge copies the attached distaff phrase into frames" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const bytecode_mod = @import("bytecode.zig");
    var chunk = bytecode_mod.BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    var db = DisplayBridge.init();
    db.capture_frame(&world, &spatial, &vm);
    db.swap();
    try testing.expect(!db.get_frame().distaff.enabled);

    var input = DistaffInput{};
    input.set_reach(4);
    _ = input.press(.C);
    _ = input.press(.F);
    db.attach_distaff(&input);
    db.capture_frame(&world, &spatial, &vm);
    db.swap();
    const d = db.get_frame().distaff;
    try testing.expect(d.enabled);
    try testing.expectEqual(@as(u8, 4), d.reach);
    try testing.expectEqualSlices(u8, &[_]u8{ 0, 3 }, d.get_played());

    // Later input changes do not leak into an already captured frame.
    _ = input.press(.D);
    try testing.expectEqual(@as(usize, 2), db.get_frame().distaff.get_played().len);
}

test "P45-01: the inspector lists an axis value as a signed number, not an entity" {
    const testing = std.testing;
    const value_mod = @import("value.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const oswin = try world.intern_entity("Oswin");
    const mercy = try value_mod.declare(&world, "Mercy", .{ "Vengeance", "Condoning Harm" });
    const justice = try value_mod.declare(&world, "Justice", .{ "Cruelty", "Leniency" });
    // Entity 1 is Oswin, so an unbounded value of 1 would be drawn as an edge to him.
    try world.remember(oswin, justice.relation, 1, 0);
    try world.remember(oswin, mercy.relation, value_mod.encode_literal("-3").?, 0);
    var out: [8]RenderDebugFact = undefined;
    const count = capture_debug_facts(&world, &out);
    try testing.expectEqual(@as(usize, 2), count);
    for (out[0..count]) |fact| {
        try testing.expect(!fact.object_is_entity);
        const relation = fact.relation_name[0..fact.relation_len];
        const shown = fact.object_name[0..fact.object_len];
        if (std.mem.eql(u8, relation, "Mercy")) {
            try testing.expectEqualStrings("-3", shown);
        } else {
            try testing.expectEqualStrings("Justice", relation);
            try testing.expectEqualStrings("1", shown);
        }
    }
}

test "P48-25: RenderLook captures 60-byte names and debug_fact renders numeric object_kind as digits" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();

    const long_name = "LamplighterCoatWithBrassButtonsAndReflectiveTrimNumberTwelve";
    try testing.expectEqual(@as(usize, 60), long_name.len);
    const hero = try world.intern_entity("Hero");
    const look_ent = try world.intern_entity(long_name);
    const looks_rel = try world.intern_relation_kind("Looks", .property, .entity);
    const coins_rel = try world.intern_relation_kind("Coins", .property, .number);
    try world.remember(hero, looks_rel, look_ent.to_int(), 0);
    // Entity 1 is Hero; numeric relation value 1 must render as "1", never "Hero".
    try world.remember(hero, coins_rel, 1, 0);

    var look_out: [4]RenderLook = undefined;
    try testing.expectEqual(@as(usize, 1), capture_looks(&world, &look_out));
    try testing.expectEqualStrings(long_name, look_out[0].name[0..look_out[0].len]);

    var fact_out: [8]RenderDebugFact = undefined;
    const count = capture_debug_facts(&world, &fact_out);
    var saw_coins = false;
    for (fact_out[0..count]) |fact| {
        if (std.mem.eql(u8, fact.relation_name[0..fact.relation_len], "Coins")) {
            saw_coins = true;
            try testing.expect(!fact.object_is_entity);
            try testing.expectEqualStrings("1", fact.object_name[0..fact.object_len]);
        }
    }
    try testing.expect(saw_coins);
}

test "P68-02 / D-320: HudHidden(Scene) sets hud_hidden only while that scene is active" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const terminal = try world.intern_entity("Terminal");
    const hall = try world.intern_entity("Hall");
    const hud_rel = try world.intern_relation(command_mod.HUD_HIDDEN_RELATION, .set);
    try world.remember(terminal, hud_rel, 0, 0);

    var chunk = vm_mod.BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    var bridge = DisplayBridge.init();
    try vm.transition_to_scene(hall);
    bridge.capture_frame(&world, &spatial, &vm);
    bridge.swap();
    try testing.expect(!bridge.get_frame().hud_hidden);

    try vm.transition_to_scene(terminal);
    bridge.capture_frame(&world, &spatial, &vm);
    bridge.swap();
    try testing.expect(bridge.get_frame().hud_hidden);

    _ = world.forget(terminal, hud_rel, null);
    bridge.capture_frame(&world, &spatial, &vm);
    bridge.swap();
    try testing.expect(!bridge.get_frame().hud_hidden);
}

test "P69-02 / D-328: DisplayBridge captures DistaffMode facts into RenderDistaff" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var chunk = vm_mod.BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    var distaff = DistaffInput{};
    var bridge = DisplayBridge.init();
    bridge.attach_distaff(&distaff);

    bridge.capture_frame(&world, &spatial, &vm);
    bridge.swap();
    try testing.expectEqual(draft_mod.DistaffMode.practice, bridge.get_frame().distaff.mode);

    const mode_rel = try world.intern_relation(draft_mod.DISTAFF_MODE_RELATION, .set);
    const std_ent = try world.intern_entity("Standard");
    const exp_ent = try world.intern_entity("Expert");
    try world.remember(std_ent, mode_rel, 0, 0);
    bridge.capture_frame(&world, &spatial, &vm);
    bridge.swap();
    try testing.expectEqual(draft_mod.DistaffMode.standard, bridge.get_frame().distaff.mode);

    _ = world.forget(std_ent, mode_rel, null);
    try world.remember(exp_ent, mode_rel, 0, 0);
    bridge.capture_frame(&world, &spatial, &vm);
    bridge.swap();
    try testing.expectEqual(draft_mod.DistaffMode.expert, bridge.get_frame().distaff.mode);
}

test "P69-04 / D-330: capture_portraits reads Portrait facts, overwrites property, and respects D-180 ownership" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var out: [MAX_FRAME_PORTRAITS]RenderPortrait = undefined;
    try testing.expectEqual(@as(usize, 0), capture_portraits(&world, &out));

    const rel = try world.intern_relation_kind(PORTRAIT_RELATION, .property, .entity);
    const elder = try world.intern_entity("Elder");
    const calm = try world.intern_entity("ElderCalm");
    const shocked = try world.intern_entity("ElderShocked");
    try world.remember(elder, rel, calm.to_int(), 0);
    try testing.expectEqual(@as(usize, 1), capture_portraits(&world, &out));
    try testing.expectEqualStrings("Elder", out[0].get_speaker());
    try testing.expectEqualStrings("ElderCalm", out[0].get_name());

    try world.remember(elder, rel, shocked.to_int(), 0);
    try testing.expectEqual(@as(usize, 1), capture_portraits(&world, &out));
    try testing.expectEqualStrings("ElderShocked", out[0].get_name());

    // Script claiming `Portrait` turns off engine capture cleanly under D-180.
    world.claim_relation(rel);
    try testing.expectEqual(@as(usize, 0), capture_portraits(&world, &out));
}
