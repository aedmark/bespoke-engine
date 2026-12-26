const std = @import("std");
const builtin = @import("builtin");
const display_mod = @import("../display.zig");
const audio_mod = @import("../audio.zig");
const save_mod = @import("../save.zig");
const hypervisor_mod = @import("../hypervisor.zig");
const vm_mod = @import("../vm.zig");
const dialogue_mod = @import("../dialogue.zig");
const ask_mod = @import("../ask.zig");
const phrase_mod = @import("../phrase.zig");
const command_mod = @import("../command.zig");
const state_graph = @import("state_graph.zig");
const font = @import("font.zig");
const text_limits = @import("../text_limits.zig");
const canvas_mod = @import("canvas.zig");
const image_mod = @import("../image.zig");
const walk_area_mod = @import("../walk_area.zig");
const shake_mod = @import("../shake.zig");
const spatial_mod = @import("../spatial.zig");
const band = @import("band.zig");
const text_layout = @import("text_layout.zig");
const dialogue_panel = @import("dialogue_panel.zig");
const beats_mod = @import("beats.zig");
const talk_mod = @import("talk.zig");
const balloons_mod = @import("balloons.zig");
const effects_mod = @import("effects.zig");
const motion_mod = @import("motion.zig");

pub const TextLayoutResolver = text_layout.TextLayoutResolver;
pub const TextLabel = text_layout.TextLabel;
pub const LabelPlacement = text_layout.LabelPlacement;
pub const LabelCategory = text_layout.LabelCategory;
pub const LabelPriority = text_layout.LabelPriority;

pub fn to_layout(col: Color) text_layout.Color {
    return .{ .r = col.r, .g = col.g, .b = col.b, .a = col.a };
}

pub const SoundEffectKind = audio_mod.SoundEffectKind;
pub const Sound = audio_mod.Sound;
pub const Soundtrack = audio_mod.Soundtrack;
pub const AudioBridge = audio_mod.AudioBridge;
pub const SaveManager = save_mod.SaveManager;
pub const SaveMetadata = save_mod.SaveMetadata;
pub const SaveSlotInfo = save_mod.SaveSlotInfo;
pub const menu_mod = @import("menu.zig");
pub const GameMenu = menu_mod.GameMenu;

const RenderFrame = display_mod.RenderFrame;
const RenderWaypoint = display_mod.RenderWaypoint;
const RenderHotspot = display_mod.RenderHotspot;
const RenderEntity = display_mod.RenderEntity;
/// The one smoothed frame (D-312). It lives here rather than in each window because a frame is
/// tens of kilobytes and a browser module builds its window on a small stack. Only a window a
/// host feeds a tick fraction writes it, and a process has one such window (the desktop
/// session's, or the browser runtime's), so no two windows share it.
var motion_frame: RenderFrame = undefined;
const RenderInventoryItem = display_mod.RenderInventoryItem;
const WaypointId = display_mod.WaypointId;
const EntityId = display_mod.EntityId;

/// A key code, as SDL numbers keys (`SDL_Keycode` is a 32-bit signed integer). Named here so
/// key bindings and the browser build need no SDL (D-097).
pub const Keycode = i32;

/// SDL's codes for the named keys the state inspector reads (D-059), so its key handling
/// compiles in the browser build too (D-097). A test checks each against SDL.
pub const Keys = struct {
    pub const right: Keycode = 0x4000004F;
    pub const left: Keycode = 0x40000050;
    pub const home: Keycode = 0x4000004A;
    pub const enter: Keycode = 13;
    pub const kp_enter: Keycode = 0x40000058;
    pub const backspace: Keycode = 8;
    pub const tab: Keycode = 9;
    pub const escape: Keycode = 27;
    pub const up: Keycode = 0x40000052;
    pub const down: Keycode = 0x40000051;
};

/// The key code of a letter or digit key, which SDL numbers by its lowercase ASCII value. Lets
/// a theme's bindings compile in the browser build, which has no SDL (D-097).
pub fn key(comptime ch: u8) Keycode {
    comptime std.debug.assert(std.ascii.isLower(ch) or std.ascii.isDigit(ch));
    return ch;
}

/// SDL, for the desktop build, translated from `sdl.h` by build.zig. The browser build has no
/// SDL headers; it gets an empty namespace, so a drawing path that reached for SDL fails to
/// compile there by name (D-097).
pub const c = if (builtin.os.tag == .freestanding) struct {} else @import("sdl");

fn sdl_audio_callback(userdata: ?*anyopaque, stream: [*c]u8, len: c_int) callconv(.c) void {
    const bridge: *audio_mod.AudioBridge = @ptrCast(@alignCast(userdata orelse return));
    if (len <= 0) return;
    const sample_count = @divExact(@as(usize, @intCast(len)), @sizeOf(i16));
    const samples = @as([*]i16, @ptrCast(@alignCast(stream)))[0..sample_count];
    bridge.render_samples(samples);
}

/// The shared canvas colour (P36-02, D-097).
pub const Color = canvas_mod.Color;
pub const Canvas = canvas_mod.Canvas;

pub const Point = struct {
    x: i32,
    y: i32,
};

/// Classic adventure game interaction verbs (P7-02, D-009).
pub const AdventureVerb = enum(u8) {
    walk = 0,
    look_at = 1,
    talk_to = 2,
    pick_up = 3,
    use_with = 4,

    pub fn label(self: AdventureVerb) []const u8 {
        return switch (self) {
            .walk => "WALK",
            .look_at => "LOOK",
            .talk_to => "TALK",
            .pick_up => "TAKE",
            .use_with => "USE",
        };
    }

    /// The verb as it reads in a sentence ("Talk to the Clerk").
    pub fn word(self: AdventureVerb) []const u8 {
        return switch (self) {
            .walk => "Walk to",
            .look_at => "Look at",
            .talk_to => "Talk to",
            .pick_up => "Take",
            .use_with => "Use",
        };
    }

    pub fn next(self: AdventureVerb) AdventureVerb {
        const val = @intFromEnum(self);
        return @enumFromInt((val + 1) % 5);
    }
};

pub const UserAction = union(enum) {
    none,
    quit,
    walk_player: WaypointId,
    examine_hotspot: usize, // Hotspot index (P7-01, D-009)
    interact_actor: struct {
        verb: AdventureVerb,
        actor_index: usize,
    },
    interact_hotspot: struct {
        verb: AdventureVerb,
        hotspot_index: usize,
    },
    /// Custom verb from an active `verbset` (P68-01, D-319).
    interact_actor_custom: struct {
        verb_index: u8,
        actor_index: usize,
    },
    interact_hotspot_custom: struct {
        verb_index: u8,
        hotspot_index: usize,
    },
    dialogue_choice: u8, // Index of selected dialogue option (P7-04, D-009)
    dismiss_dialogue,
    toggle_pause,
    /// The ending card's Undo (P76-07, D-390): the host restores the run before the last move.
    undo,
    step_tick,
    speed_slower,
    speed_faster,
    rewind,
    scrub_to_tick: u64, // Interactive time-travel timeline scrubber (P9-02, D-011)
    repl_command: struct {
        buf: [128]u8,
        len: usize,
    }, // Live interactive REPL console command (P9-03, D-011)
    toggle_debug,
    toggle_console,
    /// A line submitted from the command bar (P26-03, D-057); the host interprets it.
    typed_command: struct {
        buf: [128]u8,
        len: usize,
    },
    /// A key the host bound through its `Theme` (P32-02c, D-039); the value is the binding's
    /// `action`, whose meaning only the host knows.
    custom: u16,
    /// The key of the script's `button` with this index (P50-24, D-221); the host presses it.
    press_button: u8,
    // P11-03: Two-operand inventory combining & in-hand actions (D-008, D-009, D-013)
    combine_inventory_items: struct {
        primary_index: usize,
        secondary_index: usize,
    },
    use_inventory_on_actor: struct {
        item_index: usize,
        actor_index: usize,
    },
    use_inventory_on_hotspot: struct {
        item_index: usize,
        hotspot_index: usize,
    },
    /// Actor-as-tool two-object USE (`Usable(<Actor>)`, P68-04, D-322).
    use_actor_on_hotspot: struct {
        tool_actor: display_mod.EntityId,
        hotspot_index: usize,
    },
    use_actor_on_actor: struct {
        tool_actor: display_mod.EntityId,
        target_actor_index: usize,
    },
    use_actor_on_inventory: struct {
        tool_actor: display_mod.EntityId,
        item_index: usize,
    },
    // The game menu (P76-02, D-384): opened or closed, and what a row picks. `save_slot` 0 is
    // the menu's first slot, which F5 and F9 (`quick_save`, `quick_load`) also use.
    toggle_menu,
    restart,
    toggle_sound,
    /// A volume on the menu's Sound page moved; the synthesizer already has it (P76-03, D-385).
    set_volume,
    save_slot: u8,
    load_slot: u8,
    quick_save,
    quick_load,
    // P21-01: Multi-character party coordination & item transfer (D-025)
    switch_party_member: usize,
    transfer_inventory_item: struct {
        item_index: usize,
        target_party_index: usize,
    },
    interact_inventory: struct {
        verb: AdventureVerb,
        item_index: usize,
    },
    // P22-02, P69-01: Distaff note input for musical drafts (D-029). Degree 0 = C .. 7 = C5.
    play_note: u8,
    clear_distaff,
};

pub const DEFAULT_WIDTH: i32 = 1280;
pub const DEFAULT_HEIGHT: i32 = 720;

pub const WAYPOINT_SCREEN_RADIUS = 16;
pub const ACTOR_SCREEN_RADIUS = 18;
pub const HOTSPOT_SCREEN_RADIUS = 22;
/// Half the size of the marker a prop without art is drawn as. Proof tests keep the whole
/// marker above the message band (D-124).
pub const PROP_MARKER_HALF: i32 = 16;

/// Maps simulation discrete spatial coordinates to screen canvas coordinates.
pub fn world_to_screen(world_x: i32, world_y: i32, screen_w: i32, screen_h: i32) Point {
    // Proportional scaling: 1280x720 gives wide breathing room while preserving 960x540 coordinates
    const center_x = @divTrunc(screen_w, 2);
    const center_y = @divTrunc(screen_h, 2) + 20;
    const scale_x: i32 = if (screen_w >= 1200) 18 else 14;
    const scale_y: i32 = if (screen_h >= 700) 12 else 10;
    const span_x: i32 = if (screen_w >= 1200) 360 else 280;
    return .{
        .x = center_x - span_x + world_x * scale_x,
        .y = center_y + world_y * scale_y,
    };
}

test "D-199: art_to_world inverts world_to_screen within half a unit" {
    const spatial = @import("../spatial.zig");
    var y: u32 = 0;
    while (y < 180) : (y += 7) {
        var x: u32 = 0;
        while (x < 320) : (x += 5) {
            const w = spatial.art_to_world(x, y);
            const p = world_to_screen(w.x, w.y, 1280, 720);
            const fx: i32 = @intCast(x * 4 + 2);
            const fy: i32 = @intCast(y * 4 + 2);
            try std.testing.expect(@abs(p.x - fx) <= @divTrunc(spatial.WORLD_UNIT_X, 2));
            try std.testing.expect(@abs(p.y - fy) <= @divTrunc(spatial.WORLD_UNIT_Y, 2));
        }
    }
}

/// Hit-tests screen coordinates against visible waypoint anchors.
pub fn hit_test_waypoint(
    screen_x: i32,
    screen_y: i32,
    waypoints: []const RenderWaypoint,
    screen_w: i32,
    screen_h: i32,
) ?WaypointId {
    for (waypoints) |wp| {
        const pt = world_to_screen(wp.x, wp.y, screen_w, screen_h);
        const dx: i64 = screen_x - pt.x;
        const dy: i64 = screen_y - pt.y;
        const dist_sq = dx * dx + dy * dy;
        const hit_radius: i64 = WAYPOINT_SCREEN_RADIUS + 14;
        if (dist_sq <= hit_radius * hit_radius) {
            return wp.id;
        }
    }
    return null;
}

/// Finds the nearest waypoint in the active scene to a given screen coordinate.
pub fn find_nearest_waypoint(
    screen_x: i32,
    screen_y: i32,
    waypoints: []const RenderWaypoint,
    screen_w: i32,
    screen_h: i32,
) ?WaypointId {
    if (waypoints.len == 0) return null;
    var nearest_id: ?WaypointId = null;
    var min_dist_sq: i64 = std.math.maxInt(i64);

    for (waypoints) |wp| {
        const pt = world_to_screen(wp.x, wp.y, screen_w, screen_h);
        const dx: i64 = screen_x - pt.x;
        const dy: i64 = screen_y - pt.y;
        const dist_sq = dx * dx + dy * dy;
        if (dist_sq < min_dist_sq) {
            min_dist_sq = dist_sq;
            nearest_id = wp.id;
        }
    }
    return nearest_id;
}

pub const EntityScreenLayout = struct {
    pos: Point,
    label_y: i32,
    status_y: i32,
};

/// Computes screen position and non-overlapping label layout for an entity,
/// applying visual standoff separation and vertical staggering when multiple
/// actors occupy the same waypoint or proximity cluster (D-008, D-012).
pub fn get_entity_screen_layout(
    idx: usize,
    entities: []const RenderEntity,
    screen_w: i32,
    screen_h: i32,
) EntityScreenLayout {
    const base = world_to_screen(entities[idx].x, entities[idx].y, screen_w, screen_h);

    var cluster_rank: usize = 0;
    var cluster_total: usize = 0;

    for (entities, 0..) |other, j| {
        const other_base = world_to_screen(other.x, other.y, screen_w, screen_h);
        const dx = base.x - other_base.x;
        const dy = base.y - other_base.y;
        if (dx * dx + dy * dy < 32 * 32) {
            if (j < idx) cluster_rank += 1;
            cluster_total += 1;
        }
    }

    if (cluster_total <= 1) {
        return .{
            .pos = base,
            .label_y = base.y - ACTOR_SCREEN_RADIUS - 16,
            .status_y = base.y + ACTOR_SCREEN_RADIUS + 4,
        };
    }

    // Distribute entities in the cluster with generous spacing and staggered labels
    if (cluster_total == 2) {
        if (cluster_rank == 0) {
            return .{
                .pos = .{ .x = base.x - 30, .y = base.y + 6 },
                .label_y = base.y - ACTOR_SCREEN_RADIUS - 16,
                .status_y = base.y + ACTOR_SCREEN_RADIUS + 4,
            };
        } else {
            return .{
                .pos = .{ .x = base.x + 30, .y = base.y - 12 },
                .label_y = base.y - ACTOR_SCREEN_RADIUS - 32, // Staggered higher
                .status_y = base.y + ACTOR_SCREEN_RADIUS + 18, // Staggered lower
            };
        }
    } else {
        // 3 or more: fan out horizontally and vertically
        const offset: i32 = @as(i32, @intCast(cluster_rank)) * 36 - @as(i32, @intCast(cluster_total - 1)) * 18;
        const y_offset: i32 = if (cluster_rank % 2 == 1) -14 else 6;
        const label_offset: i32 = if (cluster_rank % 2 == 1) -32 else -16;
        const status_offset: i32 = if (cluster_rank % 2 == 1) 18 else 4;
        return .{
            .pos = .{ .x = base.x + offset, .y = base.y + y_offset },
            .label_y = base.y - ACTOR_SCREEN_RADIUS + label_offset,
            .status_y = base.y + ACTOR_SCREEN_RADIUS + status_offset,
        };
    }
}

pub fn get_entity_screen_pos(
    idx: usize,
    entities: []const RenderEntity,
    screen_w: i32,
    screen_h: i32,
) Point {
    return get_entity_screen_layout(idx, entities, screen_w, screen_h).pos;
}

/// The screen box of `entity`'s declared sprite standing on `pt` (P46-03, D-155): the frame's
/// bottom edge on the spot, centred across it. Null when the entity has no sprite. Drawing,
/// hit tests, and the hover outline all use it, so what a click reaches is what is drawn.
pub fn sprite_box(art: ?*const image_mod.Art, entity: EntityId, pt: Point) ?Rect {
    const a = art orelse return null;
    // A declared area is the prop's region on the art, wherever its spot is (D-158).
    if (a.area_for(entity)) |area| return area_rect(area);
    const sprite = a.sprite_for(entity) orelse return null;
    const img = a.images[sprite.image];
    const w: i32 = @as(i32, img.frame_width) * image_mod.SCALE;
    const h: i32 = @as(i32, img.frame_height) * image_mod.SCALE;
    return .{ .x = pt.x - @divTrunc(w, 2), .y = pt.y - h, .w = w, .h = h };
}

/// What a thing shows (P48-11, D-181): the look its `Looks` fact names, else its sprite.
pub const Shown = struct {
    image: u16,
    animations: [image_mod.ANIM_COUNT][]const image_mod.Step,
    mirror: image_mod.MirrorSet = 0,

    pub fn frame_at(self: Shown, anim: image_mod.Anim, clock: u64) u16 {
        return image_mod.frame_in(self.animations, anim, clock);
    }

    /// The frame a pose shows at display frame `clock`, and whether it is drawn flipped (D-281).
    pub fn posed(self: Shown, pose: image_mod.Pose, clock: u64) struct { frame: u16, mirror: bool } {
        const p = image_mod.pick(self.animations, self.mirror, pose);
        return .{ .frame = image_mod.frame_in(self.animations, p.anim, clock), .mirror = p.mirror };
    }
};

pub fn shown_for(art: ?*const image_mod.Art, frame: *const RenderFrame, entity: EntityId) ?Shown {
    const a = art orelse return null;
    if (display_mod.look_of(frame, entity)) |name| {
        if (a.look_named(name)) |look| return .{ .image = look.image, .animations = look.animations, .mirror = look.mirror };
    }
    const sprite = a.sprite_for(entity) orelse return null;
    return .{ .image = sprite.image, .animations = sprite.animations, .mirror = sprite.mirror };
}

/// The screen box of `entity` as drawn by its active look, area, or sprite (P48-25, D-181),
/// lifted or sunk by its height (D-309).
pub fn shown_box(art: ?*const image_mod.Art, frame: *const RenderFrame, entity: EntityId, pt: Point) ?Rect {
    const box = floor_box(art, frame, entity, pt) orelse return null;
    return lifted(box, drawn_lift(art, frame, entity, pt));
}

/// `shown_box` standing on the floor: the box a height moves, whose bottom is the row the
/// thing's feet stand on, which depth and layers read (D-309).
pub fn floor_box(art: ?*const image_mod.Art, frame: *const RenderFrame, entity: EntityId, pt: Point) ?Rect {
    const a = art orelse return null;
    if (a.area_for(entity)) |area| return area_rect(area);
    const shown = shown_for(a, frame, entity) orelse return null;
    const img = a.images[shown.image];
    const w: i32 = @as(i32, img.frame_width) * image_mod.SCALE;
    const h: i32 = @as(i32, img.frame_height) * image_mod.SCALE;
    return .{ .x = pt.x - @divTrunc(w, 2), .y = pt.y - h, .w = w, .h = h };
}

fn shown_anchor_bottom(art: *const image_mod.Art, frame: *const RenderFrame, entity: EntityId, pt: Point) Point {
    if (shown_for(art, frame, entity)) |shown| {
        if (art.area_for(entity)) |area| {
            const img = art.images[shown.image];
            const r = area_rect(area);
            const w: i32 = @as(i32, img.frame_width) * image_mod.SCALE;
            const h: i32 = @as(i32, img.frame_height) * image_mod.SCALE;
            return .{ .x = r.x + @divTrunc(w, 2), .y = r.y + h };
        }
        return pt;
    }
    if (art.area_for(entity)) |area| {
        const r = area_rect(area);
        return .{ .x = r.x + @divTrunc(r.w, 2), .y = r.y + r.h };
    }
    return pt;
}

/// Where a part of `host` hangs, and the box its sprite takes (D-181): its frame's bottom edge
/// centred on the host's drawn bottom centre moved by the part's offset in art pixels.
pub fn part_box(art: *const image_mod.Art, part: image_mod.Part, image: u16, host_bottom: Point) Rect {
    return part_box_at(art, part, image, host_bottom, 100);
}

/// `part_box` for a host drawn at `pct` percent (D-280): the part's size and offset scale with
/// its host.
pub fn part_box_at(art: *const image_mod.Art, part: image_mod.Part, image: u16, host_bottom: Point, pct: u16) Rect {
    const img = art.images[image];
    const w = scaled_px(img.frame_width, pct);
    const h = scaled_px(img.frame_height, pct);
    const x = host_bottom.x + scaled_offset(part.dx, pct);
    const y = host_bottom.y + scaled_offset(part.dy, pct);
    return .{ .x = x - @divTrunc(w, 2), .y = y - h, .w = w, .h = h };
}

/// `n` art pixels on screen at `pct` percent of the 4x scale, rounded, at least one pixel.
/// At 100 it is exactly `n * SCALE`, so an unscaled scene draws as before (D-280).
pub fn scaled_px(n: u16, pct: u16) i32 {
    if (pct == 100) return @as(i32, n) * image_mod.SCALE;
    return @max(1, @divTrunc(@as(i32, n) * image_mod.SCALE * pct + 50, 100));
}

fn scaled_offset(n: i16, pct: u16) i32 {
    const v = @as(i32, n) * image_mod.SCALE * pct;
    return if (v >= 0) @divTrunc(v + 50, 100) else -@divTrunc(-v + 50, 100);
}

/// The size, in percent, of a person whose feet stand at screen point `feet` in `frame`'s
/// scene (P60-03, D-280): the scale of a walk area their feet stand in (P62-03, D-297), else
/// the scene's scaler's size for that art row, or 100 with neither.
pub fn person_percent(art: ?*const image_mod.Art, frame: *const RenderFrame, feet: Point) u16 {
    const a = art orelse return 100;
    return walk_area_mod.scene_percent(a, frame.scene_entity, @divFloor(feet.x, image_mod.SCALE), @divFloor(feet.y - 1, image_mod.SCALE));
}

/// The screen box of a person as drawn (D-280): `shown_box` at the size their feet give,
/// lifted or sunk by their height (D-309).
pub fn actor_box(art: ?*const image_mod.Art, frame: *const RenderFrame, entity: EntityId, pt: Point) ?Rect {
    const box = actor_floor_box(art, frame, entity, pt) orelse return null;
    return lifted(box, drawn_lift(art, frame, entity, pt));
}

/// `actor_box` standing on the floor, its bottom on the feet's row (D-309).
pub fn actor_floor_box(art: ?*const image_mod.Art, frame: *const RenderFrame, entity: EntityId, pt: Point) ?Rect {
    const a = art orelse return null;
    if (a.area_for(entity)) |area| return area_rect(area);
    const shown = shown_for(a, frame, entity) orelse return null;
    const img = a.images[shown.image];
    const pct = person_percent(art, frame, pt);
    const w = scaled_px(img.frame_width, pct);
    const h = scaled_px(img.frame_height, pct);
    return .{ .x = pt.x - @divTrunc(w, 2), .y = pt.y - h, .w = w, .h = h };
}

/// How far above the floor `entity` is drawn, in screen pixels, negative below it (P64-03,
/// D-309): its `Raised` or `Lowered` fact, else, for a person, the height of the walk area its
/// feet at screen point `feet` stand in. The height is in room art pixels and does not scale
/// with the person, since a ledge is as high as the backdrop paints it. Only a thing drawn by
/// a sprite or look moves; a prop painted into the backdrop stays where it is painted.
pub fn drawn_lift(art: ?*const image_mod.Art, frame: *const RenderFrame, entity: EntityId, feet: Point) i32 {
    const a = art orelse return 0;
    if (shown_for(a, frame, entity) == null) return 0;
    const height: i16 = display_mod.height_of(frame, entity) orelse blk: {
        const person = for (frame.entities[0..frame.entity_count]) |e| {
            if (e.entity == entity) break true;
        } else false;
        if (!person) break :blk 0;
        break :blk walk_area_mod.scene_height(a, frame.scene_entity, @divFloor(feet.x, image_mod.SCALE), @divFloor(feet.y - 1, image_mod.SCALE));
    };
    return @as(i32, height) * image_mod.SCALE;
}

/// `box` drawn `lift` screen pixels above the floor (D-309). Sunk below it, the box moves down
/// and is cut at its old bottom, the feet's row, so only what stands above the floor shows.
pub fn lifted(box: Rect, lift: i32) Rect {
    if (lift >= 0) return .{ .x = box.x, .y = box.y - lift, .w = box.w, .h = box.h };
    return .{ .x = box.x, .y = box.y - lift, .w = box.w, .h = @max(0, box.h + lift) };
}

/// `lifted` for a box cut at `floor`, a row that need not be its own bottom: a part hangs
/// from its host and is cut at the host's feet (D-309).
pub fn lifted_to(box: Rect, lift: i32, floor: i32) Rect {
    const y = box.y - lift;
    if (lift >= 0) return .{ .x = box.x, .y = y, .w = box.w, .h = box.h };
    return .{ .x = box.x, .y = y, .w = box.w, .h = @max(0, @min(box.h, floor - y)) };
}

/// The bottom centre of a thing as drawn: its sprite box's when it has one, else its spot.
pub fn drawn_bottom(art: ?*const image_mod.Art, entity: EntityId, pt: Point) Point {
    if (sprite_box(art, entity, pt)) |box| return .{ .x = box.x + @divTrunc(box.w, 2), .y = box.y + box.h };
    return pt;
}

/// Whether `entity` is attached to a host. A part is drawn on its host and clicked as it
/// (D-181), so it is neither drawn nor hit on its own spot.
pub fn is_part(art: ?*const image_mod.Art, entity: EntityId) bool {
    const a = art orelse return false;
    return a.part_for(entity) != null;
}

/// Whether a click at (x, y) lands on one of `host`'s parts, drawn from their active look or sprite.
fn hits_part_in(art: ?*const image_mod.Art, frame: ?*const RenderFrame, host: EntityId, pt: Point, x: i32, y: i32, pct: u16) bool {
    const a = art orelse return false;
    const bottom = if (frame) |f| shown_anchor_bottom(a, f, host, pt) else drawn_bottom(art, host, pt);
    // Parts rise and sink with their host and are cut at its feet (D-309).
    const lift: i32 = if (frame) |f| drawn_lift(art, f, host, pt) else 0;
    for (a.parts) |part| {
        if (part.host != host) continue;
        const img_idx = if (frame) |f| (shown_for(a, f, part.entity) orelse continue).image else (a.sprite_for(part.entity) orelse continue).image;
        if (lifted_to(part_box_at(a, part, img_idx, bottom, pct), lift, bottom.y).contains(x, y)) return true;
    }
    return false;
}

/// An area on screen: art pixels at the 4x scale (D-152).
pub fn area_rect(area: image_mod.Area) Rect {
    const s: i32 = image_mod.SCALE;
    return .{ .x = @as(i32, area.x) * s, .y = @as(i32, area.y) * s, .w = @as(i32, area.w) * s, .h = @as(i32, area.h) * s };
}

/// Where a walk to a prop aims: its walk-to point (D-295), else the foot of its area, so the
/// player stands before the painted door rather than at a spot the art does not show; else its
/// spot. `SpatialSystem.prop_reach` measures the same, for typed commands and the browser.
pub fn prop_anchor(art: ?*const image_mod.Art, hs: RenderHotspot, screen_w: i32, screen_h: i32) Point {
    if (art) |a| if (a.walk_to_for(hs.entity)) |w| {
        const sc: i32 = image_mod.SCALE;
        return .{ .x = @as(i32, w.at.x) * sc + @divTrunc(sc, 2), .y = @as(i32, w.at.y) * sc + @divTrunc(sc, 2) };
    };
    if (art) |a| if (a.area_for(hs.entity)) |area| {
        const r = area_rect(area);
        return .{ .x = r.x + @divTrunc(r.w, 2), .y = r.y + r.h };
    };
    return world_to_screen(hs.x, hs.y, screen_w, screen_h);
}

/// Hit-tests screen coordinates against visible actors (P7-02). A person drawn as a declared
/// sprite is hit anywhere in its frame as well as at the disc on its spot (P46-05).
pub fn hit_test_actor(
    screen_x: i32,
    screen_y: i32,
    entities: []const RenderEntity,
    screen_w: i32,
    screen_h: i32,
    art: ?*const image_mod.Art,
) ?usize {
    return hit_test_actor_impl(screen_x, screen_y, entities, null, screen_w, screen_h, art);
}

/// Frame-aware actor hit test honoring active `Looks` facts for both hosts and parts (P48-25).
pub fn hit_test_actor_in(
    screen_x: i32,
    screen_y: i32,
    frame: *const RenderFrame,
    screen_w: i32,
    screen_h: i32,
    art: ?*const image_mod.Art,
) ?usize {
    return hit_test_actor_impl(screen_x, screen_y, frame.entities[0..frame.entity_count], frame, screen_w, screen_h, art);
}

fn hit_test_actor_impl(
    screen_x: i32,
    screen_y: i32,
    entities: []const RenderEntity,
    frame: ?*const RenderFrame,
    screen_w: i32,
    screen_h: i32,
    art: ?*const image_mod.Art,
) ?usize {
    for (entities, 0..) |e, idx| {
        if (is_part(art, e.entity)) continue;
        if (frame) |f| if (is_unseen_player(f, e.entity)) continue;
        const pt = get_entity_screen_pos(idx, entities, screen_w, screen_h);
        // A sprite or active look answers anywhere in its frame and still at the disc on its spot
        // below it; its parts answer as it does (D-181).
        // A person in a scene with a scaler is hit where it is drawn, at its size (D-280).
        const box_opt = if (frame) |f| actor_box(art, f, e.entity, pt) else sprite_box(art, e.entity, pt);
        if (box_opt) |box| {
            if (box.contains(screen_x, screen_y)) return idx;
        }
        const pct: u16 = if (frame) |f| person_percent(art, f, pt) else 100;
        if (hits_part_in(art, frame, e.entity, pt, screen_x, screen_y, pct)) return idx;
        // The disc rises with a raised person; a sunk one keeps it at the feet (D-309).
        const disc_y = pt.y - if (frame) |f| @max(0, drawn_lift(art, f, e.entity, pt)) else 0;
        const dx: i64 = screen_x - pt.x;
        const dy: i64 = screen_y - disc_y;
        const dist_sq = dx * dx + dy * dy;
        const hit_radius: i64 = ACTOR_SCREEN_RADIUS + 8;
        if (dist_sq <= hit_radius * hit_radius) {
            return idx;
        }
    }
    return null;
}

/// Hit-tests screen coordinates against visible scene hotspots (P7-01, D-009). A prop drawn as
/// a declared sprite is hit anywhere in its frame (P46-05).
pub fn hit_test_hotspot(
    screen_x: i32,
    screen_y: i32,
    hotspots: []const RenderHotspot,
    screen_w: i32,
    screen_h: i32,
    art: ?*const image_mod.Art,
) ?usize {
    return hit_test_hotspot_impl(screen_x, screen_y, hotspots, null, screen_w, screen_h, art);
}

/// Frame-aware hotspot hit test honoring active `Looks` facts for both props and parts (P48-25).
pub fn hit_test_hotspot_in(
    screen_x: i32,
    screen_y: i32,
    frame: *const RenderFrame,
    screen_w: i32,
    screen_h: i32,
    art: ?*const image_mod.Art,
) ?usize {
    return hit_test_hotspot_impl(screen_x, screen_y, frame.hotspots[0..frame.hotspot_count], frame, screen_w, screen_h, art);
}

fn hit_test_hotspot_impl(
    screen_x: i32,
    screen_y: i32,
    hotspots: []const RenderHotspot,
    frame: ?*const RenderFrame,
    screen_w: i32,
    screen_h: i32,
    art: ?*const image_mod.Art,
) ?usize {
    for (hotspots, 0..) |hs, idx| {
        if (is_part(art, hs.entity)) continue;
        const pt = world_to_screen(hs.x, hs.y, screen_w, screen_h);
        // An area is the prop's whole target, since its spot may lie away from the painted
        // region; a sprite answers in its frame and still at the disc on its spot (D-158).
        if (art) |a| if (a.area_for(hs.entity)) |area| {
            const lift: i32 = if (frame) |f| drawn_lift(art, f, hs.entity, pt) else 0;
            if (lifted(area_rect(area), lift).contains(screen_x, screen_y)) return idx;
            if (hits_part_in(art, frame, hs.entity, pt, screen_x, screen_y, 100)) return idx;
            continue;
        };
        if (hits_part_in(art, frame, hs.entity, pt, screen_x, screen_y, 100)) return idx;
        const box_opt = if (frame) |f| shown_box(art, f, hs.entity, pt) else sprite_box(art, hs.entity, pt);
        if (box_opt) |box| {
            if (box.contains(screen_x, screen_y)) return idx;
        }
        const disc_y = pt.y - if (frame) |f| @max(0, drawn_lift(art, f, hs.entity, pt)) else 0;
        const dx: i64 = screen_x - pt.x;
        const dy: i64 = screen_y - disc_y;
        const dist_sq = dx * dx + dy * dy;
        const hit_radius: i64 = HOTSPOT_SCREEN_RADIUS + 8;
        if (dist_sq <= hit_radius * hit_radius) {
            return idx;
        }
    }
    return null;
}

/// Hit-tests screen coordinates against the 5 classic adventure verb buttons (P7-02).
/// The timeline bar along the top (P9-02, D-011): from x 20 to 20 pixels short of the right
/// edge, y 50 to 74.
pub fn on_timeline(screen_x: i32, screen_y: i32, screen_w: i32) bool {
    return screen_y >= 50 and screen_y <= 74 and screen_x >= 20 and screen_x <= screen_w - 20;
}

/// Where the typed-command bar (P26-03, D-057) is drawn: in the bottom strip under the verb bar
/// (D-334), the strip the developer HUD's key help uses when no bar shows. A click on it is
/// tested before the ground (D-296).
pub const COMMAND_STRIP_H: i32 = 44;
pub fn get_command_bar_rect(screen_w: i32, screen_h: i32) Rect {
    const h: i32 = 28;
    return .{ .x = 20, .y = screen_h - COMMAND_STRIP_H + @divTrunc(COMMAND_STRIP_H - h, 2), .w = screen_w - 40, .h = h };
}

/// What the empty command bar shows, dimmed, until the player types (D-334).
pub const COMMAND_PLACEHOLDER = "Type a command and press Enter   (Esc leaves, Up/Down history, Tab completes)";

/// The tick a click on the timeline bar scrubs to, or null off the bar or with no history.
/// Integer arithmetic: the tick is the click's share of the bar, rounded down.
pub fn hit_test_timeline(screen_x: i32, screen_y: i32, screen_w: i32, max_tick: u64) ?u64 {
    if (max_tick == 0 or !on_timeline(screen_x, screen_y, screen_w)) return null;
    const rel: u64 = @intCast(screen_x - 20);
    const width: u64 = @intCast(screen_w - 40);
    return @min(max_tick, rel * max_tick / width);
}

/// Hit-tests screen coordinates against `count` verb bar buttons starting at x=20 (P68-01).
pub fn hit_test_verb_slot(screen_x: i32, screen_y: i32, screen_h: i32, count: usize) ?u8 {
    const y_start = bar_band_top(screen_h);
    const btn_h = BAR_BAND_H;
    const btn_w = 68;
    const spacing = 6;

    if (screen_y < y_start or screen_y > y_start + btn_h) return null;

    var i: usize = 0;
    while (i < count) : (i += 1) {
        const btn_x = 20 + @as(i32, @intCast(i)) * (btn_w + spacing);
        if (screen_x >= btn_x and screen_x <= btn_x + btn_w) {
            return @intCast(i);
        }
    }
    return null;
}

pub fn hit_test_verb_button(screen_x: i32, screen_y: i32, screen_h: i32) ?AdventureVerb {
    const slot = hit_test_verb_slot(screen_x, screen_y, screen_h, 5) orelse return null;
    return @enumFromInt(slot);
}

/// Hit-tests screen coordinates against visible inventory tray items (P7-03, D-007).
/// Where the item tray starts on the verb bar row, right of the five verb buttons and "ITEMS:".
pub const INVENTORY_X: i32 = 480;

/// One item box in the tray: its rectangle, its label, and the text scale it is drawn at.
pub const InventorySlot = struct { x: i32, w: i32, label: []const u8, scale: i32 };

/// Lays the item tray out to fit between `INVENTORY_X` and the right edge of the window.
/// Drawing and clicking share this one layout, so a box is clicked where it is drawn. Labels
/// shrink to scale 1 when the scale 2 row would overflow, then are cut short (the full name
/// still shows in the action sentence), so every carried item stays on screen and clickable.
pub fn inventory_layout(screen_w: i32, inventory: []const RenderInventoryItem, out: []InventorySlot) []InventorySlot {
    const n = @min(inventory.len, out.len);
    if (n == 0) return out[0..0];
    const avail = screen_w - INVENTORY_X - 12;
    const gap: i32 = 6;
    var scale: i32 = 2;
    var pad: i32 = 24;
    var total: i32 = 0;
    for (inventory[0..n]) |item| total += font.text_width(words(item.get_name()), 2) + pad + gap;
    if (total > avail) {
        scale = 1;
        pad = 20;
    }
    // At the smaller scale, cap each label so the whole row fits; the cap never drops below
    // three characters so a box still names something.
    const per_box = @divTrunc(avail, @as(i32, @intCast(n))) - pad - gap;
    const max_chars: usize = @intCast(@max(3, @divTrunc(per_box, font.char_width(scale))));
    var x: i32 = INVENTORY_X;
    for (inventory[0..n], 0..) |item, i| {
        const full = words(item.get_name());
        const label = if (scale == 1 and font.char_count(full) > max_chars) font.prefix_chars(full, max_chars) else full;
        const w = font.text_width(label, scale) + pad;
        out[i] = .{ .x = x, .w = w, .label = label, .scale = scale };
        x += w + gap;
    }
    return out[0..n];
}

/// The top of the message band at its tallest (D-099, D-124): four rows over the old command bar row (D-334),
/// 504 pixels at 1280x720. Proof art, marks, people, and labels stay above it, which both
/// golden tests check (P43-05).
pub fn message_band_top(screen_h: i32) i32 {
    return band.top(screen_h);
}

/// The bottom of that band, 582 pixels at 1280x720: where the command bar started before it moved
/// under the verb bar (D-334). The rule keeps it, so where art may go did not change.
pub fn message_band_bottom(screen_h: i32) i32 {
    return band.bottom(screen_h);
}

/// The band of the verb bar row that takes clicks on verbs and items: from 78 above the
/// bottom, `BAR_BAND_H` tall.
pub const BAR_BAND_H: i32 = 26;
pub fn bar_band_top(screen_h: i32) i32 {
    return screen_h - 78;
}

pub fn hit_test_inventory_item(screen_x: i32, screen_y: i32, screen_w: i32, screen_h: i32, inventory: []const RenderInventoryItem) ?usize {
    const bar_y = bar_band_top(screen_h);
    if (screen_y < bar_y or screen_y > bar_y + BAR_BAND_H) return null;
    var slots: [8]InventorySlot = undefined;
    for (inventory_layout(screen_w, inventory, &slots), 0..) |slot, idx| {
        if (screen_x >= slot.x and screen_x <= slot.x + slot.w) return idx;
    }
    return null;
}

pub const Rect = struct {
    x: i32,
    y: i32,
    w: i32,
    h: i32,

    pub fn contains(self: Rect, px: i32, py: i32) bool {
        return px >= self.x and px < self.x + self.w and py >= self.y and py < self.y + self.h;
    }
};

// --- Distaff Staff HUD Geometry (P22-02, D-029) ---
// The panel sits above the verb bar on the right, clear of the verb buttons and the
// inventory tray row (both at screen_h - 78), so enabling the distaff never hides them.

pub const DISTAFF_NOTE_NAMES = [8][]const u8{ "C", "D", "E", "F", "G", "A", "B", "C5" };
const DISTAFF_PANEL_W: i32 = 336;
const DISTAFF_PANEL_H: i32 = 124;
const DISTAFF_BUTTON_W: i32 = 40;
const DISTAFF_BUTTON_H: i32 = 22;
const DISTAFF_BUTTON_STEP: i32 = 46;
const DISTAFF_BUTTON_W_8: i32 = 35;
const DISTAFF_BUTTON_STEP_8: i32 = 40;
/// Vertical gap between staff positions (one diatonic step) in pixels.
const DISTAFF_STEP_PX: i32 = 4;

pub fn get_distaff_panel_rect(screen_w: i32, screen_h: i32) Rect {
    return .{
        .x = screen_w - DISTAFF_PANEL_W - 14,
        .y = screen_h - 78 - 12 - DISTAFF_PANEL_H,
        .w = DISTAFF_PANEL_W,
        .h = DISTAFF_PANEL_H,
    };
}

pub fn get_distaff_note_button_rect(degree: u8, panel: Rect) Rect {
    return get_distaff_note_button_rect_for(degree, 7, panel);
}

pub fn get_distaff_note_button_rect_for(degree: u8, slots: u8, panel: Rect) Rect {
    const button_w = if (slots >= 8) DISTAFF_BUTTON_W_8 else DISTAFF_BUTTON_W;
    const button_step = if (slots >= 8) DISTAFF_BUTTON_STEP_8 else DISTAFF_BUTTON_STEP;
    return .{
        .x = panel.x + 10 + @as(i32, degree) * button_step,
        .y = panel.y + panel.h - DISTAFF_BUTTON_H - 8,
        .w = button_w,
        .h = DISTAFF_BUTTON_H,
    };
}

/// Y of the staff's bottom line (E4) inside the panel. Treble staff: lines are E G B D F.
fn distaff_staff_bottom(panel: Rect) i32 {
    return panel.y + 58;
}

/// Y of a notehead for a degree: E4 sits on the bottom line, C4 on a ledger line below, C5 in the top space.
pub fn get_distaff_note_y(degree: u8, panel: Rect) i32 {
    return distaff_staff_bottom(panel) - (@as(i32, degree) - 2) * DISTAFF_STEP_PX;
}

/// Returns the note degree under the cursor, or null. Notes beyond `reach` are not hit.
pub fn hit_test_distaff_note(mouse_x: i32, mouse_y: i32, screen_w: i32, screen_h: i32, reach: u8) ?u8 {
    return hit_test_distaff_note_slots(mouse_x, mouse_y, screen_w, screen_h, reach, if (reach >= 8) 8 else 7);
}

pub fn hit_test_distaff_note_slots(mouse_x: i32, mouse_y: i32, screen_w: i32, screen_h: i32, reach: u8, slots: u8) ?u8 {
    const panel = get_distaff_panel_rect(screen_w, screen_h);
    if (!panel.contains(mouse_x, mouse_y)) return null;
    const limit = @min(reach, @min(slots, 8));
    var d: u8 = 0;
    while (d < limit) : (d += 1) {
        if (get_distaff_note_button_rect_for(d, slots, panel).contains(mouse_x, mouse_y)) return d;
    }
    return null;
}

/// Maps the letter keys C D E F G A B and 8 to note degrees while the distaff is active.
/// These letters shadow the global d (debug) and c (console) shortcuts only in that mode;
/// F1 and the backquote remain available for both.
pub fn distaff_key_to_degree(sym: Keycode) ?u8 {
    return switch (sym) {
        c.SDLK_c => 0,
        c.SDLK_d => 1,
        c.SDLK_e => 2,
        c.SDLK_f => 3,
        c.SDLK_g => 4,
        c.SDLK_a => 5,
        c.SDLK_b => 6,
        c.SDLK_8 => 7,
        else => null,
    };
}

/// Maps SDL key symbol + modifiers to a distaff degree (`Shift+C` or `8` yields degree 7).
pub fn distaff_event_to_degree(sym: Keycode, mods: u16) ?u8 {
    if (sym == c.SDLK_c and (mods & c.KMOD_SHIFT) != 0) return 7;
    return distaff_key_to_degree(sym);
}

/// Computes screen bounding box for a party member portrait button (P21-01, D-025).
pub fn get_party_portrait_rect(idx: usize, party_count: usize, screen_w: i32) Rect {
    const slot_w: i32 = 88;
    const slot_h: i32 = 30;
    const total_w: i32 = @as(i32, @intCast(party_count)) * (slot_w + 8);
    const start_x: i32 = screen_w - 20 - total_w;
    const rx: i32 = start_x + @as(i32, @intCast(idx)) * (slot_w + 8);
    const ry: i32 = 8;
    return .{ .x = rx, .y = ry, .w = slot_w, .h = slot_h };
}

/// Hit-tests mouse coordinates against registered party member portraits (P21-01, D-025).
pub fn hit_test_party_portrait(mouse_x: i32, mouse_y: i32, party_count: usize, screen_w: i32) ?usize {
    if (party_count <= 1) return null;
    for (0..party_count) |i| {
        const r = get_party_portrait_rect(i, party_count, screen_w);
        if (mouse_x >= r.x and mouse_x <= r.x + r.w and mouse_y >= r.y and mouse_y <= r.y + r.h) {
            return i;
        }
    }
    return null;
}

pub const DIALOGUE_PORTRAIT_PX: i32 = 96;

/// Active speech balloon or branching dialogue tree (P7-04, P13-03, D-009, D-015).
pub const SpeechBalloon = struct {
    speaker: EntityId,
    speaker_pos: Point,
    /// The speaker's display name (D-077: `HarbourWarden` is stored as `Harbour Warden`).
    speaker_name: [32]u8,
    speaker_name_len: u8,
    /// A message's text or a choice set's prompt, up to 480 bytes (P74-18, D-367).
    text: [text_limits.PROMPT_TEXT]u8,
    text_len: u16,
    /// A script prompt's heading (P74-18, D-367); empty when none.
    heading: [text_limits.PROMPT_HEADING]u8 = undefined,
    heading_len: u8 = 0,
    ticks_remaining: u32,
    choices: [9][160]u8,
    choice_lens: [9]u8,
    choice_count: u8,
    scroll_offset: u8 = 0,
    portrait: [64]u8 = @splat(0),
    portrait_len: u8 = 0,

    pub fn set_portrait(self: *SpeechBalloon, maybe_name: ?[]const u8) void {
        const name = maybe_name orelse {
            self.portrait_len = 0;
            return;
        };
        const len = @min(name.len, self.portrait.len);
        @memcpy(self.portrait[0..len], name[0..len]);
        self.portrait_len = @intCast(len);
    }

    pub fn get_portrait(self: *const SpeechBalloon) []const u8 {
        return self.portrait[0..self.portrait_len];
    }

    pub fn get_speaker_name(self: *const SpeechBalloon) []const u8 {
        return self.speaker_name[0..self.speaker_name_len];
    }

    pub fn get_text(self: *const SpeechBalloon) []const u8 {
        return self.text[0..self.text_len];
    }

    pub fn get_heading(self: *const SpeechBalloon) []const u8 {
        return self.heading[0..self.heading_len];
    }

    pub fn get_choice(self: *const SpeechBalloon, idx: usize) []const u8 {
        if (idx >= self.choice_count) return "";
        return self.choices[idx][0..self.choice_lens[idx]];
    }

    pub fn visible_choice_count(self: *const SpeechBalloon) u8 {
        if (self.choice_count <= 6) return self.choice_count;
        return 6;
    }

    pub fn max_scroll_offset(self: *const SpeechBalloon) u8 {
        if (self.choice_count <= 6) return 0;
        return self.choice_count - 6;
    }
};

/// Where the dialogue panel sits and how its rows fall (D-077, D-084). The panel is centred
/// above the action sentence and verb bar (and the command bar when it shows), as wide as its
/// widest row, and grows upward with its wrapped rows.
pub const DialoguePanel = struct {
    rect: Rect,
    layout: dialogue_panel.Layout,
    /// Width of the scroll bar along the right edge when more than six choices are offered;
    /// 0 otherwise.
    scrollbar_w: i32,
};

/// The scroll bar's width; its thumb shows which of the choices are in view.
pub const SCROLLBAR_W: i32 = 14;

/// The message log's size (D-099): the three newest lines, wrapped into at most four scale-2
/// rows. A long line wraps instead of shrinking; the newest line always shows, and an older
/// one shows only if all its rows still fit.
pub const LOG_LINES: usize = 3;
/// The band's rows live in `display.band`, which the text layout reads too (P43-05).
pub const LOG_ROWS: usize = band.LOG_ROWS;
/// Under `log: fades` (P74-29, D-379) the log stays whole for ten seconds of 60 Hz display
/// frames after its newest line, then fades out over one more.
pub const LOG_SHOW_FRAMES: u64 = 600;
pub const LOG_FADE_FRAMES: u64 = 60;
pub const LOG_ROW: i32 = band.LOG_ROW;

/// One drawn row of the message log: its text and the age of the line it belongs to (0 for
/// the newest), which sets its shade.
const LogRow = struct { text: []const u8, age: usize };

/// A panel moved up by `reserve` pixels, so it stays clear of the message log, but never above
/// the timeline.
fn lift_panel(panel: DialoguePanel, reserve: i32) DialoguePanel {
    var p = panel;
    p.rect.y = @max(76, p.rect.y - reserve);
    return p;
}

/// A card centred top to bottom in a `screen_h` frame (D-376), still never above the timeline
/// and never lower than `lift_panel` would put it, so it stays clear of the log and the bars.
fn centre_panel(panel: DialoguePanel, reserve: i32, screen_h: i32) DialoguePanel {
    const lowest = lift_panel(panel, reserve).rect.y;
    var p = panel;
    p.rect.y = @max(76, @min(@divTrunc(screen_h - p.rect.h, 2), lowest));
    return p;
}

fn centred_panel(l: dialogue_panel.Layout, scrollbar_w: i32, screen_w: i32, screen_h: i32, command_bar: bool) DialoguePanel {
    const w = l.width + scrollbar_w;
    // The command bar sits under the verb bar (D-334), so it no longer lifts the panel.
    _ = command_bar;
    const bottom = screen_h - 110;
    return .{
        .rect = .{ .x = @divTrunc(screen_w - w, 2), .y = @max(76, bottom - l.height), .w = w, .h = l.height },
        .layout = l,
        .scrollbar_w = scrollbar_w,
    };
}

pub fn get_dialogue_panel(balloon: *const SpeechBalloon, screen_w: i32, screen_h: i32, command_bar: bool) DialoguePanel {
    var metrics = dialogue_panel.Metrics.desktop;
    metrics.width = screen_w - 40;
    const inset: i32 = if (balloon.portrait_len > 0) DIALOGUE_PORTRAIT_PX else 0;
    var visible: [dialogue_panel.MAX_CHOICES][]const u8 = undefined;
    const count = balloon.visible_choice_count();
    for (0..count) |i| visible[i] = balloon.get_choice(balloon.scroll_offset + i);
    var l = dialogue_panel.layout_headed(metrics, balloon.get_speaker_name(), balloon.get_heading(), balloon.get_text(), visible[0..count], inset, inset);
    // Width from every choice, not only those in view, so scrolling never resizes the panel.
    var all: [dialogue_panel.MAX_CHOICES][]const u8 = undefined;
    for (0..balloon.choice_count) |i| all[i] = balloon.get_choice(i);
    l.width = dialogue_panel.layout_headed(metrics, balloon.get_speaker_name(), balloon.get_heading(), balloon.get_text(), all[0..balloon.choice_count], inset, inset).width;
    return centred_panel(l, if (balloon.choice_count > 6) SCROLLBAR_W else 0, screen_w, screen_h, command_bar);
}

/// Where a click-through message sits (D-080): centred like the dialogue panel, holding the
/// speaker, the text, and the continue hint.
pub fn get_message_panel(beat: *const beats_mod.Beat, screen_w: i32, screen_h: i32, command_bar: bool) DialoguePanel {
    return get_message_panel_inset(beat, beats_mod.HINT, screen_w, screen_h, command_bar, 0);
}

/// `hint` is the queue's (`Beats.hint`): empty for `speech: timed` boxes (D-332).
pub fn get_message_panel_inset(beat: *const beats_mod.Beat, hint: []const u8, screen_w: i32, screen_h: i32, command_bar: bool, inset_px: i32) DialoguePanel {
    var metrics = dialogue_panel.Metrics.desktop;
    metrics.width = screen_w - 40;
    const l = dialogue_panel.layout_message_inset(metrics, beat.speaker(), beat.text(), hint, inset_px, inset_px);
    return centred_panel(l, 0, screen_w, screen_h, command_bar);
}

/// The choice under the mouse, as an index into all of the balloon's choices.
pub fn hit_test_dialogue_panel(mouse_x: i32, mouse_y: i32, balloon: *const SpeechBalloon, panel: *const DialoguePanel) ?u8 {
    if (balloon.choice_count == 0) return null;
    const visible = panel.layout.hit(mouse_x - panel.rect.x, mouse_y - panel.rect.y, panel.rect.w) orelse return null;
    return balloon.scroll_offset + visible;
}

/// The state inspector's panel, on the desktop's State page and under the browser's I key.
pub fn inspector_rect(screen_w: i32, screen_h: i32) Rect {
    const w = @min(760, screen_w - 40);
    const h = @min(500, screen_h - 60);
    return Rect{
        .x = @divTrunc(screen_w - w, 2),
        .y = @divTrunc(screen_h - h, 2),
        .w = w,
        .h = h,
    };
}

/// How many earlier focuses Backspace can return to (D-059); the oldest drops off first.
pub const INSPECTOR_HISTORY: usize = 8;

/// Where the inspector draws inside the drawer. Drawing and mouse hit tests share it, so a
/// click lands on the node the player sees.
const InspectorGeometry = struct {
    area_x: i32,
    top: i32,
    area_w: i32,
    area_h: i32,
    graph_w: i32,
    cx: i32,
    cy: i32,
    rx: i32,
    ry: i32,
};

fn inspector_geometry(drect: Rect) InspectorGeometry {
    const top = drect.y + 82;
    const area_x = drect.x + 16;
    const area_w = drect.w - 32;
    const area_h = drect.y + drect.h - 12 - top;
    const graph_w = @divTrunc(area_w * 62, 100);
    return .{
        .area_x = area_x,
        .top = top,
        .area_w = area_w,
        .area_h = area_h,
        .graph_w = graph_w,
        .cx = area_x + @divTrunc(graph_w, 2),
        .cy = top + @divTrunc(area_h - 20, 2),
        .rx = @divTrunc(graph_w, 2) - 70,
        .ry = @divTrunc(area_h - 20, 2) - 34,
    };
}

/// State inspector colours (D-058 point 3).
const INSPECTOR_ACCENT = Color{ .r = 56, .g = 189, .b = 248 };
const INSPECTOR_BELIEF = Color{ .r = 192, .g = 132, .b = 252 };

fn band_color(b: state_graph.Band) Color {
    return switch (b) {
        .permanent => Color.hud_text,
        .fresh => Color.status_running,
        .waning => Color{ .r = 245, .g = 158, .b = 11 },
        .ending => Color.cue_alert,
        .expired => Color{ .r = 100, .g = 116, .b = 139 },
    };
}

/// The SDL2 peripheral window consumer (D-001, D-008, P6-01 through P6-04).
/// A prop the theme may draw: one hotspot of the frame, where it sits on screen, and the
/// label resolver for any text the theme attaches to it.
pub const PropView = struct {
    hotspot: *const display_mod.RenderHotspot,
    index: usize,
    pos: Point,
    hovered: bool,
    labels: *TextLayoutResolver,
};

/// An actor the theme may draw: one entity of the frame and its screen layout.
pub const ActorView = struct {
    entity: *const display_mod.RenderEntity,
    index: usize,
    layout: EntityScreenLayout,
    labels: *TextLayoutResolver,
};

/// A key a host binds (P32-02c). Pressing it returns `UserAction{ .custom = action }` from
/// `poll_events`, after playing `sfx` if set. Keys are SDL keycodes (`c.SDLK_*`).
pub const KeyBinding = struct {
    key: Keycode,
    action: u16,
    sfx: ?audio_mod.Sound = null,
};

/// One line of key hints for the bottom bar.
pub const FooterHint = struct {
    text: []const u8,
    color: Color = Color.hud_subtext,
};

/// A host's presentation, called by `render_frame` (P32-02b, D-039). Every callback is
/// optional. A drawing callback returns true when it drew the thing; false hands it back to
/// the engine's neutral default (a plain stage, a box for a prop, a labelled disc for an
/// actor, a corridor line for a walkway). The engine names no scene, prop, or character:
/// a game's look lives entirely behind this struct.
pub const Theme = struct {
    backdrop: ?*const fn (*Canvas, *const RenderFrame) bool = null,
    prop: ?*const fn (*Canvas, *const RenderFrame, PropView) bool = null,
    actor: ?*const fn (*Canvas, *const RenderFrame, ActorView) bool = null,
    /// Draws the stretch of walkway between two connected marks.
    walkway: ?*const fn (*Canvas, *const RenderFrame, Point, Point) bool = null,
    /// False hides walkways and mark discs for the frame (a scene without visible paths).
    shows_walkways: ?*const fn (*const RenderFrame) bool = null,
    footer: ?*const fn (*const RenderFrame) ?FooterHint = null,
    /// Draws the host's HUD elements after the top status bar (P32-03b).
    hud: ?*const fn (*Canvas, *const RenderFrame) void = null,
    /// Draws full-window overlays last, above the game menu (P32-03b).
    overlay: ?*const fn (*Canvas, *const RenderFrame) void = null,
    /// Colours for save-slot thumbnails, given to the window's save manager with the theme.
    thumbnails: ?*const save_mod.ThumbnailPainter = null,
    /// Keys the host handles itself, checked before the engine's own keys.
    keys: []const KeyBinding = &.{},
    /// The game's music and effects, registered with the window's audio when the theme is set.
    soundtrack: ?*const audio_mod.Soundtrack = null,
};

/// The " | " separator nearest the middle of a footer hint, or null when it has none.
pub fn footer_split(text: []const u8) ?usize {
    var best: ?usize = null;
    var i: usize = 0;
    while (std.mem.indexOfPos(u8, text, i, " | ")) |at| : (i = at + 1) {
        const dist = if (at > text.len / 2) at - text.len / 2 else text.len / 2 - at;
        if (best == null or dist < (if (best.? > text.len / 2) best.? - text.len / 2 else text.len / 2 - best.?)) best = at;
    }
    return best;
}

/// `text` cut to fit `max_w` pixels at `scale`, ending in "..." (D-091, D-179).
pub fn fit_with_ellipsis(text: []const u8, max_w: i32, scale: i32, buf: []u8) []const u8 {
    const per = font.char_width(scale);
    const room: usize = @intCast(@max(0, @divTrunc(max_w, per)));
    if (font.char_count(text) <= room) return text;
    if (room <= 3) return "..."[0..room];
    const head = font.prefix_chars_fit(text, room - 3, buf.len - 3);
    @memcpy(buf[0..head.len], head);
    @memcpy(buf[head.len .. head.len + 3], "...");
    return buf[0 .. head.len + 3];
}


/// `col` at `alpha` of its own opacity.
fn faded(col: Color, alpha: u8) Color {
    var out = col;
    out.a = @intCast(@as(u32, col.a) * alpha / 255);
    return out;
}

/// An action on a person or prop, held while the player walks to `wp` beside it (D-092).
pub const Approach = struct {
    action: UserAction,
    wp: WaypointId,
    /// The tick the walk was asked for; a host that never moves the player gets the action
    /// after `APPROACH_GRACE_TICKS`, acted where the player stands.
    asked_tick: u64,
    seen_moving: bool = false,
    /// Set by `approach_then` for the poll that started the walk, so that poll's own
    /// `walk_player` does not cancel it.
    fresh: bool = false,
    /// A walk to a floor spot beside a person (D-284) ends on a mark the player may already
    /// have come through, so only a stop after the walk was seen moving counts as arrival.
    to_spot: bool = false,
};

/// Ticks to wait for the player to start walking before acting where it stands. A host
/// that ignores `walk_player` must not lose the action.
pub const APPROACH_GRACE_TICKS: u64 = 2;

/// The player's entity on stage in this frame, if the host names one and it is drawn.
/// A script name as the player reads it (D-093 names, D-077 people): `CargoHold` shows as "Cargo
/// Hold", `Berth12` as "Berth 12"; a name with a space is shown as written. The window still
/// matches and reports raw names; only displayed text goes through here. The result lives in
/// a small ring of buffers, enough for the names in one line of text.
pub fn words(name: []const u8) []const u8 {
    const slot = &word_bufs[word_next % word_bufs.len];
    word_next +%= 1;
    return dialogue_panel.display_name(name, slot);
}
var word_bufs: [8][64]u8 = undefined;
var word_next: usize = 0;

/// The kind of thing a click under the pointer would act on (D-093).
pub const HoverKind = enum { none, person, prop, mark };

/// Whether an action replaces a held approach: the player chose to do something else.
pub fn cancels_approach(action: UserAction) bool {
    return switch (action) {
        .walk_player, .examine_hotspot, .interact_actor, .interact_hotspot, .use_inventory_on_actor, .use_inventory_on_hotspot, .combine_inventory_items, .rewind, .scrub_to_tick, .custom, .typed_command => true,
        else => false,
    };
}

/// Where a ground click on a walk area goes past its mark (D-282): a world point, and whether
/// the walk goes straight there from where the player rests.
pub const WalkSpot = struct { spot: spatial_mod.Point2D, direct: bool };

/// Resolves a WALK click at screen (`x`, `y`) on the frame's scene's walk areas (P60-05,
/// D-282): the mark to walk to and the spot past it. Null when the scene has no walk area.
pub fn walk_area_target(frame: *const RenderFrame, art: ?*const image_mod.Art, x: i32, y: i32, screen_w: i32, screen_h: i32) ?walk_area_mod.Target {
    var st: StageFloor = undefined;
    const floor = st.build(frame, art) orelse return null;
    if (screen_w <= 0 or screen_h <= 0) return null;
    const ax = @divFloor(x * image_mod.ART_WIDTH, screen_w);
    const ay = @divFloor(y * image_mod.ART_HEIGHT, screen_h);
    return walk_area_mod.resolve_floor(floor, st.marks(), ax, ay, resting_player_at(frame));
}

/// Where a walk to act on person `actor_idx` stops (P61-04, D-284), in a scene with walk areas:
/// the floor point beside them, and the walk that reaches it. `at` is that point in art pixels.
pub const ApproachTarget = struct { target: walk_area_mod.Target, at: image_mod.ArtPoint };

pub fn approach_target(frame: *const RenderFrame, art: ?*const image_mod.Art, actor_idx: usize) ?ApproachTarget {
    if (actor_idx >= frame.entity_count) return null;
    var st: StageFloor = undefined;
    const floor = st.build(frame, art) orelse return null;
    const person = person_footprint(art, frame, frame.entities[actor_idx]);
    const from: ?image_mod.ArtPoint = if (player_on_stage(frame)) |p| art_point(p.x, p.y) else null;
    const at = walk_area_mod.beside(floor, person, from) orelse return null;
    const t = walk_area_mod.resolve_floor(floor, st.marks(), at.x, at.y, resting_player_at(frame)) orelse return null;
    return .{ .target = t, .at = at };
}

/// Where a walk to prop `hs` ends (P62-02, D-295), in a scene with walk areas: its walk-to
/// point on the floor, and the walk that reaches it. Null when the prop has no walk-to line or
/// the scene no floor, so the walk goes to the mark nearest `prop_anchor`.
pub fn prop_walk_target(frame: *const RenderFrame, art: ?*const image_mod.Art, hs: RenderHotspot) ?ApproachTarget {
    const a = art orelse return null;
    const w = a.walk_to_for(hs.entity) orelse return null;
    var st: StageFloor = undefined;
    const floor = st.build(frame, art) orelse return null;
    const t = walk_area_mod.resolve_floor(floor, st.marks(), w.at.x, w.at.y, resting_player_at(frame)) orelse return null;
    return .{ .target = t, .at = w.at };
}

/// A scene's floor as one click sees it (D-282, D-284): its walk areas, its marks, and the
/// footprint of every person on stage but the player, each at the size it is drawn.
const StageFloor = struct {
    areas_buf: [image_mod.MAX_WALK_AREAS]image_mod.WalkArea,
    holes_buf: [walk_area_mod.MAX_HOLES]walk_area_mod.Hole,
    marks_buf: [32]walk_area_mod.Mark,
    mark_count: usize,

    fn build(self: *StageFloor, frame: *const RenderFrame, art: ?*const image_mod.Art) ?walk_area_mod.Floor {
        const a = art orelse return null;
        var all_buf: [image_mod.MAX_WALK_AREAS]image_mod.WalkArea = undefined;
        const all = walk_area_mod.for_scene(a, frame.scene_entity, &all_buf);
        if (all.len == 0) return null;
        // A click never walks into a shut area (D-297); the world routes a walker standing in
        // one off it.
        var shut: u8 = 0;
        for (all, 0..) |area, i| {
            if (area.name == .none) continue;
            for (frame.shut_areas[0..frame.shut_area_count]) |e| if (e.to_int() == area.name.to_int()) {
                shut |= @as(u8, 1) << @intCast(i);
            };
        }
        const areas = walk_area_mod.open_areas(all, shut, null, &self.areas_buf);
        self.mark_count = 0;
        for (frame.waypoints[0..frame.waypoint_count]) |wp| {
            if (self.mark_count == self.marks_buf.len) break;
            self.marks_buf[self.mark_count] = .{ .id = wp.id, .at = art_point(wp.x, wp.y) };
            self.mark_count += 1;
        }
        var holes: usize = 0;
        for (frame.entities[0..frame.entity_count]) |e| {
            if (frame.player) |pid| if (pid.to_int() == e.entity.to_int()) continue;
            if (holes == self.holes_buf.len) break;
            self.holes_buf[holes] = person_footprint(art, frame, e);
            holes += 1;
        }
        return .{ .areas = areas, .holes = self.holes_buf[0..holes] };
    }

    fn marks(self: *const StageFloor) []const walk_area_mod.Mark {
        return self.marks_buf[0..self.mark_count];
    }
};

fn art_point(x: i32, y: i32) image_mod.ArtPoint {
    const at = spatial_mod.world_to_art(.{ .x = x, .y = y });
    return .{ .x = @intCast(std.math.clamp(at.x, 0, image_mod.MAX_ROOM_WIDTH - 1)), .y = @intCast(std.math.clamp(at.y, 0, image_mod.ART_HEIGHT - 1)) };
}

/// A person's footprint where their feet stand, at the size their scaler draws them (D-280).
fn person_footprint(art: ?*const image_mod.Art, frame: *const RenderFrame, e: RenderEntity) walk_area_mod.Hole {
    const at = art_point(e.x, e.y);
    const pct: u16 = if (art) |a| walk_area_mod.scene_percent(a, frame.scene_entity, at.x, at.y) else 100;
    return walk_area_mod.footprint(at.x, at.y, pct);
}

/// Where the player rests in this scene; null while it walks, so only a resting player may
/// walk straight to a spot (D-282).
fn resting_player_at(frame: *const RenderFrame) ?image_mod.ArtPoint {
    const p = player_on_stage(frame) orelse return null;
    if (p.is_moving) return null;
    return art_point(p.x, p.y);
}

/// True for the unseen player of a first-person game (D-375), whom the window neither draws
/// nor lets a click hit.
fn is_unseen_player(frame: *const RenderFrame, entity: EntityId) bool {
    const pid = frame.player orelse return false;
    return frame.player_unseen and pid.to_int() == entity.to_int();
}

/// The player as drawn on stage, or null when it is not there. An unseen player (D-375) is
/// never there, so every approach acts at once and no walk starts from a click.
pub fn player_on_stage(frame: *const RenderFrame) ?RenderEntity {
    if (frame.player_unseen) return null;
    const pid = frame.player orelse return null;
    for (frame.entities[0..frame.entity_count]) |e| {
        if (e.entity.to_int() == pid.to_int()) return e;
    }
    return null;
}

pub const DisplayWindow = struct {
    /// The host's presentation; null draws the engine's neutral defaults. Borrowed: the theme
    /// must outlive the window.
    theme: ?*const Theme = null,
    /// The game's declared art (P46-03, D-155): backdrops and sprites drawn in place of the
    /// theme's and the neutral stage's. Borrowed from the compiled program, which must outlive
    /// the window.
    art: ?*const image_mod.Art = null,
    /// Display frames shown so far, which times sprite animations (D-152 point 3). A window on
    /// screen counts its own presents; the browser sets it from elapsed time. It is never
    /// written to the world, so offscreen goldens hold it fixed and a replay redraws the same
    /// frames for the same clock.
    animation_clock: u64 = 0,
    /// SDL's window, renderer, and streaming texture, held untyped so the struct and its drawing
    /// compile without SDL for the browser (D-097). Only `init`, `deinit`, and the present step
    /// at the end of `render_frame` cast them back.
    window: ?*anyopaque,
    renderer: ?*anyopaque,
    texture: ?*anyopaque = null,
    /// Every frame is drawn here (P36-03); SDL only shows it. Null for a headless window, which
    /// draws nothing.
    canvas: ?Canvas = null,
    /// The canvas's pixels when this window allocated them (`init`, `init_offscreen`).
    owned_pixels: ?[]u8 = null,
    /// A short window's visible pixels: the logical canvas, scaled down to `width`x`height`
    /// after every frame (P43-03, Q-014). The logical canvas stays the size drawing uses, so
    /// probes, hit tests, and layout all read one frame; only the shown pixels shrink.
    scaled_canvas: ?Canvas = null,
    scaled_pixels: ?[]u8 = null,
    width: i32,
    height: i32,
    active_verb: AdventureVerb = .walk,
    /// Declared `verbset`s from the compiled program (P68-01, D-319).
    verbsets: []const command_mod.VerbSetDecl = &.{},
    active_custom_verb: u8 = 0,
    last_verbset: display_mod.EntityId = .none,
    hud_hidden_active: bool = false,
    hovered_wp: ?WaypointId = null,
    hovered_hotspot: ?usize = null,
    hovered_actor: ?usize = null,
    hovered_party_member: ?usize = null,
    target_wp: ?WaypointId = null,
    /// The spot past `target_wp` a WALK click on a walk area's floor picked (P60-05, D-282),
    /// beside the `walk_player` action it sent. The host reads it with `take_walk_spot`.
    walk_spot: ?WalkSpot = null,
    /// An action held until the player reaches the mark beside its target (D-092).
    approach: ?Approach = null,
    active_balloon: ?SpeechBalloon = null,
    /// Click-through messages (D-080). While any waits, it covers the dialogue panel and the
    /// panel's choices can be neither seen nor answered.
    messages: beats_mod.Beats = .{},
    /// Who is talking (P62-04, D-298), counted in shown frames on `animation_clock`.
    talk: talk_mod.Talk = .{},
    /// Lines drawn over their speakers under `speech: above` (P72-04, D-352), counted in shown
    /// frames on `animation_clock`.
    balloons: balloons_mod.Balloons = .{},
    /// Lines whose speaker was not on the stage when drawn; the host takes them into its own
    /// message queue after the draw (`take_spilled`), since a browser keeps that queue itself.
    spilled: balloons_mod.Balloons = .{},
    /// The click-through queue a host keeps outside this window (the browser's), lent for one
    /// draw so the speaker of its waiting message keeps talking; null reads `messages`.
    talk_messages: ?*const beats_mod.Beats = null,
    /// The blend between second palettes and the fade between rooms (P62-05, D-299), on
    /// `animation_clock`; the facts say what is picked, these say how far the change has come.
    palette_blend: effects_mod.Blend = .{},
    fade: effects_mod.Fade = .{},
    /// The shades the frame being drawn turns on, one bit per `Art.shades` index.
    shaded_now: u64 = 0,
    /// The camera's left edge as drawn, in canvas pixels (D-308): it eases toward the frame's
    /// `camera_x` each draw and jumps there when the scene changes.
    camera_px: i32 = 0,
    camera_scene: EntityId = .none,
    /// How far through the current tick the host's clock stands, in thousandths (D-312), set
    /// before each draw by a host that smooths motion; null draws each tick's own positions,
    /// as offscreen windows and render goldens do.
    tick_progress: ?u16 = null,
    /// True once a desktop host feeds the fraction from its own clock (`set_tick_elapsed`),
    /// which already reads 0 just after a tick and the whole tick while paused, so `moved`
    /// leaves it alone on a new tick rather than drawing a stepped frame a tick back (D-312).
    host_clock: bool = false,
    /// The last two ticks' positions and camera edges, for drawing between them (D-312).
    motion: motion_mod.Motion = .{},
    /// How far the stage is drawn moved by a screen shake this draw, in canvas pixels
    /// (D-310); a click on the stage takes it off.
    shake_px: [2]i32 = .{ 0, 0 },
    balloon_revision: u32 = 0,
    balloon_from_frame: bool = false,
    hovered_choice: ?u8 = null,
    is_headless: bool = false,
    audio_bridge: *audio_mod.AudioBridge,
    audio_device_opened: bool = false,
    /// The newest line said or shown, as `set_cue_banner` gave it.
    cue_banner_text: [text_limits.LOG_LINE]u8 = undefined,
    cue_banner_len: usize = 0,
    /// The message log under the stage (D-099): the last `LOG_LINES` lines, oldest first. Lines
    /// do not time out; a new one pushes the oldest off, so nothing hangs forever or vanishes
    /// before it is read.
    log_text: [LOG_LINES][text_limits.LOG_LINE]u8 = undefined,
    log_len: [LOG_LINES]usize = @as([LOG_LINES]usize, @splat(0)),
    log_count: usize = 0,
    // Phase 11 Inventory In-Hand Selection & Combining (P11-03, D-013)
    selected_inventory_item: ?usize = null,
    /// Standing `Usable` actor selected as the first operand of a two-object USE (P68-04, D-322).
    selected_tool_actor: ?display_mod.EntityId = null,
    // Phase 9 Debug, Scrubber & REPL (P9-01, P9-02, P9-03, D-011)
    show_debug_overlay: bool = false,
    show_console: bool = false,
    /// The entity the state inspector centres on; null picks the best-connected one (D-058).
    inspector_focus: ?display_mod.EntityId = null,
    /// State inspector navigation (P27-03, D-059): window state only, never World, so moving
    /// around the graph cannot change the simulation or a save. The selected ring index is
    /// clamped against each frame's layout, because a tick or restore can shrink the ring.
    inspector_selected: usize = 0,
    inspector_history: [INSPECTOR_HISTORY]display_mod.EntityId = undefined,
    inspector_history_len: usize = 0,
    inspector_filter: state_graph.Filter = .{},
    /// The script's button keys (P50-24, D-221), set by `set_button_keys`.
    button_keys: [8]u8 = @splat(0),
    button_count: usize = 0,
    /// Typed-command bar (P26-03, D-057). Off unless the host enables it; while focused, every
    /// key is text, so no engine or host binding fires.
    command_bar_enabled: bool = false,
    command_bar_focused: bool = false,
    /// An `ask` is open (P74-10, D-362): the bar is shown and focused whatever the deck says,
    /// takes only printable ASCII up to `ask.MAX_ANSWER` characters, and keeps the prompt.
    ask_open: bool = false,
    /// Set when a number key answered a choice from the empty focused bar (D-142). SDL sends the
    /// same key again as SDL_TEXTINPUT, and the answer has already closed the balloon, so the
    /// flag rather than the balloon tells the text handler to drop that one digit.
    command_bar_swallow_digit: bool = false,
    command_input: [128]u8 = undefined,
    command_len: usize = 0,
    command_history: [8][128]u8 = undefined,
    command_history_lens: [8]usize = @as([8]usize, @splat(0)),
    command_history_count: usize = 0,
    /// Index into the history while Up/Down browse it; null when editing a fresh line.
    command_history_cursor: ?usize = null,
    /// Words Tab may complete, refreshed by the host from what is in scope.
    command_words: command_mod.WordList = .{},
    console_input: [128]u8 = undefined,
    console_len: usize = 0,
    console_history: [5][128]u8 = undefined,
    console_history_lens: [5]usize = @as([5]usize, @splat(0)),
    console_history_count: usize = 0,
    /// The game menu (P76-02, D-384). While it is open the clock, the music, and the art wait
    /// (D-381). Kept on the display, never the World's: it takes no turn and is not saved.
    menu: menu_mod.GameMenu = .{},
    /// The browser's host says what its page can do; the desktop window answers for itself.
    menu_host_offers: bool = false,
    /// Shows the engine's `#` bookkeeping in the State page and debug overlay (D-180). Off by
    /// default; the State page's E key flips it, and a host may set it.
    show_engine_facts: bool = false,
    /// The host's I/O (Zig 0.16+), kept by a desktop or offscreen window so the session's tick
    /// clock reads time through it; a browser canvas window has none.
    io: ?std.Io = null,
    owned_save_manager: *save_mod.SaveManager,
    save_manager: *save_mod.SaveManager,
    // Phase 26/D-028 Master Simulation Clock Pacing & Speed Scaling
    current_tick_interval_ms: i64 = vm_mod.DEFAULT_TICK_INTERVAL_MS,
    /// The footer a host shows in place of the theme's (D-097): the browser names its own keys,
    /// which differ from the desktop proof's.
    footer_text: ?[]const u8 = null,
    /// The colour behind the neutral stage when no theme draws a backdrop; a browser deck
    /// keeps its own (D-097).
    backdrop_color: Color = Color.stage_bg,
    /// When false, hides the stage HUD (top status bar, timeline scrubber, verb/inventory bar,
    /// bottom controls bar, and canvas message log) for text-first parser pages that provide
    /// their own transcript and prompt UI.
    show_stage_chrome: bool = true,
    /// The developer HUD (D-333): the status line, the timeline scrubber, and the help footer.
    /// On here so offscreen windows and render goldens keep drawing it; a host turns it off
    /// unless the game or proof asks for it, and F8 toggles it while playing.
    dev_hud: bool = true,
    /// The game opened with the developer HUD, so F8 hiding it leaves the clock keys on (D-380).
    clock_keys_always: bool = true,
    /// The game's own button holds P, so the menu does not offer the key.
    pause_key_taken: bool = false,
    /// `cards: centred` (P74-30, D-376): dialogue and message cards sit in the middle of the
    /// stage instead of on its bottom edge. A host sets it from its program.
    cards_centred: bool = false,
    /// Whether the message log under the stage is drawn (D-333). A host shows it with the
    /// developer HUD or for a `speech: log` game; otherwise replies open message boxes.
    log_visible: bool = true,
    /// A `speech: log` game shows its log with or without the developer HUD (D-333).
    log_always: bool = true,
    /// The log fades once its newest line has been up `LOG_SHOW_FRAMES`, and the player may
    /// hide it (P74-29, D-379). A host sets it from its program, where it is on unless the script
    /// says `log: stays` (P76-06, D-388); a window no host has told keeps its log.
    log_fades: bool = false,
    /// This host opens and ends a game with a card (P76-07, D-390). Off for a host that does
    /// neither, whose player types an ending.
    cards: bool = false,
    /// The display frame the game was over by and its last line read, so the ending is seen
    /// before its card covers the stage.
    ended_at: ?u64 = null,
    /// The player hid the log; replies open message boxes until they show it again.
    log_hidden: bool = false,
    /// The display frame the newest line was first drawn on; null until it is.
    log_since: ?u64 = null,

    pub fn init(io: std.Io, title: [:0]const u8, width: i32, height: i32) !DisplayWindow {
        return init_with_audio(io, title, width, height, true);
    }

    pub fn init_with_audio(io: std.Io, title: [:0]const u8, width: i32, height: i32, enable_audio: bool) !DisplayWindow {
        const bridge = try std.heap.c_allocator.create(audio_mod.AudioBridge);
        bridge.* = audio_mod.AudioBridge.init();

        const sm = try std.heap.c_allocator.create(save_mod.SaveManager);
        sm.* = try save_mod.SaveManager.init(std.heap.c_allocator, io, "saves");

        // Initialize video before audio so a missing or stalled audio daemon cannot prevent
        // opening the window, and skip SDL audio altogether when `--no-audio` is set.
        if (c.SDL_Init(c.SDL_INIT_VIDEO) != 0) {
            // Graceful fallback to headless if no display server is available
            return DisplayWindow{
                .window = null,
                .renderer = null,
                .width = width,
                .height = height,
                .is_headless = true,
                .audio_bridge = bridge,
                .audio_device_opened = false,
                .owned_save_manager = sm,
                .io = io,
                .save_manager = sm,
                .current_tick_interval_ms = vm_mod.DEFAULT_TICK_INTERVAL_MS,
            };
        }

        const window = c.SDL_CreateWindow(
            title.ptr,
            c.SDL_WINDOWPOS_CENTERED,
            c.SDL_WINDOWPOS_CENTERED,
            width,
            height,
            c.SDL_WINDOW_SHOWN | c.SDL_WINDOW_RESIZABLE,
        ) orelse {
            c.SDL_Quit();
            return DisplayWindow{
                .window = null,
                .renderer = null,
                .width = width,
                .height = height,
                .is_headless = true,
                .audio_bridge = bridge,
                .audio_device_opened = false,
                .owned_save_manager = sm,
            .io = io,
                .save_manager = sm,
            };
        };

        const renderer = c.SDL_CreateRenderer(
            window,
            -1,
            c.SDL_RENDERER_ACCELERATED | c.SDL_RENDERER_PRESENTVSYNC,
        ) orelse {
            c.SDL_DestroyWindow(window);
            c.SDL_Quit();
            return DisplayWindow{
                .window = null,
                .renderer = null,
                .width = width,
                .height = height,
                .is_headless = true,
                .audio_bridge = bridge,
                .audio_device_opened = false,
                .owned_save_manager = sm,
            .io = io,
                .save_manager = sm,
            };
        };

        // The window shows the frame whole in any shape: SDL keeps the 1280x720 logical
        // resolution, centres it in the window with bars where the shapes differ, and scales
        // mouse and touch events into it (D-125).
        _ = c.SDL_RenderSetLogicalSize(renderer, width, height);

        const texture = c.SDL_CreateTexture(renderer, c.SDL_PIXELFORMAT_RGBA32, c.SDL_TEXTUREACCESS_STREAMING, width, height) orelse {
            c.SDL_DestroyRenderer(renderer);
            c.SDL_DestroyWindow(window);
            c.SDL_Quit();
            return error.TextureFailed;
        };
        const pixels = try alloc_pixels(width, height);

        var audio_opened = false;
        if (enable_audio and c.SDL_InitSubSystem(c.SDL_INIT_AUDIO) == 0) {
            var desired = std.mem.zeroes(c.SDL_AudioSpec);
            desired.freq = 44100;
            desired.format = c.AUDIO_S16LSB;
            desired.channels = 2;
            desired.samples = 1024;
            desired.callback = sdl_audio_callback;
            desired.userdata = bridge;

            var obtained: c.SDL_AudioSpec = undefined;
            if (c.SDL_OpenAudio(&desired, &obtained) == 0) {
                audio_opened = true;
                bridge.audio_enabled = true;
                c.SDL_PauseAudio(0);
            }
        }

        var opened = DisplayWindow{
            .window = window,
            .renderer = renderer,
            .texture = texture,
            .canvas = Canvas.init(pixels, width, height),
            .owned_pixels = pixels,
            .width = width,
            .height = height,
            .is_headless = false,
            .audio_bridge = bridge,
            .audio_device_opened = audio_opened,
            .owned_save_manager = sm,
            .io = io,
            .save_manager = sm,
            .current_tick_interval_ms = vm_mod.DEFAULT_TICK_INTERVAL_MS,
        };
        if (audio_opened) opened.read_sound();
        return opened;
    }

    /// Creates a window that draws only into its canvas (P32-02a, P36-03). It needs no display
    /// server, opens no audio device, and calls no SDL, and the same frame always produces the
    /// same pixels, which is what lets tests compare `frame_hash` with a committed value.
    pub fn init_offscreen(io: std.Io, width: i32, height: i32) !DisplayWindow {
        const bridge = try std.heap.c_allocator.create(audio_mod.AudioBridge);
        errdefer std.heap.c_allocator.destroy(bridge);
        bridge.* = audio_mod.AudioBridge.init();

        const sm = try std.heap.c_allocator.create(save_mod.SaveManager);
        errdefer std.heap.c_allocator.destroy(sm);
        sm.* = try save_mod.SaveManager.init(std.heap.c_allocator, io, "saves");
        errdefer sm.deinit();

        const pixels = try alloc_pixels(width, height);

        return DisplayWindow{
            .window = null,
            .renderer = null,
            .canvas = Canvas.init(pixels, width, height),
            .owned_pixels = pixels,
            .width = width,
            .height = height,
            .is_headless = false,
            .audio_bridge = bridge,
            .audio_device_opened = false,
            .owned_save_manager = sm,
            .io = io,
            .save_manager = sm,
            .current_tick_interval_ms = vm_mod.DEFAULT_TICK_INTERVAL_MS,
        };
    }

    /// An offscreen window `width`x`height` that draws the whole `logical_width`x`logical_height`
    /// frame and scales it down to fit after every frame (P43-03, Q-014). A short window cannot
    /// hold the message band and a proof stage side by side, so it shows the full frame at a
    /// smaller size instead of a cramped one. `width` and `height` stay logical.
    pub fn init_offscreen_scaled(io: std.Io, width: i32, height: i32, logical_width: i32, logical_height: i32) !DisplayWindow {
        if (width <= 0 or height <= 0 or width > logical_width or height > logical_height) return error.BadWindowSize;
        var win = try DisplayWindow.init_offscreen(io, logical_width, logical_height);
        errdefer win.deinit();
        const pixels = try alloc_pixels(width, height);
        win.scaled_pixels = pixels;
        win.scaled_canvas = Canvas.init(pixels, width, height);
        return win;
    }

    /// The canvas a viewer sees: the scaled pixels for a short window, else the drawn canvas.
    fn visible_canvas(self: *const DisplayWindow) ?*const Canvas {
        if (self.scaled_canvas) |*cv| return cv;
        if (self.canvas) |*cv| return cv;
        return null;
    }

    /// Nearest-neighbour copy of the logical canvas into the short window's pixels. Sampling
    /// keeps every source pixel reachable and costs one pass over the smaller image.
    fn present_scaled(self: *DisplayWindow) void {
        const out = if (self.scaled_canvas) |*cv| cv else return;
        const src = if (self.canvas) |*cv| cv else return;
        if (out.width == src.width and out.height == src.height) return;
        var y: i32 = 0;
        while (y < out.height) : (y += 1) {
            const sy = @divTrunc(y * src.height, out.height);
            var x: i32 = 0;
            while (x < out.width) : (x += 1) {
                const sx = @divTrunc(x * src.width, out.width);
                const si: usize = @intCast((sy * src.width + sx) * 4);
                const di: usize = @intCast((y * out.width + x) * 4);
                @memcpy(out.pixels[di..][0..4], src.pixels[si..][0..4]);
            }
        }
    }

    /// A window that draws into `pixels` and owns nothing else (D-097): no SDL, no audio device,
    /// no save directory. The browser runtime keeps one and draws the desktop frame with it. It
    /// borrows everything it is given, so it must never be passed to `deinit`.
    pub fn init_canvas(pixels: []u8, width: i32, height: i32, bridge: *audio_mod.AudioBridge, saves: *save_mod.SaveManager) DisplayWindow {
        return DisplayWindow{
            .window = null,
            .renderer = null,
            .canvas = Canvas.init(pixels, width, height),
            .width = width,
            .height = height,
            .audio_bridge = bridge,
            .owned_save_manager = saves,
            .save_manager = saves,
            .menu_host_offers = true,
        };
    }

    fn alloc_pixels(width: i32, height: i32) ![]u8 {
        return std.heap.c_allocator.alloc(u8, @intCast(width * height * 4));
    }

    /// Hash of the pixels last drawn by `render_frame`; null for a headless window, which draws
    /// nothing.
    pub fn frame_hash(self: *const DisplayWindow) ?u64 {
        const cv = self.visible_canvas() orelse return null;
        return cv.hash();
    }

    /// Writes the last frame as a BMP, for looking at a frame whose hash changed.
    pub fn save_frame_bmp(self: *const DisplayWindow, path: [:0]const u8) !void {
        const cv = self.visible_canvas() orelse return error.NoCanvas;
        const surface = c.SDL_CreateRGBSurfaceWithFormatFrom(cv.pixels.ptr, cv.width, cv.height, 32, cv.width * 4, c.SDL_PIXELFORMAT_RGBA32) orelse
            return error.BmpSurfaceFailed;
        defer c.SDL_FreeSurface(surface);
        const rw = c.SDL_RWFromFile(path.ptr, "wb") orelse return error.BmpOpenFailed;
        if (c.SDL_SaveBMP_RW(surface, rw, 1) != 0) return error.BmpWriteFailed;
    }

    pub fn deinit(self: *DisplayWindow) void {
        if (self.audio_device_opened) {
            c.SDL_CloseAudio();
            self.audio_device_opened = false;
        }
        std.heap.c_allocator.destroy(self.audio_bridge);
        self.owned_save_manager.deinit();
        std.heap.c_allocator.destroy(self.owned_save_manager);

        if (self.owned_pixels) |px| std.heap.c_allocator.free(px);
        self.owned_pixels = null;
        self.canvas = null;
        if (self.scaled_pixels) |px| std.heap.c_allocator.free(px);
        self.scaled_pixels = null;
        self.scaled_canvas = null;
        // An offscreen window never called SDL_Init, so there is nothing to destroy or quit.
        if (!self.is_headless and self.window != null) {
            if (self.texture) |t| c.SDL_DestroyTexture(@ptrCast(t));
            if (self.renderer) |r| c.SDL_DestroyRenderer(@ptrCast(r));
            if (self.window) |w| c.SDL_DestroyWindow(@ptrCast(w));
            c.SDL_Quit();
        }
    }

    pub fn set_art(self: *DisplayWindow, art: ?*const image_mod.Art) void {
        self.art = if (art) |a| (if (a.is_empty()) null else a) else null;
    }

    fn active_colour_map(self: *const DisplayWindow, storage: *image_mod.ColourMap) ?*const image_mod.ColourMap {
        const art = self.art orelse return null;
        // Palette effects build the whole map, cycles included; without any, cycles alone
        // keep their fast path (D-190, D-299).
        const fx = self.palette_blend.effects(art, self.animation_clock, self.shaded_now);
        if (!fx.none()) {
            storage.* = image_mod.ColourMap.from_effects(art, self.animation_clock, fx);
            return if (storage.count > 0) storage else null;
        }
        if (art.cycles.len == 0) return null;
        storage.* = image_mod.ColourMap.from_cycles(art.cycles, self.animation_clock);
        return if (storage.count > 0) storage else null;
    }

    /// Follows the frame's palette facts and room for the effects this draw shows (D-299).
    fn follow_effects(self: *DisplayWindow, frame: *const RenderFrame) effects_mod.Fade.Phase {
        const art = self.art orelse return .none;
        self.shaded_now = effects_mod.shaded_mask(art, frame.shaded[0..frame.shaded_count]);
        self.palette_blend.follow(art, effects_mod.picked_palette(art, frame.palettes_on[0..frame.palettes_on_count]), self.animation_clock);
        self.fade.follow(frame.scene_entity, art.fade, self.animation_clock);
        return self.fade.phase(self.animation_clock);
    }

    /// Sets how far through the tick a desktop host's clock stands (D-312), from the time since
    /// it last ticked. Paused, the window shows the tick itself. Only a window on screen
    /// glides: an offscreen one, as tests and render goldens draw, keeps each tick's positions.
    pub fn set_tick_elapsed(self: *DisplayWindow, elapsed_ms: i64, paused: bool) void {
        if (comptime builtin.os.tag == .freestanding) return;
        if (self.window == null) return;
        const interval = @max(self.current_tick_interval_ms, 1);
        const done = std.math.clamp(@divTrunc(elapsed_ms * motion_mod.FULL, interval), 0, motion_mod.FULL);
        self.tick_progress = if (paused) motion_mod.FULL else @intCast(done);
        self.host_clock = true;
    }

    /// Starts the glide afresh, so the next draw shows where everyone is with no glide (D-312).
    /// Hosts call it on a load, restart, undo, rewind, or scrub: such a jump can land on the
    /// tick number a step would, which `Motion.observe` cannot tell apart.
    pub fn cut_motion(self: *DisplayWindow) void {
        self.motion = .{};
    }

    /// The frame as drawn and clicked (D-312). With a tick fraction from the host, a copy whose
    /// people stand partway between the last two ticks; without one, `raw` itself. A new tick
    /// starts its glide from 0 when a page sets the fraction, since a browser page draws once
    /// right after stepping, before it hands the next fraction in; a desktop host's clock
    /// already says where the tick stands.
    pub fn moved(self: *DisplayWindow, raw: *const RenderFrame) *const RenderFrame {
        if (self.tick_progress == null or raw == &motion_frame) return raw;
        if (self.motion.observe(raw) and !self.host_clock) self.tick_progress = 0;
        motion_frame = raw.*;
        self.motion.apply(&motion_frame, self.tick_progress.?);
        return &motion_frame;
    }

    /// Eases the drawn camera toward the frame's (D-308): a sixth of the way each draw, at least
    /// a pixel, so a tick's step glides over the frames before the next tick. A new scene
    /// starts where its camera stands.
    fn follow_camera(self: *DisplayWindow, frame: *const RenderFrame) void {
        // A host that smooths motion glides the camera with the tick instead (D-312).
        if (self.tick_progress) |p| {
            self.camera_scene = frame.scene_entity;
            self.camera_px = self.motion.camera_px(p);
            return;
        }
        const goal: i32 = @as(i32, @intCast(frame.camera_x)) * image_mod.SCALE;
        if (frame.scene_entity != self.camera_scene) {
            self.camera_scene = frame.scene_entity;
            self.camera_px = goal;
            return;
        }
        const gap = goal - self.camera_px;
        if (gap == 0) return;
        const step = @divTrunc(gap, 6);
        self.camera_px += if (step != 0) step else std.math.sign(gap);
    }

    /// The screen point a click at (`x`, `y`) means on the stage, in room pixels (D-308), with
    /// a screen shake's offset taken off (D-310).
    pub fn stage_point(self: *const DisplayWindow, x: i32, y: i32) Point {
        return .{ .x = x + self.camera_px - self.shake_px[0], .y = y - self.shake_px[1] };
    }

    /// Multiplies the stage above the message band by `num / den`, for a fade (D-299).
    fn darken_stage(self: *DisplayWindow, num: u64, den: u64) void {
        const cv = self.canvas orelse return;
        const rows: usize = @intCast(@max(0, @min(cv.height, message_band_top(cv.height))));
        effects_mod.darken(cv.pixels, @intCast(cv.width), rows, num, den);
    }

    /// Draws one sprite frame standing on `pt`: the frame's bottom edge on the spot, centred
    /// across it (D-155). The frame is a label obstacle, so names and prompts settle beside the
    /// art rather than on it. Returns the frame's height in frame pixels, for the label above it.
    /// Draws what `entity` shows, then its parts (P48-11, D-181). A thing with an area draws at
    /// the area's top-left; anything else stands bottom-centre on `pt`. Returns the height.
    fn draw_parts(self: *DisplayWindow, frame: *const RenderFrame, host: EntityId, bottom: Point, pose: image_mod.Pose, labels: *TextLayoutResolver, colour_map: ?*const image_mod.ColourMap, pct: u16) void {
        const art = self.art.?;
        // `bottom` is the host's bottom on the floor; its height moves the parts with it (D-309).
        const lift = drawn_lift(art, frame, host, bottom);
        for (art.parts) |part| {
            if (part.host != host) continue;
            const part_shown = shown_for(art, frame, part.entity) orelse continue;
            const full = lifted_to(part_box_at(art, part, part_shown.image, bottom, pct), lift, std.math.maxInt(i32));
            const box = lifted_to(part_box_at(art, part, part_shown.image, bottom, pct), lift, bottom.y);
            const shows = part_shown.posed(pose, self.animation_clock);
            if (self.canvas) |*cv| {
                if (lift < 0) cv.clip_bottom = bottom.y;
                defer cv.clip_bottom = std.math.maxInt(i32);
                self.blit(cv, &art.images[part_shown.image], shows.frame, full, pct, shows.mirror, colour_map);
            }
            // A part stands where its host stands, so its host's feet decide its depth.
            self.cover_behind(frame, box, bottom.y, colour_map);
            labels.add_obstacle(box.x, box.y, box.w, box.h);
        }
    }

    fn draw_shown(self: *DisplayWindow, frame: *const RenderFrame, entity: EntityId, shown: Shown, pose: image_mod.Pose, pt: Point, labels: *TextLayoutResolver, colour_map: ?*const image_mod.ColourMap, pct_in: u16) i32 {
        const art = self.art.?;
        const img = &art.images[shown.image];
        // A thing anchored to an area is part of the art and keeps its size.
        const pct: u16 = if (art.area_for(entity) != null) 100 else pct_in;
        const w = scaled_px(img.frame_width, pct);
        const h = scaled_px(img.frame_height, pct);
        const origin: Point = if (art.area_for(entity)) |area| blk: {
            const r = area_rect(area);
            break :blk .{ .x = r.x, .y = r.y };
        } else .{ .x = pt.x - @divTrunc(w, 2), .y = pt.y - h };
        // A height moves the drawing and nothing else (D-309): the floor box's bottom stays
        // the feet's row, which depth, layers, and the parts' anchor read; a sunk sprite is cut
        // there.
        const on_floor = Rect{ .x = origin.x, .y = origin.y, .w = w, .h = h };
        const bottom = Point{ .x = origin.x + @divTrunc(w, 2), .y = origin.y + h };
        const lift = drawn_lift(art, frame, entity, pt);
        const drawn = lifted(on_floor, lift);
        const shows = shown.posed(pose, self.animation_clock);
        if (self.canvas) |*cv| {
            if (lift < 0) cv.clip_bottom = bottom.y;
            defer cv.clip_bottom = std.math.maxInt(i32);
            self.blit(cv, img, shows.frame, .{ .x = origin.x, .y = origin.y - lift, .w = w, .h = h }, pct, shows.mirror, colour_map);
        }
        labels.add_obstacle(drawn.x, drawn.y, drawn.w, drawn.h);
        self.cover_behind(frame, drawn, bottom.y, colour_map);
        self.draw_parts(frame, entity, bottom, pose, labels, colour_map, pct);
        return h + lift;
    }

    /// Draws one frame into `box`: at full size and unflipped the 4x blit every scene used
    /// before scalers, so their pixels and goldens are unchanged; otherwise stretched to the box
    /// (D-280) and, for a `mirror` loop, flipped left to right (D-281).
    fn blit(self: *DisplayWindow, cv: *Canvas, img: *const image_mod.Image, frame_index: u32, box: Rect, pct: u16, mirror: bool, colour_map: ?*const image_mod.ColourMap) void {
        _ = self;
        if (pct == 100 and !mirror) cv.draw_image_cycled(img, frame_index, box.x, box.y, colour_map) else cv.draw_image_scaled(img, frame_index, box.x, box.y, box.w, box.h, mirror, colour_map);
    }

    /// Walk-behind depth (P60-02, D-279): repaints, over `box`, each backdrop pixel whose layer
    /// colour is a `behind` colour with its baseline below feet standing at screen row `feet`.
    /// The feet are the frame's bottom edge, so they stand on the art row just above it. Only a
    /// scene with both a backdrop and a layer has anything to repaint.
    fn cover_behind(self: *DisplayWindow, frame: *const RenderFrame, box: Rect, feet: i32, colour_map: ?*const image_mod.ColourMap) void {
        const art = self.art orelse return;
        const layer = art.layer_for(frame.scene_entity) orelse return;
        if (!layer.has(.behind)) return;
        const backdrop = art.backdrop_for(frame.scene_entity) orelse return;
        const cv = if (self.canvas) |*canvas| canvas else return;
        const s: i32 = image_mod.SCALE;
        const foot = @divFloor(feet - 1, s);
        const ax0: i32 = @max(0, @divFloor(box.x, s));
        const ay0: i32 = @max(0, @divFloor(box.y, s));
        const ax1: i32 = @min(@as(i32, backdrop.width), @divFloor(box.x + box.w + s - 1, s));
        const ay1: i32 = @min(@as(i32, image_mod.ART_HEIGHT), @divFloor(box.y + box.h + s - 1, s));
        var ay = ay0;
        while (ay < ay1) : (ay += 1) {
            var ax = ax0;
            while (ax < ax1) : (ax += 1) {
                if (!layer.covers(art, @intCast(ax), @intCast(ay), foot)) continue;
                var px = backdrop.pixels[@as(usize, @intCast(ay)) * backdrop.width + @as(usize, @intCast(ax))];
                if (px.a == 0) continue;
                if (colour_map) |map| px = map.remap(px);
                cv.put_art_pixel(ax, ay, px);
            }
        }
    }

    /// Redraws every prop sprite that stands in front of an actor drawn in `box` with feet at
    /// screen row `feet` and overlaps it (D-279): props are drawn before actors, so without this
    /// an actor walking behind a barrel would be drawn over it.
    fn redraw_props_in_front(self: *DisplayWindow, frame: *const RenderFrame, box: Rect, feet: i32, labels: *TextLayoutResolver, colour_map: ?*const image_mod.ColourMap) void {
        const art = self.art orelse return;
        for (frame.hotspots[0..frame.hotspot_count]) |hs| {
            if (is_part(art, hs.entity)) continue;
            const shown = shown_for(art, frame, hs.entity) orelse continue;
            const pt = world_to_screen(hs.x, hs.y, self.width, self.height);
            const pbox = shown_box(art, frame, hs.entity, pt) orelse continue;
            // Depth reads the prop's feet on the floor, not where its height draws it (D-309).
            const pfloor = floor_box(art, frame, hs.entity, pt) orelse continue;
            if (pfloor.y + pfloor.h <= feet) continue;
            if (pbox.x >= box.x + box.w or box.x >= pbox.x + pbox.w or pbox.y >= box.y + box.h or box.y >= pbox.y + pbox.h) continue;
            _ = self.draw_shown(frame, hs.entity, shown, .{}, pt, labels, colour_map, 100);
        }
    }

    pub fn set_theme(self: *DisplayWindow, theme: ?*const Theme) void {
        self.theme = theme;
        self.audio_bridge.set_soundtrack(if (theme) |t| t.soundtrack else null);
        self.save_manager.thumbnails = if (theme) |t| t.thumbnails else null;
    }

    /// The stage drawn when no theme draws a backdrop: a cleared background and one framed
    /// floor area titled with the scene's name.
    fn render_default_backdrop(self: *DisplayWindow, frame: *const RenderFrame) void {
        self.fill_rect(0, 0, self.width, self.height, self.backdrop_color);
        const x: i32 = 100;
        const y: i32 = 120;
        const w: i32 = self.width - 200;
        const h: i32 = 320;
        self.fill_rect(x, y, w, h, Color.stage_floor);
        self.draw_rect_outline(x, y, w, h, Color.stage_border);
        const scene = frame.get_current_scene();
        if (scene.len > 0) self.draw_text(scene, x + 16, y + 16, 2, Color.hud_subtext);
    }

    /// Attaches an external SaveManager instance to this window (P17-03, D-020).
    pub fn attach_save_manager(self: *DisplayWindow, sm: *save_mod.SaveManager) void {
        self.save_manager = sm;
    }

    /// Executes persistent save/load user actions against the active SaveManager (P17-02, P17-03, D-020).
    pub fn handle_save_action(
        self: *DisplayWindow,
        action: UserAction,
        world: *save_mod.World,
        spatial: *save_mod.SpatialSystem,
        vm: *save_mod.VM,
        display_bridge: *display_mod.DisplayBridge,
        is_paused: *bool,
    ) bool {
        return self.handle_save_action_with_temporal(action, world, spatial, vm, display_bridge, is_paused, null);
    }

    /// Executes save/load actions, carrying the hypervisor envelope when the session has one (P31-04, D-048).
    /// The game menu needs the hypervisor so a temporal save cannot be restored without its branch.
    pub fn handle_save_action_with_temporal(
        self: *DisplayWindow,
        action: UserAction,
        world: *save_mod.World,
        spatial: *save_mod.SpatialSystem,
        vm: *save_mod.VM,
        display_bridge: *display_mod.DisplayBridge,
        is_paused: *bool,
        temporal: ?*hypervisor_mod.TemporalHypervisor,
    ) bool {
        // A load pauses for whoever has a key to run the clock again; a player does not (D-381).
        const load_pauses = self.clock_keys();
        switch (action) {
            .toggle_menu => {
                // The open menu holds the clock itself (`holds_clock`), so closing it resumes. A
                // player has no key for a developer's pause left behind it, so closing ends that
                // too (D-381).
                if (!self.menu.open and !self.clock_keys()) is_paused.* = false;
                return true;
            },
            // F5 and F9 keep the menu's first slot.
            .quick_save => return self.handle_save_action_with_temporal(.{ .save_slot = save_mod.QUICKSAVE_SLOT }, world, spatial, vm, display_bridge, is_paused, temporal),
            .quick_load => return self.handle_save_action_with_temporal(.{ .load_slot = save_mod.QUICKSAVE_SLOT }, world, spatial, vm, display_bridge, is_paused, temporal),
            .save_slot => |slot_id| {
                const saved = if (temporal) |hypervisor|
                    self.save_manager.save_slot_with_temporal(slot_id, world, spatial, vm, hypervisor, "")
                else
                    self.save_manager.save_slot(slot_id, world, spatial, vm, "");
                const ok = if (saved) |_| true else |_| false;
                self.play_sfx(if (ok) .combine else .click);
                // The menu stays, so the player sees the game was kept before going on.
                const text = phrase_mod.text(world, if (ok) .game_saved else .save_failed);
                if (self.menu.open) self.menu.say(text) else self.notice(text, 120);
                return true;
            },
            .load_slot => |slot_id| {
                const loaded = if (temporal) |hypervisor|
                    self.save_manager.load_slot_with_temporal(slot_id, world, spatial, vm, hypervisor)
                else
                    self.save_manager.load_slot(slot_id, world, spatial, vm);
                if (loaded) |_| {
                    is_paused.* = load_pauses;
                    // Lines waiting to be read belong to the run that was replaced.
                    self.messages.clear();
                    display_bridge.capture_frame(world, spatial, vm);
                    display_bridge.swap();
                    self.menu.close();
                    self.notice(phrase_mod.text(world, .game_restored), 120);
                    self.play_sfx(.alert);
                } else |_| {
                    const text = phrase_mod.text(world, .save_refused);
                    if (self.menu.open) self.menu.say(text) else self.notice(text, 90);
                    self.play_sfx(.click);
                }
                return true;
            },
            else => return false,
        }
    }

    /// Plays a procedural action sound effect asynchronously (P16-02, D-019).
    pub fn play_sfx(self: *DisplayWindow, kind: audio_mod.SoundEffectKind) void {
        self.audio_bridge.enqueue_sfx(kind);
    }

    /// Sets the active background musical accompaniment track (P16-03, D-019).
    /// Plays an engine effect or one from the theme's soundtrack.
    pub fn play_sound(self: *DisplayWindow, sound: audio_mod.Sound) void {
        self.audio_bridge.enqueue_sound(sound);
    }

    /// Plays soundtrack track `track`, or stops the music with null.
    pub fn set_bgm(self: *DisplayWindow, track: ?u8) void {
        self.audio_bridge.set_track(track);
    }

    /// Stops background musical accompaniment.
    pub fn stop_bgm(self: *DisplayWindow) void {
        self.audio_bridge.stop_bgm();
    }

    /// Sets an ephemeral on-screen cue announcement banner.
    /// Shows a banner for `duration_frames` sixtieths of a second, or for its reading time if
    /// that is longer (D-090). The deadline is wall-clock: the window redraws with vsync, so a
    /// per-frame countdown ran 2.4 times faster on a 144 Hz display than on a 60 Hz one.
    /// Shows `text` as the newest line of the message log (D-099). `duration_frames` is kept
    /// for callers but no longer used: lines stay until newer ones push them off. A line equal
    /// to the newest is not repeated, so a host may set the same banner every frame.
    /// A reply or narration line: the log, or a message box when the log is hidden (D-333).
    pub fn set_cue_banner(self: *DisplayWindow, text: []const u8, duration_frames: u32) void {
        _ = duration_frames;
        self.log_only(text);
        if (!self.log_visible and text.len > 0) self.queue_message("", text);
    }

    /// The window's own status chatter (walking, speed, cancelled actions, saves): the log only,
    /// so it never opens a box when the log is hidden (D-333).
    pub fn notice_log(self: *DisplayWindow, text: []const u8, duration_frames: u32) void {
        self.notice(text, duration_frames);
    }

    fn notice(self: *DisplayWindow, text: []const u8, duration_frames: u32) void {
        _ = duration_frames;
        self.log_only(text);
    }

    /// The log alone, for a line that opens its own box (`say` under `speech:`, D-332).
    pub fn log_only(self: *DisplayWindow, text: []const u8) void {
        // A line past the log's width ends in "..." (D-366).
        const slice = text_limits.fit(&self.cue_banner_text, text);
        const len = slice.len;
        self.cue_banner_len = len;
        if (len == 0) return;
        // A line brings a faded log back, one equal to the newest included.
        self.log_since = null;
        if (self.log_count > 0 and std.mem.eql(u8, self.log_line(self.log_count - 1), slice)) return;
        if (self.log_count == LOG_LINES) {
            for (1..LOG_LINES) |i| {
                self.log_text[i - 1] = self.log_text[i];
                self.log_len[i - 1] = self.log_len[i];
            }
            self.log_count -= 1;
        }
        @memcpy(self.log_text[self.log_count][0..len], slice);
        self.log_len[self.log_count] = len;
        self.log_count += 1;
    }

    /// Line `i` of the message log, oldest first.
    pub fn log_line(self: *const DisplayWindow, i: usize) []const u8 {
        return self.log_text[i][0..self.log_len[i]];
    }

    /// Empties the message log, as when a browser deck is reloaded.
    pub fn clear_log(self: *DisplayWindow) void {
        self.log_count = 0;
        self.cue_banner_len = 0;
    }

    /// The bottom edge of the message log: above the action sentence. The typed command bar
    /// sits under the verb bar (D-334), so it does not lift the log.
    fn log_bottom(self: *const DisplayWindow) i32 {
        return self.height - 80 - 30;
    }

    /// True when a label of `height` under a mark at `y` would reach into the message band at
    /// its tallest, where the log would cover it. Such a label is drawn above its mark instead
    /// (D-124). The command bar is counted whether or not this window shows one, so a label
    /// does not move when the bar or a page turns it on.
    fn mark_label_needs_air(self: *const DisplayWindow, y: i32, height: i32) bool {
        return self.label_reaches_band(y, WAYPOINT_SCREEN_RADIUS, 6, height);
    }

    /// True when a label of `height` sitting `gap` pixels under a token of `radius` at `y`
    /// would reach into the message band at its tallest, where the log would cover it
    /// (D-124, D-127). The command bar is counted whether or not this window shows one, so a
    /// label does not move when the bar or a page turns it on.
    fn label_reaches_band(self: *const DisplayWindow, y: i32, radius: i32, gap: i32, height: i32) bool {
        return y + radius + gap + height > message_band_top(self.height);
    }

    /// Height the log takes above `log_bottom`, which the dialogue panel stays clear of.
    fn log_reserve(self: *const DisplayWindow) i32 {
        return self.log_reserve_for(self.log_right(false) - 24);
    }

    fn log_reserve_for(self: *const DisplayWindow, text_width: i32) i32 {
        // A hidden log reserves nothing, so message boxes sit as low as the panel rule allows.
        if (!self.log_visible) return 0;
        var rows: [LOG_ROWS]LogRow = undefined;
        const n = self.log_rows_for(&rows, text_width);
        if (n == 0) return 0;
        return @as(i32, @intCast(n)) * LOG_ROW + 6;
    }

    /// The right edge of the message log. The distaff panel owns the band's right side, so text
    /// wraps before it instead of running under the staff (P42-06).
    fn log_right(self: *const DisplayWindow, distaff: bool) i32 {
        if (!distaff) return self.width - 24;
        const panel = get_distaff_panel_rect(self.width, self.height);
        return @max(144, panel.x - 12);
    }

    /// The log's rows, top to bottom. Lines are wrapped at breaks and spaces to the band's width. The
    /// newest line takes up to `LOG_ROWS` rows (its last row cut with "..." if it needs more);
    /// older lines follow above it while every row of theirs fits, so no line shows in part.
    fn log_rows(self: *const DisplayWindow, out: *[LOG_ROWS]LogRow) usize {
        return self.log_rows_for(out, self.log_right(false) - 24);
    }

    fn log_rows_for(self: *const DisplayWindow, out: *[LOG_ROWS]LogRow, text_width: i32) usize {
        const columns: usize = @intCast(@max(1, @divTrunc(text_width, font.char_width(2))));
        // Filled bottom-up into `stack`, then reversed into `out`.
        var stack: [LOG_ROWS]LogRow = undefined;
        var used: usize = 0;
        var age: usize = 0;
        while (age < self.log_count) : (age += 1) {
            const line = self.log_line(self.log_count - 1 - age);
            var wrapped: [LOG_ROWS + 1][]const u8 = undefined;
            var n = dialogue_panel.wrap_tight(line, columns, &wrapped);
            if (age == 0 and n > LOG_ROWS) {
                // The last row keeps the rest of the line, which drawing cuts with "...".
                const start = @intFromPtr(wrapped[LOG_ROWS - 1].ptr) - @intFromPtr(line.ptr);
                wrapped[LOG_ROWS - 1] = line[start..];
                n = LOG_ROWS;
            }
            if (used + n > LOG_ROWS) break;
            var r = n;
            while (r > 0) : (r -= 1) {
                stack[used] = .{ .text = wrapped[r - 1], .age = age };
                used += 1;
            }
        }
        for (0..used) |i| out[i] = stack[used - 1 - i];
        return used;
    }

    /// Decreases simulation clock speed (increases milliseconds per tick) (D-028).
    pub fn speed_slower(self: *DisplayWindow) void {
        self.current_tick_interval_ms = vm_mod.step_tick_interval_slower(self.current_tick_interval_ms);
        self.play_sfx(.click);
        var sbuf: [64]u8 = undefined;
        const msg = if (self.current_tick_interval_ms >= 1000)
            std.fmt.bufPrint(&sbuf, "Speed: {d:.2}s / tick ({d:.1} Hz)", .{
                @as(f32, @floatFromInt(self.current_tick_interval_ms)) / 1000.0,
                1000.0 / @as(f32, @floatFromInt(self.current_tick_interval_ms)),
            }) catch "Speed slowed"
        else
            std.fmt.bufPrint(&sbuf, "Speed: {d}ms / tick ({d:.1} Hz)", .{
                self.current_tick_interval_ms,
                1000.0 / @as(f32, @floatFromInt(self.current_tick_interval_ms)),
            }) catch "Speed slowed";
        self.notice(msg, 60);
    }

    /// Increases simulation clock speed (decreases milliseconds per tick) (D-028).
    pub fn speed_faster(self: *DisplayWindow) void {
        self.current_tick_interval_ms = vm_mod.step_tick_interval_faster(self.current_tick_interval_ms);
        self.play_sfx(.click);
        var sbuf: [64]u8 = undefined;
        const msg = if (self.current_tick_interval_ms >= 1000)
            std.fmt.bufPrint(&sbuf, "Speed: {d:.2}s / tick ({d:.1} Hz)", .{
                @as(f32, @floatFromInt(self.current_tick_interval_ms)) / 1000.0,
                1000.0 / @as(f32, @floatFromInt(self.current_tick_interval_ms)),
            }) catch "Speed increased"
        else
            std.fmt.bufPrint(&sbuf, "Speed: {d}ms / tick ({d:.1} Hz)", .{
                self.current_tick_interval_ms,
                1000.0 / @as(f32, @floatFromInt(self.current_tick_interval_ms)),
            }) catch "Speed increased";
        self.notice(msg, 60);
    }

    /// Displays an active speech balloon or branching dialogue choice tree (P7-04, P13-03, D-009, D-015).
    pub fn show_dialogue(
        self: *DisplayWindow,
        speaker: EntityId,
        speaker_pos: Point,
        speaker_name: []const u8,
        text: []const u8,
        choices: []const []const u8,
    ) void {
        self.show_dialogue_headed(speaker, speaker_pos, speaker_name, "", text, choices);
    }

    /// `show_dialogue` with a prompt heading on its own row under the speaker (P74-18, D-367).
    pub fn show_dialogue_headed(
        self: *DisplayWindow,
        speaker: EntityId,
        speaker_pos: Point,
        speaker_name: []const u8,
        heading: []const u8,
        text: []const u8,
        choices: []const []const u8,
    ) void {
        var sb = SpeechBalloon{
            .speaker = speaker,
            .speaker_pos = speaker_pos,
            .speaker_name = undefined,
            .speaker_name_len = 0,
            .text = undefined,
            .text_len = 0,
            .ticks_remaining = if (choices.len > 0) std.math.maxInt(u32) else 360,
            .choices = undefined,
            .choice_lens = @as([9]u8, @splat(0)),
            .choice_count = 0,
            .scroll_offset = 0,
        };

        // The panel shows a display name: `HarbourWarden` reads `Harbour Warden` (D-077).
        const shown = dialogue_panel.display_name(speaker_name, &sb.speaker_name);
        const shown_fit = font.truncate_utf8(shown, sb.speaker_name.len);
        const nlen = shown_fit.len;
        if (@intFromPtr(shown.ptr) != @intFromPtr(&sb.speaker_name)) @memcpy(sb.speaker_name[0..nlen], shown_fit);
        sb.speaker_name_len = @intCast(nlen);

        // Cut lines end in "..." (D-366); the frame has cut them already, so this matters only
        // for a proof's own call.
        sb.text_len = @intCast(text_limits.fit(&sb.text, text).len);
        sb.heading_len = @intCast(text_limits.fit(&sb.heading, heading).len);

        for (choices, 0..) |c_text, i| {
            if (i >= 9) break;
            sb.choice_lens[i] = @intCast(text_limits.fit(&sb.choices[i], c_text).len);
            sb.choice_count += 1;
        }

        self.active_balloon = sb;
    }

    /// Mirrors the frame's dialogue channel into the balloon overlay (P32-30, D-046). A new
    /// revision replaces the balloon; a closed set dismisses only a balloon this opened.
    pub fn sync_dialogue_balloon(self: *DisplayWindow, frame: *const RenderFrame) void {
        if (frame.dialogue.active) {
            if (!self.balloon_from_frame or self.balloon_revision != frame.dialogue.revision) {
                var choices: [dialogue_mod.MAX_CHOICES][]const u8 = undefined;
                const count: usize = @intCast(frame.dialogue.choice_count);
                for (0..count) |i| choices[i] = frame.dialogue.get_choice(i);
                const pt = world_to_screen(frame.dialogue.x, frame.dialogue.y, self.width, self.height);
                self.show_dialogue_headed(
                    frame.dialogue.speaker,
                    pt,
                    frame.dialogue.get_speaker_name(),
                    frame.dialogue.get_heading(),
                    frame.dialogue.get_prompt(),
                    choices[0..count],
                );
                self.balloon_revision = frame.dialogue.revision;
                self.balloon_from_frame = true;
            }
            if (self.active_balloon) |*b| {
                const pname = display_mod.portrait_of(frame, frame.dialogue.speaker);
                b.set_portrait(if (pname != null and has_portrait_art(self.art, pname.?)) pname else null);
            }
        } else if (self.balloon_from_frame) {
            self.dismiss_dialogue();
            self.balloon_from_frame = false;
        }
    }

    /// The panel geometry for `balloon` in this window, leaving room for the command bar.
    /// Where a dialogue or message card sits: on the stage's bottom edge, clear of the log
    /// (D-080), or centred in the stage for a `cards: centred` game (D-376).
    pub fn place_card(self: *const DisplayWindow, panel: DialoguePanel) DialoguePanel {
        return if (self.cards_centred) centre_panel(panel, self.log_reserve(), self.height) else lift_panel(panel, self.log_reserve());
    }

    pub fn dialogue_panel_for(self: *const DisplayWindow, balloon: *const SpeechBalloon) DialoguePanel {
        return self.place_card(get_dialogue_panel(balloon, self.width, self.height, self.bar_on() and !self.show_console));
    }

    /// A person's pose with talking set (D-298): standing while their line's time runs or while
    /// their click-through message waits. A walk wins, so a walking speaker keeps walking.
    pub fn talking_pose(self: *const DisplayWindow, e: RenderEntity) image_mod.Pose {
        var pose = e.pose;
        if (pose.walk != null) return pose;
        const queue = self.talk_messages orelse &self.messages;
        const held = if (queue.front()) |beat| beat.who().len > 0 and std.mem.eql(u8, beat.who(), e.get_name()) else false;
        pose.talk = held or self.talk.talking(e.entity, self.animation_clock);
        return pose;
    }

    /// Queues a click-through message (D-080). `speaker` is an entity name or empty.
    pub fn queue_message(self: *DisplayWindow, speaker: []const u8, text: []const u8) void {
        self.messages.push(speaker, text);
        if (self.messages.pending()) self.hovered_choice = null;
    }

    /// Queues a message that has not been logged yet (a duel's exchange); one dropped for a
    /// full queue goes to the log instead, so no line is lost unseen (P74-17, D-366).
    pub fn queue_or_log(self: *DisplayWindow, speaker: []const u8, text: []const u8) void {
        if (self.messages.push_or_drop(speaker, text)) {
            var buf: [text_limits.LOG_LINE]u8 = undefined;
            self.log_only(beats_mod.log_form(speaker, text, &buf));
        }
        if (self.messages.pending()) self.hovered_choice = null;
    }

    /// F8 (D-333): shows or hides the developer HUD. The log follows it, except in a
    /// `speech: log` game, whose log always shows (`log_always`).
    pub fn toggle_dev_hud(self: *DisplayWindow) void {
        self.dev_hud = !self.dev_hud;
        self.settle_log();
    }

    /// Whether the clock, the music, and the display's animations wait for the player: the game
    /// is paused, or the desktop's P menu is open (P75-02, D-381).
    pub fn holds_clock(self: *const DisplayWindow) bool {
        return self.menu.open;
    }

    /// Whether the keys that pause, step, rewind, and scrub answer (D-380): while the developer
    /// HUD shows, or in a game that opened with it, whose page buttons press the same keys.
    pub fn clock_keys(self: *const DisplayWindow) bool {
        return self.dev_hud or self.clock_keys_always;
    }

    fn settle_log(self: *DisplayWindow) void {
        self.log_visible = self.dev_hud or (self.log_always and !self.log_hidden);
    }

    /// Whether the player may hide the log now: a game whose log fades, under its player HUD. The
    /// developer HUD always shows the log.
    pub fn log_toggles(self: *const DisplayWindow) bool {
        return self.log_fades and self.log_always and !self.dev_hud;
    }

    /// The L key. In a game with a command bar it only brings the log back whole: a player who
    /// types "look" without pressing Enter first must not lose what is said (Q-048, D-389). In
    /// one without, it is the switch.
    pub fn log_key(self: *DisplayWindow) void {
        if (!self.log_toggles()) return;
        if (!self.command_bar_enabled) return self.toggle_log();
        self.log_hidden = false;
        self.log_since = null;
        self.settle_log();
    }

    /// The log's switch (P74-29, D-379), which a page's Log button presses: hides the log while
    /// any of it shows, else brings it back whole.
    pub fn toggle_log(self: *DisplayWindow) void {
        if (!self.log_toggles()) return;
        self.log_hidden = !self.log_hidden and self.log_opacity() > 0;
        self.log_since = null;
        self.settle_log();
    }

    /// Sets whether the log fades, from the host's program.
    pub fn set_log_fades(self: *DisplayWindow, on: bool) void {
        self.log_fades = on;
        if (!on) self.log_hidden = false;
        self.settle_log();
    }

    /// How much of the log shows, 0 to 255, on the display clock. A clock set back starts the
    /// wait again. After `game over` it stays: the ending and what may be typed next are in it,
    /// and no line will come to bring it back (P76-06, D-388).
    pub fn log_opacity(self: *const DisplayWindow) u8 {
        if (!self.log_toggles() or self.menu.over) return 255;
        const since = self.log_since orelse return 255;
        if (self.animation_clock < since) return 255;
        const age = self.animation_clock - since;
        if (age <= LOG_SHOW_FRAMES) return 255;
        if (age >= LOG_SHOW_FRAMES + LOG_FADE_FRAMES) return 0;
        return @intCast((LOG_SHOW_FRAMES + LOG_FADE_FRAMES - age) * 255 / LOG_FADE_FRAMES);
    }

    /// The player HUD or the developer HUD (D-333), from the host's start.
    pub fn set_dev_hud(self: *DisplayWindow, on: bool, log_always: bool) void {
        self.dev_hud = on;
        self.clock_keys_always = on;
        self.log_always = log_always;
        self.settle_log();
    }

    /// `speech: above` (P72-04, D-352): draws `text` over the entity named `who` for its talk
    /// time. A speaker not on the stage when it draws is handed back through `take_spilled`, so
    /// the host can open a timed message box and the line is still read. The host sends
    /// narration (no speaker) straight to a box.
    pub fn say_above(self: *DisplayWindow, who: []const u8, text: []const u8) bool {
        return self.balloons.push(who, text);
    }

    /// The lines `say_above` could not draw, oldest first; the caller queues each as a message
    /// and the list is emptied.
    pub fn take_spilled(self: *DisplayWindow) []const balloons_mod.Balloon {
        const n = self.spilled.count;
        self.spilled.count = 0;
        return self.spilled.items[0..n];
    }

    /// True while a click-through message waits to be dismissed.
    pub fn has_messages(self: *const DisplayWindow) bool {
        return self.messages.pending();
    }

    /// `speech: timed` (D-332): closes the message showing now once its speaker would stop
    /// talking (`talk.frames_for`, D-298), on this window's display clock. A host calls it each
    /// frame; true when a message closed.
    pub fn expire_message(self: *DisplayWindow) bool {
        const frames = if (self.messages.front()) |beat| talk_mod.frames_for(beat.text().len) else 0;
        return self.messages.expire(self.animation_clock, frames);
    }

    /// Dismisses active speech balloon.
    pub fn dismiss_dialogue(self: *DisplayWindow) void {
        self.active_balloon = null;
        self.hovered_choice = null;
    }

    /// Appends a line to the REPL console history buffer (P9-03, D-011).
    /// The State tab of the drawer (P27-01, D-058): the focused entity with its neighbours on a
    /// ring and the facts between them as labelled arrows, its value and state facts listed on
    /// the right, coloured by remaining ticks.
    /// Drops a focus the frame no longer mentions (after a rewind or a load) along with the
    /// history built on it, then clamps the selection to the ring (D-059).
    fn inspector_sync(self: *DisplayWindow, facts: []const display_mod.RenderDebugFact) void {
        if (self.inspector_focus) |f| {
            if (!state_graph.mentions(facts, f)) {
                self.inspector_focus = null;
                self.inspector_history_len = 0;
                self.inspector_selected = 0;
            }
        }
    }

    /// The explicit focus, else the best-connected entity under the filter, else the
    /// best-connected entity overall, so a filter with no edges still has a centre.
    fn inspector_resolved_focus(self: *const DisplayWindow, facts: []const display_mod.RenderDebugFact) ?display_mod.EntityId {
        return self.inspector_focus orelse state_graph.default_focus(facts, self.inspector_filter) orelse state_graph.default_focus(facts, .{});
    }

    /// The facts the State page and the debug overlay show: the story's, and the engine's `#`
    /// bookkeeping too once `show_engine_facts` is on (the State page's E key, D-180).
    pub fn shown_facts(self: *const DisplayWindow, frame: *const RenderFrame) []const display_mod.RenderDebugFact {
        const all = frame.debug_facts[0..frame.debug_fact_count];
        return if (self.show_engine_facts) all else all[0..display_mod.story_fact_count(all)];
    }

    pub fn inspector_layout(self: *DisplayWindow, frame: *const RenderFrame) ?state_graph.Layout {
        const facts = self.shown_facts(frame);
        self.inspector_sync(facts);
        const focus = self.inspector_resolved_focus(facts) orelse return null;
        const g = inspector_geometry(inspector_rect(self.width, self.height));
        const layout = state_graph.build(facts, focus, self.inspector_filter, g.cx, g.cy, g.rx, g.ry);
        if (self.inspector_selected >= layout.ring_len) self.inspector_selected = 0;
        return layout;
    }

    /// Centres on `entity`, remembering the old centre for Backspace.
    fn inspector_recentre(self: *DisplayWindow, from: display_mod.EntityId, entity: display_mod.EntityId) void {
        if (self.inspector_history_len == INSPECTOR_HISTORY) {
            std.mem.copyForwards(display_mod.EntityId, self.inspector_history[0 .. INSPECTOR_HISTORY - 1], self.inspector_history[1..INSPECTOR_HISTORY]);
            self.inspector_history_len -= 1;
        }
        self.inspector_history[self.inspector_history_len] = from;
        self.inspector_history_len += 1;
        self.inspector_focus = entity;
        self.inspector_selected = 0;
    }

    /// State page keys (P27-03, D-059). Returns true when the key was a navigation key.
    pub fn inspector_key(self: *DisplayWindow, frame: *const RenderFrame, sym: Keycode) bool {
        const facts = self.shown_facts(frame);
        const layout = self.inspector_layout(frame);
        const ring_len = if (layout) |l| l.ring_len else 0;
        switch (sym) {
            Keys.right, Keys.left => {
                if (ring_len == 0) return true;
                self.inspector_selected = if (sym == Keys.right)
                    (self.inspector_selected + 1) % ring_len
                else
                    (self.inspector_selected + ring_len - 1) % ring_len;
            },
            Keys.enter, Keys.kp_enter => {
                const l = layout orelse return true;
                if (ring_len == 0) return true;
                self.inspector_recentre(l.center.entity, l.ring[self.inspector_selected].entity);
            },
            Keys.backspace => {
                if (self.inspector_history_len == 0) return true;
                self.inspector_history_len -= 1;
                self.inspector_focus = self.inspector_history[self.inspector_history_len];
                self.inspector_selected = 0;
            },
            Keys.home => {
                self.inspector_focus = null;
                self.inspector_history_len = 0;
                self.inspector_selected = 0;
            },
            key('e') => {
                // Engine bookkeeping in or out of the view (D-180); reset navigation and filter
                // because the visible set and focus may no longer match.
                self.show_engine_facts = !self.show_engine_facts;
                self.inspector_focus = null;
                self.inspector_history_len = 0;
                self.inspector_selected = 0;
                self.inspector_filter = .{};
                return true;
            },
            key('f') => {
                self.inspector_filter = state_graph.next_filter(facts, self.inspector_filter);
                self.inspector_selected = 0;
            },
            else => return false,
        }
        self.play_sfx(.click);
        return true;
    }

    /// A click on a ring node recentres on it, as Enter does on the selection.
    pub fn inspector_click(self: *DisplayWindow, frame: *const RenderFrame, x: i32, y: i32) bool {
        const layout = self.inspector_layout(frame) orelse return false;
        const ring = layout.hit_ring(x, y, 14) orelse return false;
        self.inspector_recentre(layout.center.entity, layout.ring[ring].entity);
        self.play_sfx(.click);
        return true;
    }

    pub fn draw_state_inspector(self: *DisplayWindow, frame: *const RenderFrame, drect: Rect) void {
        const facts = self.shown_facts(frame);
        const g = inspector_geometry(drect);
        const area_x = g.area_x;
        const top = g.top;
        const area_w = g.area_w;
        const area_h = g.area_h;
        self.fill_rect(area_x, top, area_w, area_h, Color{ .r = 9, .g = 14, .b = 26, .a = 250 });
        self.draw_rect_outline(area_x, top, area_w, area_h, Color{ .r = 51, .g = 65, .b = 85 });

        var footer_buf: [160]u8 = undefined;
        const footer = std.fmt.bufPrint(
            &footer_buf,
            "TICK {d} | {d} FACTS | FILTER {s} | ARROWS SELECT, ENTER CENTRE, BKSP BACK, HOME RESET, F FILTER",
            .{ frame.tick, facts.len, self.inspector_filter.label() },
        ) catch "";
        self.draw_text(footer, area_x + 10, top + area_h - 16, 1, Color.hud_subtext);

        const maybe_layout = self.inspector_layout(frame);
        const layout = maybe_layout orelse {
            self.draw_text("No fact links two entities yet.", area_x + 20, top + 20, 2, Color.hud_subtext);
            return;
        };
        const focus = layout.center.entity;
        const graph_w = g.graph_w;
        const cx = g.cx;
        const cy = g.cy;

        for (layout.edges[0..layout.edge_len]) |edge| {
            const f = &facts[edge.fact];
            const node = layout.ring[edge.ring];
            const line_col = if (state_graph.is_belief(f)) INSPECTOR_BELIEF else band_color(state_graph.band(f, frame.tick));
            self.draw_line(cx, cy, node.x, node.y, line_col);
            // The arrowhead sits near the object's end of the edge.
            const tip_x = if (edge.outward) node.x + @divTrunc(cx - node.x, 5) else cx + @divTrunc(node.x - cx, 5);
            const tip_y = if (edge.outward) node.y + @divTrunc(cy - node.y, 5) else cy + @divTrunc(node.y - cy, 5);
            self.fill_circle(tip_x, tip_y, 4, line_col);
            self.draw_text(f.get_relation(), @divTrunc(cx + node.x, 2) - 30, @divTrunc(cy + node.y, 2) - 10, 1, band_color(state_graph.band(f, frame.tick)));
        }
        for (layout.ring_nodes(), 0..) |node, r| {
            if (r == self.inspector_selected) self.draw_circle_outline(node.x, node.y, 16, INSPECTOR_ACCENT);
            self.fill_circle(node.x, node.y, 12, Color{ .r = 51, .g = 65, .b = 85 });
            self.draw_text(state_graph.name_of(facts, node.entity), node.x - 30, node.y + 16, 1, Color.hud_text);
        }
        self.fill_circle(cx, cy, 18, INSPECTOR_ACCENT);
        self.draw_text(state_graph.name_of(facts, focus), cx - 30, cy + 22, 2, Color.white);
        if (layout.hidden_neighbours > 0) {
            var more_buf: [32]u8 = undefined;
            self.draw_text(std.fmt.bufPrint(&more_buf, "+{d} MORE", .{layout.hidden_neighbours}) catch "", area_x + 10, top + 10, 1, Color.hud_subtext);
        }

        const list_x = area_x + graph_w + 10;
        self.draw_line(list_x - 10, top + 8, list_x - 10, top + area_h - 24, Color{ .r = 51, .g = 65, .b = 85 });
        self.draw_text("STATES & VALUES", list_x, top + 10, 1, Color.hud_subtext);
        var y = top + 28;
        const shown_states = @min(layout.listed_len, 4);
        for (layout.listed[0..shown_states]) |i| {
            const f = &facts[i];
            var line_buf: [64]u8 = undefined;
            const line = if (f.object_raw == 0)
                f.get_relation()
            else
                std.fmt.bufPrint(&line_buf, "{s} = {s}", .{ f.get_relation(), f.get_object() }) catch f.get_relation();
            self.draw_text(line, list_x, y, 1, band_color(state_graph.band(f, frame.tick)));
            if (f.expires_at_tick > 0 and !f.recently_expired) {
                var exp_buf: [24]u8 = undefined;
                self.draw_text(std.fmt.bufPrint(&exp_buf, "until {d}", .{f.expires_at_tick}) catch "", list_x + 150, y, 1, Color.hud_subtext);
            }
            y += 14;
        }
        const hidden_states = layout.hidden_listed + layout.listed_len - shown_states;
        if (hidden_states > 0) {
            var more_buf: [32]u8 = undefined;
            self.draw_text(std.fmt.bufPrint(&more_buf, "+{d} MORE", .{hidden_states}) catch "", list_x, y, 1, Color.hud_subtext);
            y += 14;
        }

        y += 8;
        self.draw_line(list_x, y, area_x + area_w - 10, y, Color{ .r = 51, .g = 65, .b = 85 });
        y += 10;
        if (frame.dialogue.active) {
            var dialogue_title_buf: [80]u8 = undefined;
            const dialogue_title = std.fmt.bufPrint(&dialogue_title_buf, "DIALOGUE: {s}", .{frame.dialogue.get_speaker_name()}) catch "DIALOGUE";
            self.draw_text(dialogue_title, list_x, y, 1, Color.hud_subtext);
            y += 15;
            for (frame.dialogue.branches[0..frame.dialogue.branch_count]) |*branch| {
                var branch_buf: [96]u8 = undefined;
                const branch_line = std.fmt.bufPrint(&branch_buf, "{s} {s}", .{ if (branch.active) "+" else "x", branch.get_text() }) catch branch.get_text();
                self.draw_text(branch_line, list_x, y, 1, if (branch.active) Color.status_running else Color.cue_alert);
                y += 11;
                if (!branch.active and branch.failure_len > 0) {
                    var failure_buf: [112]u8 = undefined;
                    const failure_line = std.fmt.bufPrint(&failure_buf, "  {s}", .{branch.get_failure()}) catch branch.get_failure();
                    self.draw_text(failure_line, list_x, y, 1, Color{ .r = 248, .g = 113, .b = 113 });
                    y += 10;
                }
            }
        } else {
            self.draw_text("DIALOGUE: NONE OPEN", list_x, y, 1, Color.hud_subtext);
            y += 15;
        }

        y += 6;
        self.draw_line(list_x, y, area_x + area_w - 10, y, Color{ .r = 51, .g = 65, .b = 85 });
        y += 10;
        self.draw_text("NEXT TO HAPPEN", list_x, y, 1, Color.hud_subtext);
        y += 15;
        const next = state_graph.next_expiring(facts, frame.tick);
        const row_budget: usize = @intCast(@max(0, @divTrunc(top + area_h - 24 - y, 12)));
        const shown_next = @min(next.len, row_budget);
        for (next.facts[0..shown_next]) |i| {
            const f = &facts[i];
            var next_buf: [128]u8 = undefined;
            const line = std.fmt.bufPrint(
                &next_buf,
                "T{d} (+{d}) {s}({s}, {s})",
                .{ f.expires_at_tick, f.expires_at_tick - frame.tick, f.get_relation(), f.get_subject(), f.get_object() },
            ) catch "?";
            self.draw_text(line, list_x, y, 1, band_color(state_graph.band(f, frame.tick)));
            y += 12;
        }
        if (next.len == 0) {
            self.draw_text("No scheduled expirations.", list_x, y, 1, Color.hud_subtext);
        } else if (next.hidden + next.len - shown_next > 0) {
            var more_buf: [32]u8 = undefined;
            self.draw_text(std.fmt.bufPrint(&more_buf, "+{d} LATER", .{next.hidden + next.len - shown_next}) catch "", list_x, y, 1, Color.hud_subtext);
        }
    }

    /// Turns the command bar on or off. Turning it off also unfocuses it.
    /// The script's button keys, in button order (P50-24, D-221): an uppercase letter, or 0
    /// for a button with no key. At most eight; more are ignored.
    pub fn set_button_keys(self: *DisplayWindow, keys: []const u8) void {
        self.button_count = @min(keys.len, self.button_keys.len);
        @memcpy(self.button_keys[0..self.button_count], keys[0..self.button_count]);
    }

    /// Sets the script's `verbset`s (P68-01, D-319) and resets custom verb selection.
    pub fn set_verbsets(self: *DisplayWindow, verbsets: []const command_mod.VerbSetDecl) void {
        self.verbsets = verbsets;
        self.active_custom_verb = 0;
        self.last_verbset = .none;
    }

    /// Returns the display name of `selected_tool_actor` while still present and `Usable` in
    /// `frame`, else null (P68-04, D-322).
    pub fn selected_tool_name(self: *const DisplayWindow, frame: *const RenderFrame) ?[]const u8 {
        const tool = self.selected_tool_actor orelse return null;
        for (frame.entities[0..frame.entity_count]) |e| {
            if (e.entity == tool and e.usable) return words(e.get_name());
        }
        return null;
    }

    /// The sentence over the verb bar: the verb, the item in hand, and what is under the pointer.
    /// Null when there is nothing to say. The phone panel shows it too (P76-05, D-387).
    pub fn action_sentence(self: *const DisplayWindow, frame: *const RenderFrame, active_vs: ?*const command_mod.VerbSetDecl, buf: []u8) ?[]const u8 {
        var sentence: ?[]const u8 = null;
        const held_name: ?[]const u8 = if (self.selected_inventory_item) |sel_idx|
            (if (sel_idx < frame.inventory_count) words(frame.inventory[sel_idx].get_name()) else null)
        else
            self.selected_tool_name(frame);

        if (held_name) |sel_name| {
            if (self.selected_inventory_item != null and self.hovered_party_member != null) {
                const p_idx = self.hovered_party_member.?;
                if (p_idx < frame.party_count) {
                    const target_name = words(frame.party[p_idx].get_name());
                    if (p_idx == frame.active_party_index) {
                        sentence = std.fmt.bufPrint(buf, "[IN HAND: {s}] (Current character)", .{sel_name}) catch null;
                    } else {
                        sentence = std.fmt.bufPrint(buf, "Give {s} to {s}", .{ sel_name, target_name }) catch null;
                    }
                }
            } else if (self.hovered_actor) |act_idx| {
                if (act_idx < frame.entity_count) {
                    sentence = std.fmt.bufPrint(buf, "Use {s} on {s}", .{ sel_name, words(frame.entities[act_idx].get_name()) }) catch null;
                }
            } else if (self.hovered_hotspot) |hs_idx| {
                if (hs_idx < frame.hotspot_count) {
                    sentence = std.fmt.bufPrint(buf, "Use {s} on {s}", .{ sel_name, words(frame.hotspots[hs_idx].get_name()) }) catch null;
                }
            } else if (self.hovered_wp) |wp_id| {
                for (frame.waypoints[0..frame.waypoint_count]) |wp| {
                    if (wp.id == wp_id) {
                        sentence = std.fmt.bufPrint(buf, "Use {s} on {s}", .{ sel_name, words(wp.get_name()) }) catch null;
                        break;
                    }
                }
            } else {
                sentence = std.fmt.bufPrint(buf, "[IN HAND: {s}] (Click target/item to use | Right-Click to cancel)", .{sel_name}) catch null;
            }
        } else {
            const verb_word = if (active_vs) |vs| vs.verbs[self.active_custom_verb].word else switch (self.active_verb) {
                .walk => "Walk to",
                .look_at => "Look at",
                .talk_to => "Talk to",
                .pick_up => "Take",
                .use_with => "Use",
            };
            if (self.hovered_party_member) |p_idx| {
                if (p_idx < frame.party_count) {
                    const target_name = words(frame.party[p_idx].get_name());
                    if (p_idx == frame.active_party_index) {
                        sentence = std.fmt.bufPrint(buf, "{s} (Active Character)", .{target_name}) catch null;
                    } else {
                        sentence = std.fmt.bufPrint(buf, "Switch to {s}", .{target_name}) catch null;
                    }
                }
            } else if (self.hovered_actor) |act_idx| {
                if (act_idx < frame.entity_count) {
                    sentence = std.fmt.bufPrint(buf, "{s} {s}", .{ verb_word, words(frame.entities[act_idx].get_name()) }) catch null;
                }
            } else if (self.hovered_hotspot) |hs_idx| {
                if (hs_idx < frame.hotspot_count) {
                    sentence = std.fmt.bufPrint(buf, "{s} {s}", .{ verb_word, words(frame.hotspots[hs_idx].get_name()) }) catch null;
                }
            } else if (active_vs == null) if (self.hovered_wp) |wp_id| {
                for (frame.waypoints[0..frame.waypoint_count]) |wp| {
                    if (wp.id == wp_id) {
                        sentence = std.fmt.bufPrint(buf, "Walk to {s}", .{words(wp.get_name())}) catch null;
                        break;
                    }
                }
            };
        }
        return sentence;
    }

    /// Returns true when the stage HUD chrome should be drawn and clicked (P68-02, D-320).
    pub fn chrome_visible(self: *const DisplayWindow, frame: *const RenderFrame) bool {
        return self.show_stage_chrome and !frame.hud_hidden;
    }

    /// Returns the active custom `verbset` for `frame`, resetting `active_custom_verb` when the
    /// active set changes.
    pub fn sync_verbset(self: *DisplayWindow, frame: *const RenderFrame) ?*const command_mod.VerbSetDecl {
        self.hud_hidden_active = frame.hud_hidden;
        if (self.selected_tool_actor != null and self.selected_tool_name(frame) == null) {
            self.selected_tool_actor = null;
        }
        const vs = display_mod.active_verbset(self.verbsets, frame);
        const cur: display_mod.EntityId = if (vs) |s| s.entity else .none;
        if (cur != self.last_verbset) {
            self.last_verbset = cur;
            self.active_custom_verb = 0;
        }
        if (vs) |s| {
            if (self.active_custom_verb >= s.verbs.len) self.active_custom_verb = 0;
        }
        return vs;
    }

    /// A click on the drawn command bar focuses it (D-296), as Enter does; true when it did.
    /// Hosts test it before the world, so the click is not also a WALK to the ground beneath.
    /// True when the typed-command bar is drawn this frame (D-334).
    pub fn command_bar_shown(self: *const DisplayWindow, frame: *const RenderFrame) bool {
        return self.chrome_visible(frame) and self.bar_on() and !self.show_console;
    }

    pub fn command_bar_click(self: *DisplayWindow, x: i32, y: i32) bool {
        if (!self.bar_on() or self.show_console) return false;
        if (!get_command_bar_rect(self.width, self.height).contains(x, y)) return false;
        self.command_bar_focused = true;
        return true;
    }

    /// The bar is on: the deck turned it on, or an ask is open (P74-10, D-362).
    pub fn bar_on(self: *const DisplayWindow) bool {
        return self.command_bar_enabled or self.ask_open;
    }

    /// Follows the frame's ask (P74-10, D-362): as one opens the bar takes focus and drops any
    /// half-typed command, since the next line answers the ask.
    pub fn follow_ask(self: *DisplayWindow, frame: *const RenderFrame) void {
        const asking = frame.asking();
        if (asking and !self.ask_open) {
            self.command_bar_focused = true;
            self.command_len = 0;
            self.command_history_cursor = null;
        }
        self.ask_open = asking;
    }

    pub fn enable_command_bar(self: *DisplayWindow, enabled: bool) void {
        self.command_bar_enabled = enabled;
        if (!enabled) self.command_bar_focused = false;
    }

    fn add_command_history(self: *DisplayWindow, text: []const u8) void {
        if (self.command_history_count == self.command_history.len) {
            var i: usize = 0;
            while (i + 1 < self.command_history.len) : (i += 1) {
                self.command_history[i] = self.command_history[i + 1];
                self.command_history_lens[i] = self.command_history_lens[i + 1];
            }
            self.command_history_count -= 1;
        }
        const idx = self.command_history_count;
        const len = @min(text.len, self.command_history[idx].len);
        @memcpy(self.command_history[idx][0..len], text[0..len]);
        self.command_history_lens[idx] = len;
        self.command_history_count += 1;
    }

    /// True when a number key should answer an open choice set although the bar has focus
    /// (D-142): the bar is focused and empty, so the digit cannot be part of a command being
    /// typed, and the digit names one of the `choice_count` options waiting. With text in the
    /// bar, or a digit past the last option, the digit stays text.
    pub fn command_bar_yields_digit(self: *const DisplayWindow, choice_count: usize, ch: u8) bool {
        if (!self.command_bar_focused or self.command_len != 0 or ch < '1' or ch > '9') return false;
        return ch - '1' < choice_count;
    }

    /// SDL_TEXTINPUT for the focused bar: the digit whose key-down just answered a choice
    /// (D-142) is dropped once, and any other text is typed.
    pub fn command_bar_text_event(self: *DisplayWindow, typed: []const u8) void {
        const swallow = self.command_bar_swallow_digit and typed.len == 1 and typed[0] >= '1' and typed[0] <= '9';
        self.command_bar_swallow_digit = false;
        if (!swallow) self.command_bar_text(typed);
    }

    /// Appends typed text to the focused command bar; editing ends any history browsing. The
    /// browser runtime calls it with the characters a page forwards (P34-04).
    pub fn command_bar_text(self: *DisplayWindow, text: []const u8) void {
        for (text) |ch| {
            if (self.command_len == self.command_input.len) break;
            // An answer takes printable ASCII up to its cap; other keys are ignored (P74-10).
            if (self.ask_open and (!ask_mod.plain_char(ch) or self.command_len >= ask_mod.MAX_ANSWER)) continue;
            self.command_input[self.command_len] = ch;
            self.command_len += 1;
        }
        self.command_history_cursor = null;
    }

    fn recall_command(self: *DisplayWindow, idx: usize) void {
        const len = self.command_history_lens[idx];
        @memcpy(self.command_input[0..len], self.command_history[idx][0..len]);
        self.command_len = len;
    }

    /// The character a number key types, top row or keypad; null for any other key.
    fn choice_digit(sym: Keycode) ?u8 {
        if (sym >= c.SDLK_1 and sym <= c.SDLK_9) return @intCast('1' + (sym - c.SDLK_1));
        if (sym >= c.SDLK_KP_1 and sym <= c.SDLK_KP_9) return @intCast('1' + (sym - c.SDLK_KP_1));
        return null;
    }

    /// Keys while the command bar is focused. Every key is consumed: text arrives separately
    /// (SDL_TEXTINPUT on desktop, forwarded characters in the browser), and a key that also has
    /// a binding must not trigger it. Uses `Keys`, so the browser runtime shares it (P34-04).
    pub fn command_bar_key(self: *DisplayWindow, sym: Keycode) UserAction {
        if (sym == Keys.enter or sym == Keys.kp_enter) {
            if (self.command_len == 0) return .none;
            const line = self.command_input[0..self.command_len];
            self.add_command_history(line);
            const act = UserAction{ .typed_command = .{ .buf = self.command_input, .len = self.command_len } };
            self.command_len = 0;
            self.command_history_cursor = null;
            return act;
        } else if (sym == Keys.escape) {
            // Esc during an ask clears the line and asks again; the bar keeps focus (P74-10).
            if (self.ask_open) {
                self.command_len = 0;
            } else self.command_bar_focused = false;
            self.command_history_cursor = null;
        } else if (self.ask_open) {
            // History and completion offer commands, not answers.
            if (sym == Keys.backspace and self.command_len > 0) self.command_len -= 1;
        } else if (sym == Keys.backspace) {
            if (self.command_len > 0) self.command_len -= 1;
        } else if (sym == Keys.up) {
            if (self.command_history_count > 0) {
                const cur = self.command_history_cursor orelse self.command_history_count;
                const next = if (cur > 0) cur - 1 else 0;
                self.command_history_cursor = next;
                self.recall_command(next);
            }
        } else if (sym == Keys.down) {
            if (self.command_history_cursor) |cur| {
                if (cur + 1 < self.command_history_count) {
                    self.command_history_cursor = cur + 1;
                    self.recall_command(cur + 1);
                } else {
                    self.command_history_cursor = null;
                    self.command_len = 0;
                }
            }
        } else if (sym == Keys.tab) {
            self.command_len = self.command_words.complete(&self.command_input, self.command_len);
        }
        return .none;
    }

    pub fn add_console_history(self: *DisplayWindow, text: []const u8) void {
        if (self.console_history_count < 5) {
            const idx = self.console_history_count;
            const len = @min(text.len, self.console_history[idx].len);
            @memcpy(self.console_history[idx][0..len], text[0..len]);
            self.console_history_lens[idx] = len;
            self.console_history_count += 1;
        } else {
            var i: usize = 0;
            while (i < 4) : (i += 1) {
                self.console_history[i] = self.console_history[i + 1];
                self.console_history_lens[i] = self.console_history_lens[i + 1];
            }
            const len = @min(text.len, self.console_history[4].len);
            @memcpy(self.console_history[4][0..len], text[0..len]);
            self.console_history_lens[4] = len;
        }
    }

    /// Polls peripheral input events and returns high-level simulation intents (P6-01, P6-03).
    /// Whether the mark under the pointer is what a click would act on, so it may say
    /// "[Walk to ...]": with WALK, marks come first; with another verb, people and props do.
    pub fn mark_hover_walks(self: *const DisplayWindow) bool {
        return self.hover_target() == .mark;
    }

    /// What a click under the pointer would act on, in the order the click handler tries
    /// (D-093): with WALK and nothing in hand, marks, then props, then people; otherwise
    /// people, then props, then marks. Only that one is highlighted, so the highlight never
    /// points at something the click will skip.
    pub fn hover_target(self: *const DisplayWindow) HoverKind {
        if (self.last_verbset == .none and !self.hud_hidden_active and self.active_verb == .walk and self.selected_inventory_item == null and self.selected_tool_actor == null) {
            if (self.hovered_wp != null) return .mark;
            if (self.hovered_hotspot != null) return .prop;
            if (self.hovered_actor != null) return .person;
            return .none;
        }
        if (self.hovered_actor != null) return .person;
        if (self.hovered_hotspot != null) return .prop;
        if (self.last_verbset == .none and !self.hud_hidden_active and self.hovered_wp != null) return .mark;
        return .none;
    }

    /// Polls input (D-092): first hands over a held action once the player has reached its
    /// target, then reads new events. An action that changes what the player is doing (a
    /// walk, another action, a rewind) drops the held one.
    /// What lies under the pointer at `(x, y)`: a dialogue choice, a mark, a prop, a person, a
    /// party portrait. Desktop and browser both call it (D-097), so hover reads the same.
    pub fn update_hover(self: *DisplayWindow, raw: *const RenderFrame, x: i32, y: i32) void {
        const frame = self.moved(raw);
        _ = self.sync_verbset(frame);
        self.hovered_choice = null;
        if (!self.messages.pending()) if (self.active_balloon) |*b| {
            const panel = self.dialogue_panel_for(b);
            self.hovered_choice = hit_test_dialogue_panel(x, y, b, &panel);
        };
        // The stage is hit in room pixels, the camera's edge added (D-308) and a shake's offset
        // taken off (D-310).
        const sp = self.stage_point(x, y);
        self.hovered_wp = hit_test_waypoint(sp.x, sp.y, frame.waypoints[0..frame.waypoint_count], self.width, self.height);
        self.hovered_hotspot = hit_test_hotspot_in(sp.x, sp.y, frame, self.width, self.height, self.art);
        self.hovered_actor = hit_test_actor_in(sp.x, sp.y, frame, self.width, self.height, self.art);
        self.hovered_party_member = hit_test_party_portrait(x, y, frame.party_count, self.width);
    }

    /// Draws the state inspector over the frame without the game menu (D-070, D-097):
    /// the browser's `I` overlay, in the drawer's place and geometry, so its graph is laid out
    /// as the desktop State page lays it out.
    pub fn render_state_overlay(self: *DisplayWindow, frame: *const RenderFrame) void {
        if (self.canvas == null) return;
        self.fill_rect(0, 0, self.width, self.height, Color{ .r = 5, .g = 8, .b = 18, .a = 195 });
        const drect = inspector_rect(self.width, self.height);
        self.fill_rect(drect.x, drect.y, drect.w, drect.h, Color{ .r = 12, .g = 19, .b = 34, .a = 250 });
        self.draw_rect_outline(drect.x, drect.y, drect.w, drect.h, INSPECTOR_ACCENT);
        self.fill_rect(drect.x + 4, drect.y + 4, drect.w - 8, 30, Color{ .r = 22, .g = 32, .b = 54 });
        self.draw_text_fit(
            if (self.menu.open) "=== STATE INSPECTOR ([Esc]: Close | Left/Right: Select | Enter: Centre | Backspace: Back | Home: Reset | F: Filter) ===" else "=== STATE INSPECTOR ([I]: Close | Left/Right: Select | Enter: Centre | Backspace: Back | Home: Reset | F: Filter) ===",
            drect.x + 16,
            drect.y + 14,
            drect.w - 32,
            1,
            INSPECTOR_ACCENT,
        );
        self.draw_state_inspector(frame, drect);
    }

    pub fn poll_events(self: *DisplayWindow, frame: *const RenderFrame) UserAction {
        if (self.is_headless) return .none;
        // The world's own frame: a click finds a person where they are drawn (`poll_input` hit
        // tests `moved`), but the walk it plans reads where the world has everyone (D-312), as
        // the browser's does (D-097).
        if (self.approach_ready(frame)) |held| return held;
        const action = self.poll_input(frame);
        if (self.approach) |*a| {
            if (a.fresh) {
                a.fresh = false;
            } else if (cancels_approach(action)) {
                self.approach = null;
            }
        }
        return action;
    }

    /// An action on a person or prop goes to the host once the player stands at the mark
    /// beside it (D-092). LOOK, the player itself, a frame with no player on stage, and a
    /// player already there act at once; otherwise the window walks the player and holds the
    /// action. `target_wp` is the mark to reach.
    /// The spot past the mark the last WALK click on a walk area picked (D-282), cleared as
    /// it is read, so a host reads it once beside the `walk_player` it came with.
    pub fn take_walk_spot(self: *DisplayWindow) ?WalkSpot {
        defer self.walk_spot = null;
        return self.walk_spot;
    }

    pub fn approach_then(self: *DisplayWindow, frame: *const RenderFrame, action: UserAction, target_wp: ?WaypointId, target_name: []const u8) UserAction {
        const wp = target_wp orelse return action;
        const player = player_on_stage(frame) orelse return action;
        if (player.current_wp == wp and !player.is_moving) return action;
        self.approach = .{ .action = action, .wp = wp, .asked_tick = frame.tick, .fresh = true };
        self.target_wp = wp;
        var buf: [64]u8 = undefined;
        const banner = std.fmt.bufPrint(&buf, "Walking to {s}...", .{target_name}) catch "Walking...";
        self.notice(banner, 60);
        return .{ .walk_player = wp };
    }

    /// Walks the player to stand beside person `actor_idx` (P61-04, D-284) and holds `action`
    /// until it gets there; with no action it is a plain walk. In a scene without walk areas it
    /// is `approach_then` to the person's mark, as before. A player already resting within two
    /// art pixels of the spot acts at once.
    pub fn approach_person(self: *DisplayWindow, frame: *const RenderFrame, action: ?UserAction, actor_idx: usize, name: []const u8) UserAction {
        const target = frame.entities[actor_idx];
        const at = approach_target(frame, self.art, actor_idx) orelse {
            const act = action orelse return .{ .walk_player = target.current_wp };
            return self.approach_then(frame, act, target.current_wp, name);
        };
        const player = player_on_stage(frame) orelse return action orelse .none;
        const here = art_point(player.x, player.y);
        if (!player.is_moving and @abs(@as(i32, here.x) - at.at.x) <= 2 and @abs(@as(i32, here.y) - at.at.y) <= 2) return action orelse .none;
        const t = at.target;
        self.walk_spot = if (t.spot) |spot| .{ .spot = spot, .direct = t.direct } else null;
        self.target_wp = if (t.spot == null) t.mark else null;
        if (action) |act| self.approach = .{ .action = act, .wp = t.mark, .asked_tick = frame.tick, .fresh = true, .to_spot = t.spot != null };
        var buf: [64]u8 = undefined;
        const banner = std.fmt.bufPrint(&buf, "Walking to {s}...", .{name}) catch "Walking...";
        self.notice(banner, 60);
        return .{ .walk_player = t.mark };
    }

    /// Walks the player to prop `hs_idx`'s walk-to point on the floor (P62-02, D-295) and holds
    /// `action` until it gets there; with no action it is a plain walk. The caller checks
    /// `prop_walk_target` first. A player already resting within two art pixels acts at once.
    pub fn approach_prop(self: *DisplayWindow, frame: *const RenderFrame, action: ?UserAction, hs_idx: usize, name: []const u8) UserAction {
        const at = prop_walk_target(frame, self.art, frame.hotspots[hs_idx]) orelse return action orelse .none;
        const player = player_on_stage(frame) orelse return action orelse .none;
        const here = art_point(player.x, player.y);
        if (!player.is_moving and @abs(@as(i32, here.x) - at.at.x) <= 2 and @abs(@as(i32, here.y) - at.at.y) <= 2) return action orelse .none;
        const t = at.target;
        self.walk_spot = if (t.spot) |spot| .{ .spot = spot, .direct = t.direct } else null;
        self.target_wp = if (t.spot == null) t.mark else null;
        if (action) |act| self.approach = .{ .action = act, .wp = t.mark, .asked_tick = frame.tick, .fresh = true, .to_spot = t.spot != null };
        var buf: [64]u8 = undefined;
        const banner = std.fmt.bufPrint(&buf, "Walking to {s}...", .{name}) catch "Walking...";
        self.notice(banner, 60);
        return .{ .walk_player = t.mark };
    }

    /// The held action, once the player has arrived; null while it walks. A walk that ends
    /// somewhere else drops the action with a banner. A host that never starts the walk gets
    /// the action after `APPROACH_GRACE_TICKS`, so nothing is lost.
    fn approach_ready(self: *DisplayWindow, frame: *const RenderFrame) ?UserAction {
        const a = &(self.approach orelse return null);
        const player = player_on_stage(frame) orelse {
            const held = a.action;
            self.approach = null;
            return held;
        };
        if (player.is_moving) {
            a.seen_moving = true;
            return null;
        }
        const arrived = player.current_wp == a.wp and (a.seen_moving or !a.to_spot);
        if (arrived or (!a.seen_moving and frame.tick >= a.asked_tick + APPROACH_GRACE_TICKS)) {
            const held = a.action;
            self.approach = null;
            return held;
        }
        if (a.seen_moving) {
            self.approach = null;
            self.notice("You can't get there from here.", 0);
        }
        return null;
    }

    fn poll_input(self: *DisplayWindow, frame: *const RenderFrame) UserAction {
        const active_vs = self.sync_verbset(frame);
        const chrome = self.chrome_visible(frame);
        var event: c.SDL_Event = undefined;
        var action: UserAction = .none;

        while (c.SDL_PollEvent(&event) != 0) {
            switch (event.type) {
                c.SDL_QUIT => return .quit,
                // SDL's logical size already puts mouse motion and buttons in frame
                // coordinates, letterbox and all, so hit tests read them as they are (D-125).
                c.SDL_MOUSEMOTION => {
                    if (self.menu.open) {
                        self.menu.hover(event.motion.x, event.motion.y, self.width, self.height);
                        continue;
                    }

                    self.update_hover(frame, event.motion.x, event.motion.y);
                },
                c.SDL_MOUSEBUTTONDOWN => {
                    if (self.menu.open) {
                        if (event.button.button != c.SDL_BUTTON_LEFT) return .none;
                        return self.desktop_menu(self.menu_click(frame, event.button.x, event.button.y));
                    }

                    // A waiting message takes any left click as "continue" (D-080).
                    if (self.messages.pending() and event.button.button == c.SDL_BUTTON_LEFT) {
                        _ = self.messages.advance();
                        self.play_sfx(.click);
                        return .none;
                    }

                    if (self.active_balloon) |*b| {
                        const panel = self.dialogue_panel_for(b);
                        if (hit_test_dialogue_panel(event.button.x, event.button.y, b, &panel)) |ch_idx| {
                            self.play_sfx(.dialogue_blip);
                            return .{ .dialogue_choice = ch_idx };
                        } else {
                            self.dismiss_dialogue();
                            self.play_sfx(.click);
                            return .dismiss_dialogue;
                        }
                    }

                    // Distaff note buttons take clicks before the world below them (P22-02, P69-01, D-029)
                    if (frame.distaff.enabled and event.button.button == c.SDL_BUTTON_LEFT) {
                        const dpanel = get_distaff_panel_rect(self.width, self.height);
                        if (dpanel.contains(event.button.x, event.button.y)) {
                            const slots = frame.distaff.effective_slots();
                            if (hit_test_distaff_note_slots(event.button.x, event.button.y, self.width, self.height, frame.distaff.reach, slots)) |deg| {
                                self.audio_bridge.enqueue_note(deg);
                                return .{ .play_note = deg };
                            }
                            return .none;
                        }
                    }

                    if (event.button.button == c.SDL_BUTTON_RIGHT) {
                        // Right-click cancels in-hand item or actor-tool selection if active (P11-03, P68-04)
                        if (self.selected_inventory_item != null or self.selected_tool_actor != null) {
                            self.selected_inventory_item = null;
                            self.selected_tool_actor = null;
                            self.notice("Action cancelled.", 60);
                            self.play_sfx(.click);
                            return .none;
                        }
                        // Otherwise cycles the active verb (P7-02, D-009, P68-01, P68-02)
                        if (active_vs) |vs| {
                            self.active_custom_verb = @intCast((@as(usize, self.active_custom_verb) + 1) % vs.verbs.len);
                            self.play_sfx(.click);
                        } else if (chrome) {
                            self.active_verb = self.active_verb.next();
                            self.play_sfx(.click);
                        }
                    } else if (event.button.button == c.SDL_BUTTON_LEFT) {
                        if (chrome) {
                            // 1. Check Timeline Scrubber (P9-02, D-011)
                            if (if (self.dev_hud) hit_test_timeline(event.button.x, event.button.y, self.width, frame.max_history_tick) else null) |target_tick| {
                                self.play_sfx(.click);
                                return .{ .scrub_to_tick = target_tick };
                            }

                            // A click on the command bar focuses it, and is no walk (D-296).
                            if (self.command_bar_click(event.button.x, event.button.y)) {
                                self.play_sfx(.click);
                                return .none;
                            }

                            // 2. Check Verb Bar buttons
                            if (active_vs) |vs| {
                                if (hit_test_verb_slot(event.button.x, event.button.y, self.height, vs.verbs.len)) |slot| {
                                    if (self.selected_inventory_item != null or self.selected_tool_actor != null) {
                                        self.selected_inventory_item = null;
                                        self.selected_tool_actor = null;
                                        self.notice("Action cancelled.", 60);
                                    }
                                    self.active_custom_verb = slot;
                                    self.play_sfx(.click);
                                    return .none;
                                }
                            } else {
                                const clicked_verb = hit_test_verb_button(event.button.x, event.button.y, self.height);
                                if (clicked_verb) |verb| {
                                    if (self.selected_inventory_item != null or self.selected_tool_actor != null) {
                                        self.selected_inventory_item = null;
                                        self.selected_tool_actor = null;
                                        self.notice("Action cancelled.", 60);
                                    }
                                    self.active_verb = verb;
                                    self.play_sfx(.click);
                                    return .none;
                                }
                            }

                            // 2b. Check Party Member Portraits (P21-01, D-025)
                            const clicked_party_idx = hit_test_party_portrait(event.button.x, event.button.y, frame.party_count, self.width);
                            if (clicked_party_idx) |p_idx| {
                                self.selected_tool_actor = null;
                                if (self.selected_inventory_item) |sel_idx| {
                                    if (p_idx != frame.active_party_index and self.active_verb == .use_with) {
                                        self.selected_inventory_item = null;
                                        self.play_sfx(.combine);
                                        var buf: [64]u8 = undefined;
                                        const iname = if (sel_idx < frame.inventory_count) words(frame.inventory[sel_idx].get_name()) else "item";
                                        const pname = if (p_idx < frame.party_count) words(frame.party[p_idx].get_name()) else "member";
                                        const banner = std.fmt.bufPrint(&buf, "Giving {s} to {s}...", .{ iname, pname }) catch "Transferring item...";
                                        self.notice(banner, 90);
                                        return UserAction{
                                            .transfer_inventory_item = .{
                                                .item_index = sel_idx,
                                                .target_party_index = p_idx,
                                            },
                                        };
                                    } else {
                                        self.selected_inventory_item = null;
                                        self.play_sfx(.click);
                                        return UserAction{
                                            .switch_party_member = p_idx,
                                        };
                                    }
                                } else {
                                    self.play_sfx(.click);
                                    return UserAction{
                                        .switch_party_member = p_idx,
                                    };
                                }
                            }

                            // 3. Check Inventory items (P11-03, D-013, P68-04)
                            const clicked_item_idx = hit_test_inventory_item(event.button.x, event.button.y, self.width, self.height, frame.inventory[0..frame.inventory_count]);
                            if (clicked_item_idx) |idx| {
                                if (self.selected_tool_actor) |tool| {
                                    self.selected_tool_actor = null;
                                    self.play_sfx(.combine);
                                    return .{ .use_actor_on_inventory = .{ .tool_actor = tool, .item_index = idx } };
                                }
                                if (active_vs == null and self.active_verb == .look_at) {
                                    self.play_sfx(.click);
                                    return UserAction{
                                        .interact_inventory = .{
                                            .verb = .look_at,
                                            .item_index = idx,
                                        },
                                    };
                                }
                                if (self.selected_inventory_item) |primary_idx| {
                                    if (primary_idx == idx) {
                                        // Clicking same selected item deselects it
                                        self.selected_inventory_item = null;
                                        self.notice("Item unselected.", 60);
                                        self.play_sfx(.click);
                                        return .none;
                                    } else {
                                        // Combining two distinct inventory items
                                        self.selected_inventory_item = null;
                                        var buf: [64]u8 = undefined;
                                        const p_name = if (primary_idx < frame.inventory_count) words(frame.inventory[primary_idx].get_name()) else "item";
                                        const s_name = if (idx < frame.inventory_count) words(frame.inventory[idx].get_name()) else "item";
                                        const banner = std.fmt.bufPrint(&buf, "Using {s} on {s}...", .{ p_name, s_name }) catch "Combining items...";
                                        self.notice(banner, 90);
                                        self.play_sfx(.combine);
                                        return .{
                                            .combine_inventory_items = .{
                                                .primary_index = primary_idx,
                                                .secondary_index = idx,
                                            },
                                        };
                                    }
                                } else {
                                    // Select item into hand
                                    self.selected_inventory_item = idx;
                                    self.active_verb = .use_with;
                                    var buf: [64]u8 = undefined;
                                    const iname = if (idx < frame.inventory_count) words(frame.inventory[idx].get_name()) else "item";
                                    const banner = std.fmt.bufPrint(&buf, "Use {s} with...", .{iname}) catch "Use item with...";
                                    self.notice(banner, 180);
                                    self.play_sfx(.click);
                                    return .none;
                                }
                            }
                        }

                        if (active_vs == null and !frame.hud_hidden and self.active_verb == .walk) {
                            self.walk_spot = null;
                            if (self.selected_inventory_item != null or self.selected_tool_actor != null) {
                                self.selected_inventory_item = null;
                                self.selected_tool_actor = null;
                                self.notice("Action cancelled.", 60);
                            }

                            // 4a. Check direct Waypoint hit (P3-02, P7-02)
                            const clicked_wp = hit_test_waypoint(
                                event.button.x,
                                event.button.y,
                                frame.waypoints[0..frame.waypoint_count],
                                self.width,
                                self.height,
                            );
                            if (clicked_wp) |wp_id| {
                                self.target_wp = wp_id;
                                self.play_sfx(.footstep);
                                return UserAction{ .walk_player = wp_id };
                            }

                            // 4b. Check Hotspot clicked with WALK -> walk to nearest waypoint to that prop
                            const clicked_hs = hit_test_hotspot_in(
                                event.button.x,
                                event.button.y,
                                frame,
                                self.width,
                                self.height,
                                self.art,
                            );
                            if (clicked_hs) |hs_idx| {
                                const hs = frame.hotspots[hs_idx];
                                // A walk-to point on the floor is walked to as a spot (D-295).
                                if (prop_walk_target(frame, self.art, hs) != null) {
                                    self.play_sfx(.footstep);
                                    return self.approach_prop(frame, null, hs_idx, words(hs.get_name()));
                                }
                                const hs_pt = prop_anchor(self.art, hs, self.width, self.height);
                                if (find_nearest_waypoint(hs_pt.x, hs_pt.y, frame.waypoints[0..frame.waypoint_count], self.width, self.height)) |wp_id| {
                                    self.target_wp = wp_id;
                                    self.play_sfx(.footstep);
                                    var buf: [64]u8 = undefined;
                                    const banner = std.fmt.bufPrint(&buf, "Walking to {s}...", .{words(hs.get_name())}) catch "Walking...";
                                    self.notice(banner, 60);
                                    return UserAction{ .walk_player = wp_id };
                                }
                            }

                            // 4c. Check Actor clicked with WALK -> walk to nearest waypoint to that actor
                            const clicked_actor = hit_test_actor_in(
                                event.button.x,
                                event.button.y,
                                self.moved(frame),
                                self.width,
                                self.height,
                                self.art,
                            );
                            if (clicked_actor) |actor_idx| {
                                const act_ent = frame.entities[actor_idx];
                                const is_player = if (frame.player) |pid| pid.to_int() == act_ent.entity.to_int() else false;
                                if (!is_player) {
                                    if (approach_target(frame, self.art, actor_idx) != null) {
                                        self.play_sfx(.footstep);
                                        const walk = self.approach_person(frame, null, actor_idx, words(act_ent.get_name()));
                                        if (walk == .walk_player) return walk;
                                        return .none;
                                    }
                                }
                                const layout = get_entity_screen_layout(actor_idx, frame.entities[0..frame.entity_count], self.width, self.height);
                                if (find_nearest_waypoint(layout.pos.x, layout.pos.y, frame.waypoints[0..frame.waypoint_count], self.width, self.height)) |wp_id| {
                                    self.target_wp = wp_id;
                                    self.play_sfx(.footstep);
                                    var buf: [64]u8 = undefined;
                                    const banner = std.fmt.bufPrint(&buf, "Approaching {s}...", .{words(act_ent.get_name())}) catch "Walking...";
                                    self.notice(banner, 60);
                                    return UserAction{ .walk_player = wp_id };
                                }
                            }

                            // 4d. Open stage/ground click with WALK -> on a scene with walk areas,
                            // the floor point it picks past the mark nearest it (D-282); otherwise
                            // walk to nearest waypoint
                            if (event.button.y >= 72 and event.button.y < self.height - 76) {
                                const ground = self.stage_point(event.button.x, event.button.y);
                                if (walk_area_target(frame, self.art, ground.x, ground.y, self.width, self.height)) |t| {
                                    // The mark's ring marks a walk that ends on it; a spot has none.
                                    self.target_wp = if (t.spot == null) t.mark else null;
                                    self.walk_spot = if (t.spot) |spot| .{ .spot = spot, .direct = t.direct } else null;
                                    self.play_sfx(.footstep);
                                    self.notice("Walking...", 45);
                                    return UserAction{ .walk_player = t.mark };
                                }
                                if (find_nearest_waypoint(ground.x, ground.y, frame.waypoints[0..frame.waypoint_count], self.width, self.height)) |wp_id| {
                                    self.target_wp = wp_id;
                                    self.play_sfx(.footstep);
                                    self.notice("Walking...", 45);
                                    return UserAction{ .walk_player = wp_id };
                                }
                            }
                        } else {
                            // Active verb is NOT WALK: Check Actors, Hotspots, or direct Waypoint navigation
                            // 4. Check Actors
                            const clicked_actor = hit_test_actor_in(
                                event.button.x,
                                event.button.y,
                                self.moved(frame),
                                self.width,
                                self.height,
                                self.art,
                            );
                            if (clicked_actor) |actor_idx| {
                                // Walk to a person before acting on them (D-092); LOOK and the
                                // player itself act at once.
                                const target = frame.entities[actor_idx];
                                const is_player = if (frame.player) |pid| pid.to_int() == target.entity.to_int() else false;
                                const reach: ?WaypointId = if (is_player) null else target.current_wp;
                                if (self.selected_inventory_item) |item_idx| {
                                    self.selected_inventory_item = null;
                                    self.play_sfx(.combine);
                                    const use: UserAction = .{
                                        .use_inventory_on_actor = .{
                                            .item_index = item_idx,
                                            .actor_index = actor_idx,
                                        },
                                    };
                                    if (is_player) return self.approach_then(frame, use, reach, words(target.get_name()));
                                    return self.approach_person(frame, use, actor_idx, words(target.get_name()));
                                } else if (self.selected_tool_actor) |tool| {
                                    self.selected_tool_actor = null;
                                    if (target.entity == tool) {
                                        self.notice("Action cancelled.", 60);
                                        self.play_sfx(.click);
                                        return .none;
                                    }
                                    self.play_sfx(.combine);
                                    const use: UserAction = .{ .use_actor_on_actor = .{ .tool_actor = tool, .target_actor_index = actor_idx } };
                                    if (frame.hud_hidden or is_player) return use;
                                    return self.approach_person(frame, use, actor_idx, words(target.get_name()));
                                } else if (active_vs) |vs| {
                                    self.play_sfx(.click);
                                    const act: UserAction = .{ .interact_actor_custom = .{ .verb_index = self.active_custom_verb, .actor_index = actor_idx } };
                                    const at_range = vs.verbs[self.active_custom_verb].at_range;
                                    action = if (at_range or is_player) act else self.approach_person(frame, act, actor_idx, words(target.get_name()));
                                } else if ((self.active_verb == .use_with or frame.hud_hidden) and target.usable and !is_player) {
                                    self.selected_tool_actor = target.entity;
                                    var buf: [64]u8 = undefined;
                                    const banner = std.fmt.bufPrint(&buf, "Use {s} with...", .{words(target.get_name())}) catch "Use with...";
                                    self.notice(banner, 180);
                                    self.play_sfx(.click);
                                    return .none;
                                } else if (frame.hud_hidden) {
                                    self.play_sfx(.click);
                                    action = .{ .interact_actor = .{ .verb = .use_with, .actor_index = actor_idx } };
                                } else {
                                    switch (self.active_verb) {
                                        .talk_to => self.play_sfx(.dialogue_blip),
                                        .pick_up => self.play_sfx(.pickup),
                                        else => self.play_sfx(.click),
                                    }
                                    const act: UserAction = .{ .interact_actor = .{ .verb = self.active_verb, .actor_index = actor_idx } };
                                    action = if (self.active_verb == .look_at or is_player) act else self.approach_person(frame, act, actor_idx, words(target.get_name()));
                                }
                            } else {
                                // 5. Check Hotspots / Props
                                const clicked_hs = hit_test_hotspot_in(
                                    event.button.x,
                                    event.button.y,
                                    frame,
                                    self.width,
                                    self.height,
                                    self.art,
                                );
                                if (clicked_hs) |hs_idx| {
                                    // Walk to the mark nearest a prop before using it (D-092), or to
                                    // its walk-to point on a floor (D-295).
                                    const hs = frame.hotspots[hs_idx];
                                    const hs_pt = prop_anchor(self.art, hs, self.width, self.height);
                                    const reach = find_nearest_waypoint(hs_pt.x, hs_pt.y, frame.waypoints[0..frame.waypoint_count], self.width, self.height);
                                    const on_floor = prop_walk_target(frame, self.art, hs) != null;
                                    if (self.selected_inventory_item) |item_idx| {
                                        self.selected_inventory_item = null;
                                        self.play_sfx(.combine);
                                        const act: UserAction = .{ .use_inventory_on_hotspot = .{ .item_index = item_idx, .hotspot_index = hs_idx } };
                                        if (on_floor) return self.approach_prop(frame, act, hs_idx, words(hs.get_name()));
                                        return self.approach_then(frame, act, reach, words(hs.get_name()));
                                    } else if (self.selected_tool_actor) |tool| {
                                        self.selected_tool_actor = null;
                                        self.play_sfx(.combine);
                                        const act: UserAction = .{ .use_actor_on_hotspot = .{ .tool_actor = tool, .hotspot_index = hs_idx } };
                                        if (frame.hud_hidden) return act;
                                        if (on_floor) return self.approach_prop(frame, act, hs_idx, words(hs.get_name()));
                                        return self.approach_then(frame, act, reach, words(hs.get_name()));
                                    } else if (active_vs) |vs| {
                                        self.play_sfx(.click);
                                        const act: UserAction = .{ .interact_hotspot_custom = .{ .verb_index = self.active_custom_verb, .hotspot_index = hs_idx } };
                                        const at_range = vs.verbs[self.active_custom_verb].at_range;
                                        action = if (at_range) act else if (on_floor) self.approach_prop(frame, act, hs_idx, words(hs.get_name())) else self.approach_then(frame, act, reach, words(hs.get_name()));
                                    } else if (frame.hud_hidden) {
                                        self.play_sfx(.click);
                                        action = .{ .interact_hotspot = .{ .verb = .use_with, .hotspot_index = hs_idx } };
                                    } else if (self.active_verb == .look_at) {
                                        self.play_sfx(.click);
                                        action = .{ .examine_hotspot = hs_idx };
                                    } else {
                                        switch (self.active_verb) {
                                            .talk_to => self.play_sfx(.dialogue_blip),
                                            .pick_up => self.play_sfx(.pickup),
                                            else => self.play_sfx(.click),
                                        }
                                        const act: UserAction = .{ .interact_hotspot = .{ .verb = self.active_verb, .hotspot_index = hs_idx } };
                                        action = if (on_floor) self.approach_prop(frame, act, hs_idx, words(hs.get_name())) else self.approach_then(frame, act, reach, words(hs.get_name()));
                                    }
                                } else if (active_vs == null and !frame.hud_hidden) {
                                    // 6. Direct click on Waypoint with non-walk verb:
                                    // Clicking a waypoint anchor indicates navigation intent -> switch to WALK and move!
                                    const clicked_wp = hit_test_waypoint(
                                        event.button.x,
                                        event.button.y,
                                        frame.waypoints[0..frame.waypoint_count],
                                        self.width,
                                        self.height,
                                    );
                                    if (clicked_wp) |wp_id| {
                                        if (self.selected_inventory_item != null) {
                                            self.selected_inventory_item = null;
                                            self.notice("Action cancelled.", 60);
                                        }
                                        self.active_verb = .walk;
                                        self.target_wp = wp_id;
                                        self.play_sfx(.footstep);
                                        action = .{ .walk_player = wp_id };
                                    }
                                }
                            }
                        }
                    }
                },
                c.SDL_TEXTINPUT => {
                    if (self.command_bar_focused and !self.show_console) {
                        self.command_bar_text_event(std.mem.sliceTo(&event.text.text, 0));
                    } else if (self.show_console) {
                        var i: usize = 0;
                        while (event.text.text[i] != 0 and self.console_len < 127) : (i += 1) {
                            self.console_input[self.console_len] = event.text.text[i];
                            self.console_len += 1;
                        }
                    }
                },
                c.SDL_MOUSEWHEEL => {
                    if (self.active_balloon) |*b| {
                        if (b.choice_count > 6) {
                            if (event.wheel.y > 0) {
                                if (b.scroll_offset > 0) b.scroll_offset -= 1;
                            } else if (event.wheel.y < 0) {
                                if (b.scroll_offset < b.max_scroll_offset()) b.scroll_offset += 1;
                            }
                        }
                    }
                },
                c.SDL_KEYDOWN => {
                    const sym = event.key.keysym.sym;
                    if (self.show_console) {
                        if (sym == c.SDLK_RETURN or sym == c.SDLK_KP_ENTER) {
                            if (self.console_len > 0) {
                                const cmd_text = self.console_input[0..self.console_len];
                                self.add_console_history(cmd_text);
                                const act = UserAction{ .repl_command = .{ .buf = self.console_input, .len = self.console_len } };
                                self.console_len = 0;
                                return act;
                            }
                        } else if (sym == c.SDLK_BACKSPACE) {
                            if (self.console_len > 0) {
                                self.console_len -= 1;
                            }
                        } else if (sym == c.SDLK_ESCAPE or sym == c.SDLK_TAB or sym == c.SDLK_BACKQUOTE) {
                            self.show_console = false;
                            return .toggle_console;
                        }
                        return .none;
                    }

                    if (self.menu.open) return self.desktop_menu(self.menu_key(frame, sym));

                    // A waiting message takes Enter or Space as "continue" (D-080), ahead of the
                    // command bar and the pause key; number keys cannot answer hidden choices.
                    if (self.messages.pending()) {
                        if (sym == c.SDLK_RETURN or sym == c.SDLK_KP_ENTER or sym == c.SDLK_SPACE) {
                            _ = self.messages.advance();
                            self.play_sfx(.click);
                            return .none;
                        }
                        if ((sym >= c.SDLK_1 and sym <= c.SDLK_9) or (sym >= c.SDLK_KP_1 and sym <= c.SDLK_KP_9)) return .none;
                    }

                    // Typed-command bar (P26-03): focused, it takes every key; unfocused, Enter
                    // focuses it unless a choice balloon is waiting for an answer.
                    if (self.bar_on()) {
                        const choice_count: usize = if (self.active_balloon) |b| b.choice_count else 0;
                        const choices_open = choice_count > 0;
                        if (self.command_bar_focused) {
                            // An empty bar lets a number key through to the open choices
                            // below, so a player who typed `talk to ...` can answer at once.
                            if (self.command_bar_yields_digit(choice_count, choice_digit(sym) orelse 0)) {
                                self.command_bar_swallow_digit = true;
                            } else return self.command_bar_key(sym);
                        }
                        if ((sym == c.SDLK_RETURN or sym == c.SDLK_KP_ENTER) and !choices_open) {
                            self.command_bar_focused = true;
                            self.play_sfx(.click);
                            return .none;
                        }
                    }

                    // Handle active dialogue balloon hotkeys and controls (P13-03, D-015)
                    if (self.active_balloon) |*b| {
                        if (b.choice_count > 0) {
                            var hotkey_idx: ?u8 = null;
                            if (sym >= c.SDLK_1 and sym <= c.SDLK_9) {
                                hotkey_idx = @intCast(sym - c.SDLK_1);
                            } else if (sym >= c.SDLK_KP_1 and sym <= c.SDLK_KP_9) {
                                hotkey_idx = @intCast(sym - c.SDLK_KP_1);
                            }

                            if (hotkey_idx) |k_idx| {
                                if (k_idx < b.choice_count) {
                                    self.dismiss_dialogue();
                                    self.play_sfx(.dialogue_blip);
                                    return UserAction{ .dialogue_choice = k_idx };
                                }
                            }

                            if (sym == c.SDLK_UP) {
                                if (b.scroll_offset > 0) {
                                    b.scroll_offset -= 1;
                                    self.play_sfx(.click);
                                    return .none;
                                }
                            } else if (sym == c.SDLK_DOWN) {
                                if (b.scroll_offset < b.max_scroll_offset()) {
                                    b.scroll_offset += 1;
                                    self.play_sfx(.click);
                                    return .none;
                                }
                            }
                        }

                        if (sym == c.SDLK_ESCAPE or sym == c.SDLK_SPACE) {
                            self.dismiss_dialogue();
                            self.play_sfx(.click);
                            return .dismiss_dialogue;
                        }
                    }

                    // Distaff note input (P22-02, P69-01, D-029): letters + 8/Shift+C play notes while enabled.
                    if (self.active_balloon == null and frame.distaff.enabled) {
                        if (distaff_event_to_degree(sym, event.key.keysym.mod)) |deg| {
                            if (deg < frame.distaff.reach) {
                                self.audio_bridge.enqueue_note(deg);
                                return .{ .play_note = deg };
                            }
                            self.play_sfx(.click);
                            return .none;
                        }
                        if (sym == c.SDLK_BACKSPACE) {
                            self.play_sfx(.click);
                            return .clear_distaff;
                        }
                    }

                    if (self.active_balloon == null and frame.party_count > 1) {
                        var switch_idx: ?usize = null;
                        if (sym == c.SDLK_1 or sym == c.SDLK_KP_1) {
                            if (frame.party_count >= 1) switch_idx = 0;
                        } else if (sym == c.SDLK_2 or sym == c.SDLK_KP_2) {
                            if (frame.party_count >= 2) switch_idx = 1;
                        } else if (sym == c.SDLK_3 or sym == c.SDLK_KP_3) {
                            if (frame.party_count >= 3) switch_idx = 2;
                        } else if (sym == c.SDLK_4 or sym == c.SDLK_KP_4) {
                            if (frame.party_count >= 4) switch_idx = 3;
                        }
                        if (switch_idx) |s_idx| {
                            self.play_sfx(.click);
                            return UserAction{ .switch_party_member = s_idx };
                        }
                    }

                    // Host key bindings come before the engine's own keys, so a game may take a
                    // letter the engine also uses (the REPL stays on [`] and [Tab]).
                    if (self.theme) |t| {
                        for (t.keys) |binding| {
                            if (binding.key != sym) continue;
                            if (binding.sfx) |sound| self.play_sound(sound);
                            return .{ .custom = binding.action };
                        }
                    }
                    // The script's button keys (P50-24, D-221), after the host's own bindings.
                    if (sym >= c.SDLK_a and sym <= c.SDLK_z) {
                        const letter: u8 = @intCast(sym - c.SDLK_a + 'A');
                        for (self.button_keys[0..self.button_count], 0..) |k, i| {
                            if (k == letter) return .{ .press_button = @intCast(i) };
                        }
                    }

                    // The clock is a developer's tool: a player who types without focusing the bar
                    // must not rewind the run (D-380).
                    if (!self.clock_keys()) switch (sym) {
                        c.SDLK_SPACE, c.SDLK_n, c.SDLK_r, c.SDLK_LEFT, c.SDLK_RIGHT => return .none,
                        else => {},
                    };
                    switch (sym) {
                        c.SDLK_SPACE => action = .toggle_pause,
                        c.SDLK_n => action = .step_tick,
                        c.SDLK_MINUS, c.SDLK_KP_MINUS => {
                            self.speed_slower();
                            action = .speed_slower;
                        },
                        c.SDLK_EQUALS, c.SDLK_PLUS, c.SDLK_KP_PLUS => {
                            self.speed_faster();
                            action = .speed_faster;
                        },
                        c.SDLK_r => {
                            self.play_sfx(.alert);
                            action = .rewind;
                        },
                        c.SDLK_LEFT => {
                            self.play_sfx(.click);
                            action = .{ .scrub_to_tick = if (frame.tick > 0) frame.tick - 1 else 0 };
                        },
                        c.SDLK_RIGHT => {
                            self.play_sfx(.click);
                            action = .{ .scrub_to_tick = @min(frame.tick + 1, frame.max_history_tick) };
                        },
                        c.SDLK_F1, c.SDLK_d => {
                            self.show_debug_overlay = !self.show_debug_overlay;
                            return .toggle_debug;
                        },
                        c.SDLK_l => if (self.log_toggles()) {
                            self.log_key();
                            return .toggle_debug;
                        },
                        c.SDLK_F8 => {
                            self.toggle_dev_hud();
                            return .toggle_debug;
                        },
                        c.SDLK_F2 => return self.open_menu(.save),
                        c.SDLK_F3 => return self.open_menu(.load),
                        c.SDLK_p => return self.open_menu(.main),
                        // A game that leaves Save or Load out of its menu has no key for it either.
                        c.SDLK_F5 => return if (self.menu.keeps(.save) and !self.menu.over) .quick_save else .none,
                        c.SDLK_F9 => return if (self.menu.keeps(.load)) .quick_load else .none,
                        c.SDLK_BACKQUOTE, c.SDLK_TAB, c.SDLK_c => {
                            self.show_console = !self.show_console;
                            return .toggle_console;
                        },
                        c.SDLK_ESCAPE => return .quit,
                        else => {},
                    }
                },
                else => {},
            }
        }

        return action;
    }

    /// Draws the distaff: a treble staff with the phrase in progress as noteheads, the outcome
    /// of the last phrase, and one button per note (dimmed beyond reach) (P22-02, D-029).
    fn render_distaff(self: *DisplayWindow, d: *const display_mod.RenderDistaff) void {
        const panel = get_distaff_panel_rect(self.width, self.height);
        const gold = Color{ .r = 250, .g = 204, .b = 21 };
        const ink = Color{ .r = 203, .g = 213, .b = 225 };
        const dim = Color{ .r = 71, .g = 85, .b = 105 };

        self.fill_rect(panel.x, panel.y, panel.w, panel.h, Color.hud_bg);
        self.draw_rect_outline(panel.x, panel.y, panel.w, panel.h, gold);
        self.draw_text("DISTAFF", panel.x + 10, panel.y + 6, 1, gold);
        var target_buf: [40]u8 = undefined;
        const target_text = if (d.target_len > 0)
            std.fmt.bufPrint(&target_buf, "target: {s}", .{d.get_target()}) catch ""
        else
            "target: click a prop";
        self.draw_text(target_text, panel.x + 64, panel.y + 6, 1, if (d.target_len > 0) ink else Color.hud_subtext);

        const outcome_text: []const u8 = switch (d.outcome) {
            .none => "[BKSP]: clear",
            .woven => "The draft takes hold.",
            .fizzled => "The draft unravels.",
        };
        const outcome_col = switch (d.outcome) {
            .none => Color.hud_subtext,
            .woven => gold,
            .fizzled => Color.cue_alert,
        };
        self.draw_text(outcome_text, panel.x + panel.w - 10 - font.text_width(outcome_text, 1), panel.y + 6, 1, outcome_col);

        // Five staff lines: E4 G4 B4 D5 F5, two diatonic steps apart (omitted in Expert mode).
        const staff_left = panel.x + 10;
        const staff_right = panel.x + panel.w - 10;
        const bottom = distaff_staff_bottom(panel);
        if (d.mode != .expert) {
            var line: i32 = 0;
            while (line < 5) : (line += 1) {
                const ly = bottom - line * 2 * DISTAFF_STEP_PX;
                self.draw_line(staff_left, ly, staff_right, ly, dim);
            }
        }

        // Phrase slots: noteheads at their pitch (with letters in Practice only), or neutral
        // 4-step progress dots in Expert mode so no pitch contour is revealed.
        const slot_x0 = panel.x + 70;
        const slot_step: i32 = 62;
        const expert_y = bottom - 3 * DISTAFF_STEP_PX;
        for (0..4) |slot| {
            const sx = slot_x0 + @as(i32, @intCast(slot)) * slot_step;
            if (d.mode == .expert) {
                if (slot < d.played_len) {
                    self.fill_circle(sx, expert_y, 5, gold);
                } else {
                    self.draw_circle_outline(sx, expert_y, 4, dim);
                }
            } else if (slot < d.played_len) {
                const deg = d.played[slot];
                const ny = get_distaff_note_y(deg, panel);
                // C4 needs its own ledger line below the staff
                if (deg == 0) self.draw_line(sx - 9, ny, sx + 9, ny, ink);
                self.fill_circle(sx, ny, 5, gold);
                if (d.mode == .practice) {
                    self.draw_text(DISTAFF_NOTE_NAMES[deg], sx + 9, ny - 4, 1, gold);
                }
            } else {
                self.draw_circle_outline(sx, bottom + 2 * DISTAFF_STEP_PX + 4, 3, dim);
            }
        }

        // Note buttons: labelled with note letters in Practice, neutral dots in Standard/Expert.
        const slots = d.effective_slots();
        for (0..slots) |i| {
            const deg: u8 = @intCast(i);
            const r = get_distaff_note_button_rect_for(deg, slots, panel);
            const reachable = deg < d.reach;
            self.fill_rect(r.x, r.y, r.w, r.h, if (reachable) Color{ .r = 30, .g = 41, .b = 59 } else Color.hud_bg);
            self.draw_rect_outline(r.x, r.y, r.w, r.h, if (reachable) ink else dim);
            if (d.mode == .practice) {
                const label = DISTAFF_NOTE_NAMES[i];
                const scale: i32 = if (label.len > 1) 1 else 2;
                const lx = r.x + @divTrunc(r.w - font.text_width(label, scale), 2);
                const ly = r.y + if (scale == 1) @as(i32, 7) else @as(i32, 4);
                self.draw_text(label, lx, ly, scale, if (reachable) Color.hud_text else dim);
            } else {
                const cx = r.x + @divTrunc(r.w, 2);
                const cy = r.y + @divTrunc(r.h, 2);
                self.fill_circle(cx, cy, 4, if (reachable) Color.hud_text else dim);
            }
        }
    }

    // --- Drawing Primitives ---
    // Every call draws into the canvas (P36-03); a headless window has none and draws nothing.

    fn fill_rect(self: *DisplayWindow, x: i32, y: i32, w: i32, h: i32, col: Color) void {
        if (self.canvas) |*cv| cv.fill_rect(x, y, w, h, col);
    }

    fn draw_rect_outline(self: *DisplayWindow, x: i32, y: i32, w: i32, h: i32, col: Color) void {
        if (self.canvas) |*cv| cv.draw_rect_outline(x, y, w, h, col);
    }

    fn draw_line(self: *DisplayWindow, x1: i32, y1: i32, x2: i32, y2: i32, col: Color) void {
        if (self.canvas) |*cv| cv.draw_line(x1, y1, x2, y2, col);
    }

    fn fill_circle(self: *DisplayWindow, cx: i32, cy: i32, radius: i32, col: Color) void {
        if (self.canvas) |*cv| cv.fill_circle(cx, cy, radius, col);
    }

    fn draw_circle_outline(self: *DisplayWindow, cx: i32, cy: i32, radius: i32, col: Color) void {
        if (self.canvas) |*cv| cv.draw_circle_outline(cx, cy, radius, col);
    }

    /// A panel row at scale 2, with "..." after it when the panel left text out (P74-24).
    fn draw_row(self: *DisplayWindow, row: dialogue_panel.Row, x: i32, y: i32, col: Color) void {
        if (row.text.len > 0) self.draw_text(row.text, x, y, 2, col);
        if (row.cut) self.draw_text(text_limits.MARKER, x + font.text_width(row.text, 2), y, 2, col);
    }

    /// Draws `text` within `max_w` pixels (D-091): at `scale` if it fits, else one size smaller,
    /// else cut with "..." so it never runs past its bar.
    fn draw_text_fit(self: *DisplayWindow, text: []const u8, x: i32, y: i32, max_w: i32, scale: i32, col: Color) void {
        var sc = scale;
        while (sc > 1 and font.text_width(text, sc) > max_w) sc -= 1;
        if (font.text_width(text, sc) <= max_w) return self.draw_text(text, x, y, sc, col);
        var buf: [256]u8 = undefined;
        self.draw_text(fit_with_ellipsis(text, max_w, sc, &buf), x, y, sc, col);
    }

    /// Draws a footer hint in the bottom bar (D-091): one line at scale 2 if it fits, else two
    /// lines split at the " | " nearest the middle, each fitted to the bar.
    fn draw_footer_text(self: *DisplayWindow, text: []const u8, col: Color) void {
        const max_w = self.width - 40;
        if (font.text_width(text, 2) <= max_w) return self.draw_text(text, 20, self.height - 28, 2, col);
        const split = footer_split(text) orelse return self.draw_text_fit(text, 20, self.height - 26, max_w, 2, col);
        self.draw_text_fit(text[0..split], 20, self.height - 40, max_w, 2, col);
        self.draw_text_fit(text[split + 3 ..], 20, self.height - 21, max_w, 2, col);
    }

    /// Draws each live balloon over its speaker (P72-04, D-352), the newest highest where two
    /// overlap, and hands a line whose speaker is not on the stage to a message box.
    fn draw_balloons(self: *DisplayWindow, frame: *const RenderFrame, order: []const usize) void {
        self.balloons.expire(self.animation_clock);
        var placed: [balloons_mod.CAPACITY]balloons_mod.Rect = undefined;
        var n: usize = 0;
        for (self.balloons.items[0..self.balloons.count]) |*b| {
            if (b.boxed) continue;
            const idx = for (order) |i| {
                const e = frame.entities[i];
                if (!is_part(self.art, e.entity) and std.mem.eql(u8, e.get_name(), b.who())) break i;
            } else {
                b.boxed = true;
                // The name and text already passed `push` once, so the spill list takes them too.
                _ = self.spilled.push(b.who(), b.text());
                continue;
            };
            const e = frame.entities[idx];
            const pt = get_entity_screen_layout(idx, frame.entities[0..frame.entity_count], self.width, self.height).pos;
            const head_y = if (actor_box(self.art, frame, e.entity, pt)) |box| box.y else pt.y - ACTOR_SCREEN_RADIUS;
            var ell: [balloons_mod.TEXT_LEN + 3]u8 = undefined;
            const wrapped = balloons_mod.wrap(b.text(), &ell);
            const line_h = font.FONT_HEIGHT * balloons_mod.SCALE + 2;
            const w = wrapped.width + balloons_mod.PAD * 2;
            const h = @as(i32, @intCast(wrapped.count)) * line_h - 2 + balloons_mod.PAD * 2;
            // Over the name label, which sits just above the head. Placement works in screen
            // pixels, so a wide room's camera edge comes off and goes back on (D-308).
            const gap = font.FONT_HEIGHT * 2 + 8;
            var r = balloons_mod.place(pt.x - self.camera_px, head_y, w, h, gap, self.width, placed[0..n]);
            placed[n] = r;
            n += 1;
            r.x += self.camera_px;
            self.fill_rect(r.x, r.y, r.w, r.h, Color{ .r = 18, .g = 22, .b = 38 });
            self.draw_rect_outline(r.x, r.y, r.w, r.h, Color.white);
            self.fill_rect(std.math.clamp(pt.x, r.x + 4, r.x + r.w - 7), r.y + r.h, 3, 3, Color.white);
            for (wrapped.lines[0..wrapped.count], 0..) |line, k| {
                self.draw_text(line, r.x + balloons_mod.PAD, r.y + balloons_mod.PAD + @as(i32, @intCast(k)) * line_h, balloons_mod.SCALE, Color.hud_text);
            }
        }
    }

    fn draw_text(self: *DisplayWindow, text: []const u8, start_x: i32, start_y: i32, scale: i32, col: Color) void {
        if (self.canvas) |*cv| cv.draw_text(text, start_x, start_y, scale, col);
    }

    // --- High-Level 2D Scene Rendering (P6-02, P6-04) ---

    pub fn render_frame(self: *DisplayWindow, raw: *const RenderFrame, is_paused: bool) void {
        // Before the headless return, so the bar's input rules follow the ask with no canvas.
        self.follow_ask(raw);
        self.follow_ending();
        if (self.is_headless or self.canvas == null) return;
        const frame = self.moved(raw);
        const active_vs = self.sync_verbset(frame);
        self.sync_dialogue_balloon(frame);
        self.talk.hear(frame.tick, frame.talkers[0..frame.talker_count], self.animation_clock);
        // Fading out, the canvas still holds the room left; it darkens in place and nothing
        // new is drawn until the new room fades in (D-299).
        const fade_phase = self.follow_effects(frame);
        if (fade_phase == .out) {
            self.darken_stage(fade_phase.out.num, fade_phase.out.den);
            self.show_frame();
            return;
        }

        // Trigger procedural music and cue audio reactions (P16-01, P16-03, D-019)
        // The score plays on under the ending card, which is part of the game, not a pause in it.
        self.audio_bridge.hold_music(self.holds_clock() and self.menu.card != .ending);
        self.audio_bridge.preview_music(self.menu.open and self.menu.page == .sound);
        self.audio_bridge.process_scene_and_cues(frame.get_current_scene(), frame.get_current_score());
        display_mod.follow_music_clock(self.audio_bridge, frame.get_music_score(), frame.music_clock, frame.music_armed, frame.music_layers, frame.music_fades);

        // 1. Backdrop: the host's theme draws its scene; without one, a neutral stage (D-039)
        // The backdrop is the one layer D-124 lets extend behind the log; the probe keeps it
        // apart from proof scenery so the band check can skip it by kind (P43-02).
        var cycle_storage: image_mod.ColourMap = undefined;
        const colour_map = self.active_colour_map(&cycle_storage);
        if (self.canvas) |*cv| cv.rect_kind = .backdrop;
        // The stage draws in room pixels from here to its labels; the canvas subtracts the
        // camera (D-308).
        self.follow_camera(frame);
        if (self.canvas) |*cv| cv.origin_x = self.camera_px;
        // A declared backdrop is the room (P46-03, D-155): it replaces the theme's scenery, and
        // the stage's walkways and resting mark discs are hidden over it. Hover and target
        // prompts still show, and every click target is unchanged.
        const art_backdrop: ?*const image_mod.Image = if (self.art) |a| a.backdrop_for(frame.scene_entity) else null;
        if (art_backdrop) |img| {
            if (self.canvas) |*cv| cv.draw_image_cycled(img, 0, 0, 0, colour_map);
        }
        const backdrop_drawn = art_backdrop != null or if (self.theme) |t| (if (t.backdrop) |draw| draw(&self.canvas.?, frame) else false) else false;
        if (!backdrop_drawn) self.render_default_backdrop(frame);
        if (self.canvas) |*cv| cv.rect_kind = .prop;
        const walkways_shown = art_backdrop == null and if (self.theme) |t| (if (t.shows_walkways) |ask| ask(frame) else true) else true;

        // 2b. Centralized Text Layout Resolver (D-024)
        var layout_resolver = TextLayoutResolver.init(self.width, self.height);
        layout_resolver.origin_x = self.camera_px;

        // 3. Render Scene Hotspots / Props (P7-01, D-009)
        for (frame.hotspots[0..frame.hotspot_count], 0..) |hs, idx| {
            if (is_part(self.art, hs.entity)) continue;
            const pt = world_to_screen(hs.x, hs.y, self.width, self.height);
            const is_hovered = self.hover_target() == .prop and self.hovered_hotspot.? == idx;
            const name = words(hs.get_name());
            if (self.canvas) |*cv| {
                cv.rect_kind = .prop;
                cv.rect_name = hs.get_name();
            }

            const prop_sprite: ?Shown = shown_for(self.art, frame, hs.entity);
            if (prop_sprite) |shown| _ = self.draw_shown(frame, hs.entity, shown, .{}, pt, &layout_resolver, colour_map, 100);
            const prop_drawn = prop_sprite != null or if (self.theme) |t| (if (t.prop) |draw| draw(&self.canvas.?, frame, .{
                .hotspot = &hs,
                .index = idx,
                .pos = pt,
                .hovered = is_hovered,
                .labels = &layout_resolver,
            }) else false) else false;
            const prop_area: ?image_mod.Area = if (self.art) |a| a.area_for(hs.entity) else null;
            if (prop_sprite == null and prop_area != null) {
                if (self.art) |a| self.draw_parts(frame, hs.entity, shown_anchor_bottom(a, frame, hs.entity, pt), .{}, &layout_resolver, colour_map, 100);
            }
            // A prop with an area is part of the art: nothing more is drawn for it (D-158).
            if (!prop_drawn and prop_area == null) {
                // Default prop
                self.fill_rect(pt.x - PROP_MARKER_HALF, pt.y - PROP_MARKER_HALF, PROP_MARKER_HALF * 2, PROP_MARKER_HALF * 2, Color{ .r = 75, .g = 65, .b = 60 });
                self.draw_rect_outline(pt.x - PROP_MARKER_HALF, pt.y - PROP_MARKER_HALF, PROP_MARKER_HALF * 2, PROP_MARKER_HALF * 2, Color.panel_border);
            }
            if (self.canvas) |*cv| {
                cv.rect_name = "";
                cv.rect_kind = .walkway;
            }

            // Hover highlight ring and action prompt
            if (is_hovered) {
                // A sprite or area is outlined where it is; a drawn prop keeps its ring, and the
                // prompt sits above whichever it is (P46-05, D-158).
                // The box is a layout aid, drawn only with the debug overlay; play shows the
                // prompt alone, as an adventure game does.
                const box = shown_box(self.art, frame, hs.entity, pt);
                if (box) |b| {
                    if (self.show_debug_overlay) self.draw_rect_outline(b.x - 2, b.y - 2, b.w + 4, b.h + 4, Color.wp_hover);
                } else self.draw_circle_outline(pt.x, pt.y, HOTSPOT_SCREEN_RADIUS + 4, Color.wp_hover);
                const prompt_at: Point = if (box) |b| .{ .x = b.x + @divTrunc(b.w, 2), .y = b.y } else pt;
                const prompt_gap: i32 = if (box != null) 4 else HOTSPOT_SCREEN_RADIUS + 4;
                var prompt_buf: [64]u8 = undefined;
                const prompt = if (self.selected_inventory_item) |sel| (if (sel < frame.inventory_count)
                    std.fmt.bufPrint(&prompt_buf, "[Use {s} on {s}]", .{ words(frame.inventory[sel].get_name()), name }) catch name
                else
                    name) else if (self.selected_tool_name(frame)) |tname|
                    std.fmt.bufPrint(&prompt_buf, "[Use {s} on {s}]", .{ tname, name }) catch name
                else if (active_vs) |vs|
                    std.fmt.bufPrint(&prompt_buf, "[{s} {s}]", .{ vs.verbs[self.active_custom_verb].word, name }) catch name
                else if (frame.hud_hidden)
                    std.fmt.bufPrint(&prompt_buf, "[Use {s}]", .{name}) catch "[Use]"
                else switch (self.active_verb) {
                    .look_at => std.fmt.bufPrint(&prompt_buf, "[Look at {s}]", .{name}) catch "[Look]",
                    .pick_up => std.fmt.bufPrint(&prompt_buf, "[Take {s}]", .{name}) catch "[Take]",
                    .use_with => std.fmt.bufPrint(&prompt_buf, "[Use {s}]", .{name}) catch "[Use]",
                    .talk_to => std.fmt.bufPrint(&prompt_buf, "[Talk to {s}]", .{name}) catch "[Talk]",
                    .walk => std.fmt.bufPrint(&prompt_buf, "[Walk to {s}]", .{name}) catch "[Walk]",
                };
                layout_resolver.submit(TextLabel.init(
                    prompt,
                    prompt_at.x,
                    prompt_at.y,
                    .above,
                    prompt_gap,
                    2,
                    to_layout(Color.wp_hover),
                    .hotspot_hover,
                    .hover_tooltip,
                ));
            }
        }

        // 4. Render Corridors / Edges between Waypoints
        if (self.canvas) |*cv| cv.rect_kind = .walkway;
        if (walkways_shown) {
            for (frame.edges[0..frame.edge_count]) |e| {
                var wp_a: ?RenderWaypoint = null;
                var wp_b: ?RenderWaypoint = null;
                for (frame.waypoints[0..frame.waypoint_count]) |wp| {
                    if (wp.id == e.from) wp_a = wp;
                    if (wp.id == e.to) wp_b = wp;
                }
                if (wp_a != null and wp_b != null) {
                    const p1 = world_to_screen(wp_a.?.x, wp_a.?.y, self.width, self.height);
                    const p2 = world_to_screen(wp_b.?.x, wp_b.?.y, self.width, self.height);

                    const walkway_drawn = if (self.theme) |t| (if (t.walkway) |draw| draw(&self.canvas.?, frame, p1, p2) else false) else false;
                    if (walkway_drawn) {
                        // The theme drew this stretch in its own style.
                    } else {
                        // Indoor carpet corridor
                        self.draw_line(p1.x, p1.y - 2, p2.x, p2.y - 2, Color.path_edge);
                        self.draw_line(p1.x, p1.y - 1, p2.x, p2.y - 1, Color.path_corridor);
                        self.draw_line(p1.x, p1.y, p2.x, p2.y, Color.path_corridor);
                        self.draw_line(p1.x, p1.y + 1, p2.x, p2.y + 1, Color.path_corridor);
                        self.draw_line(p1.x, p1.y + 2, p2.x, p2.y + 2, Color.path_edge);
                    }
                }
            }
        }

        // 4. Render Waypoint Nodes
        if (self.canvas) |*cv| cv.rect_kind = .mark;
        // A reached walk target is no longer a target (D-093): its "[Walk to]" prompt went away
        // only when another walk replaced it.
        if (self.target_wp) |twp| if (player_on_stage(frame)) |player| {
            if (player.current_wp == twp and !player.is_moving and self.approach == null) self.target_wp = null;
        };
        // A mark under the pointer reads as a walk only when a click there would walk: with
        // WALK, or with nothing else under the pointer (a click goes to people and props first).
        const mark_click_walks = self.mark_hover_walks();
        for (frame.waypoints[0..frame.waypoint_count]) |wp| {
            const pt = world_to_screen(wp.x, wp.y, self.width, self.height);
            if (self.canvas) |*cv| cv.rect_name = wp.get_name();
            const is_hovered = (self.hovered_wp == wp.id) and mark_click_walks;
            const is_targeted = (self.target_wp == wp.id);

            // Register waypoint physical footprint as obstacle
            layout_resolver.add_obstacle(
                pt.x - WAYPOINT_SCREEN_RADIUS,
                pt.y - WAYPOINT_SCREEN_RADIUS,
                WAYPOINT_SCREEN_RADIUS * 2,
                WAYPOINT_SCREEN_RADIUS * 2,
            );

            // Halo glow for hovered/target node
            if (is_hovered) {
                self.draw_circle_outline(pt.x, pt.y, WAYPOINT_SCREEN_RADIUS + 4, Color.wp_hover);
            }
            if (is_targeted) {
                self.draw_circle_outline(pt.x, pt.y, WAYPOINT_SCREEN_RADIUS + 6, Color.wp_target);
            }

            if (walkways_shown) {
                // Waypoint anchor body
                const body_color = if (is_hovered) Color.wp_hover else Color.wp_normal;
                self.fill_circle(pt.x, pt.y, WAYPOINT_SCREEN_RADIUS, body_color);
                self.draw_circle_outline(pt.x, pt.y, WAYPOINT_SCREEN_RADIUS, Color.white);
                self.fill_circle(pt.x, pt.y, 4, Color.white);

                // Waypoint text label
                const name = words(wp.get_name());
                if (is_hovered or is_targeted) {
                    var buf: [64]u8 = undefined;
                    const prompt = std.fmt.bufPrint(&buf, "[Walk to {s}]", .{name}) catch name;
                    layout_resolver.submit(TextLabel.init(
                        prompt,
                        pt.x,
                        pt.y,
                        if (self.mark_label_needs_air(pt.y, 20)) .above else .below,
                        WAYPOINT_SCREEN_RADIUS + 6,
                        2,
                        to_layout(Color.wp_hover),
                        .waypoint_hover,
                        .hover_tooltip,
                    ));
                } else {
                    layout_resolver.submit(TextLabel.init(
                        name,
                        pt.x,
                        pt.y,
                        if (self.mark_label_needs_air(pt.y, 10)) .above else .below,
                        WAYPOINT_SCREEN_RADIUS + 6,
                        1,
                        to_layout(Color.hud_text),
                        .waypoint_idle,
                        .waypoint_idle,
                    ));
                }
            } else {
                // Walkways hidden: marks are drawn as plain stage marks
                if (is_hovered or is_targeted) {
                    self.fill_circle(pt.x, pt.y, WAYPOINT_SCREEN_RADIUS, Color.wp_hover);
                    self.draw_circle_outline(pt.x, pt.y, WAYPOINT_SCREEN_RADIUS, Color.white);
                    const name = words(wp.get_name());
                    var buf: [64]u8 = undefined;
                    const prompt = std.fmt.bufPrint(&buf, "[Walk to {s}]", .{name}) catch name;
                    layout_resolver.submit(TextLabel.init(
                        prompt,
                        pt.x,
                        pt.y,
                        if (self.mark_label_needs_air(pt.y, 20)) .above else .below,
                        WAYPOINT_SCREEN_RADIUS + 6,
                        2,
                        to_layout(Color.wp_hover),
                        .waypoint_hover,
                        .hover_tooltip,
                    ));
                } else if (art_backdrop == null) {
                    // Subtle ground mark anchor; declared art hides it (D-155).
                    self.draw_circle_outline(pt.x, pt.y, 5, Color{ .r = 255, .g = 255, .b = 255, .a = 100 });
                    self.fill_circle(pt.x, pt.y, 2, Color.white);
                }
            }
            if (self.canvas) |*cv| cv.rect_name = "";
        }

        // 4b. Render Fourth-Dimensional Pre-Cognitive Vector Conduits (P31-02, D-027)
        for (frame.vector_conduits[0..frame.vector_conduit_count]) |rc| {
            if (rc.point_count < 2) continue;
            const c_r = rc.color_r;
            const c_g = rc.color_g;
            const c_b = rc.color_b;
            const outer_col = Color{ .r = c_r, .g = c_g, .b = c_b, .a = 75 };
            const mid_col = Color{ .r = c_r, .g = c_g, .b = c_b, .a = 160 };
            const core_col = Color{ .r = 240, .g = 250, .b = 255, .a = 230 };

            var i: usize = 0;
            while (i < rc.point_count - 1) : (i += 1) {
                const p1 = world_to_screen(rc.points_x[i], rc.points_y[i], self.width, self.height);
                const p2 = world_to_screen(rc.points_x[i + 1], rc.points_y[i + 1], self.width, self.height);

                // Outer translucent fluid sheath (chest spear water worm effect)
                self.draw_line(p1.x, p1.y - 3, p2.x, p2.y - 3, outer_col);
                self.draw_line(p1.x, p1.y + 3, p2.x, p2.y + 3, outer_col);
                self.draw_line(p1.x - 3, p1.y, p2.x - 3, p2.y, outer_col);
                self.draw_line(p1.x + 3, p1.y, p2.x + 3, p2.y, outer_col);

                // Mid tubular body
                self.draw_line(p1.x, p1.y - 1, p2.x, p2.y - 1, mid_col);
                self.draw_line(p1.x, p1.y + 1, p2.x, p2.y + 1, mid_col);
                self.draw_line(p1.x - 1, p1.y, p2.x - 1, p2.y, mid_col);
                self.draw_line(p1.x + 1, p1.y, p2.x + 1, p2.y, mid_col);

                // Central high-intensity energy spine
                self.draw_line(p1.x, p1.y, p2.x, p2.y, core_col);

                // Fluid meniscus nodes along conduit
                self.fill_circle(p1.x, p1.y, 4, mid_col);
                self.fill_circle(p1.x, p1.y, 2, core_col);
            }

            const p_end = world_to_screen(rc.points_x[rc.point_count - 1], rc.points_y[rc.point_count - 1], self.width, self.height);
            self.draw_circle_outline(p_end.x, p_end.y, 8, mid_col);
            self.draw_circle_outline(p_end.x, p_end.y, 12, outer_col);
        }

        // 5. Render Actors
        if (self.canvas) |*cv| cv.rect_kind = .actor;
        // Over a declared backdrop, actors are drawn from the farthest (feet highest on the
        // art) to the nearest, so one walking behind another passes behind it (D-279). A
        // theme's stage keeps the entity order its goldens were taken in.
        var actor_order: [64]usize = undefined;
        const actor_count = @min(frame.entity_count, actor_order.len);
        for (actor_order[0..actor_count], 0..) |*slot, k| slot.* = k;
        if (art_backdrop != null) {
            const Feet = struct {
                entities: []const RenderEntity,
                width: i32,
                height: i32,
                fn lt(ctx: @This(), a: usize, b: usize) bool {
                    const ya = get_entity_screen_layout(a, ctx.entities, ctx.width, ctx.height).pos.y;
                    const yb = get_entity_screen_layout(b, ctx.entities, ctx.width, ctx.height).pos.y;
                    return ya < yb or (ya == yb and a < b);
                }
            };
            std.mem.sort(usize, actor_order[0..actor_count], Feet{ .entities = frame.entities[0..frame.entity_count], .width = self.width, .height = self.height }, Feet.lt);
        }
        for (actor_order[0..actor_count]) |idx| {
            const e = frame.entities[idx];
            if (is_part(self.art, e.entity)) continue;
            if (is_unseen_player(frame, e.entity)) continue;
            const name = words(e.get_name());
            if (self.canvas) |*cv| cv.rect_name = e.get_name();
            const layout = get_entity_screen_layout(idx, frame.entities[0..frame.entity_count], self.width, self.height);
            const pt = layout.pos;
            layout_resolver.add_obstacle(pt.x - ACTOR_SCREEN_RADIUS, pt.y - ACTOR_SCREEN_RADIUS, ACTOR_SCREEN_RADIUS * 2, ACTOR_SCREEN_RADIUS * 2);

            const actor_sprite: ?Shown = shown_for(self.art, frame, e.entity);
            if (actor_sprite) |shown| {
                const h = self.draw_shown(frame, e.entity, shown, self.talking_pose(e), pt, &layout_resolver, colour_map, person_percent(self.art, frame, pt));
                if (art_backdrop != null) if (actor_box(self.art, frame, e.entity, pt)) |box| {
                    const on_floor = actor_floor_box(self.art, frame, e.entity, pt).?;
                    self.redraw_props_in_front(frame, box, on_floor.y + on_floor.h, &layout_resolver, colour_map);
                };
                layout_resolver.submit(TextLabel.init(
                    name,
                    pt.x,
                    pt.y,
                    .above,
                    h + 2,
                    2,
                    to_layout(Color.hud_text),
                    .actor_name,
                    .actor_name,
                ));
            }
            const token_drawn = actor_sprite != null or if (self.theme) |t| (if (t.actor) |draw| draw(&self.canvas.?, frame, .{
                .entity = &e,
                .index = idx,
                .layout = layout,
                .labels = &layout_resolver,
            }) else false) else false;
            if (!token_drawn) {
                // Generic actor token
                self.fill_circle(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color{ .r = 70, .g = 80, .b = 95 });
                self.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS, Color.white);

                layout_resolver.submit(TextLabel.init(
                    name,
                    pt.x,
                    pt.y,
                    .above,
                    ACTOR_SCREEN_RADIUS + 2,
                    2,
                    to_layout(Color.hud_text),
                    .actor_name,
                    .actor_name,
                ));
            }
            if (self.canvas) |*cv| cv.rect_name = "";

            // The person a click would act on gets a gold ring and the action it would take
            // (D-093), as the browser does (D-088); before, only marks and props lit up.
            if (self.hover_target() == .person and self.hovered_actor.? == idx) {
                if (actor_box(self.art, frame, e.entity, pt)) |box| {
                    if (self.show_debug_overlay) {
                        self.draw_rect_outline(box.x - 2, box.y - 2, box.w + 4, box.h + 4, Color.wp_target);
                        self.draw_rect_outline(box.x - 3, box.y - 3, box.w + 6, box.h + 6, Color.wp_target);
                    }
                } else {
                    self.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS + 4, Color.wp_target);
                    self.draw_circle_outline(pt.x, pt.y, ACTOR_SCREEN_RADIUS + 5, Color.wp_target);
                }
                var hover_buf: [96]u8 = undefined;
                const verb_word = if (active_vs) |vs| vs.verbs[self.active_custom_verb].word else if (frame.hud_hidden) "Use" else self.active_verb.word();
                const prompt = if (self.selected_inventory_item) |sel| (if (sel < frame.inventory_count)
                    std.fmt.bufPrint(&hover_buf, "[Use {s} on {s}]", .{ words(frame.inventory[sel].get_name()), name }) catch name
                else
                    name) else if (self.selected_tool_name(frame)) |tname|
                    std.fmt.bufPrint(&hover_buf, "[Use {s} on {s}]", .{ tname, name }) catch name
                else std.fmt.bufPrint(&hover_buf, "[{s} {s}]", .{ verb_word, name }) catch name;
                // A prompt sits under the person, clear of the name above them, unless the
                // message band is there: the log would cover it, so it goes above instead
                // (D-124, D-127).
                // A raised person's prompt hangs under their drawn feet (D-309).
                const prompt_y = pt.y - @max(0, drawn_lift(self.art, frame, e.entity, pt));
                const prompt_placement: LabelPlacement = if (self.label_reaches_band(prompt_y, ACTOR_SCREEN_RADIUS, 18, font.FONT_HEIGHT * 2)) .above else .below;
                layout_resolver.submit(TextLabel.init(
                    prompt,
                    pt.x,
                    prompt_y,
                    prompt_placement,
                    ACTOR_SCREEN_RADIUS + 18,
                    2,
                    to_layout(Color.wp_hover),
                    .waypoint_hover,
                    .hover_tooltip,
                ));
            }
        }

        // 5b. Resolve and Render all Floating In-World Labels (D-024)
        layout_resolver.resolve();
        for (layout_resolver.get_labels()) |lbl| {
            if (lbl.visible) {
                self.draw_text(
                    lbl.get_text(),
                    lbl.placed_x,
                    lbl.placed_y,
                    lbl.scale,
                    Color{ .r = lbl.color.r, .g = lbl.color.g, .b = lbl.color.b, .a = lbl.color.a },
                );
            }
        }

        self.draw_balloons(frame, actor_order[0..actor_count]);

        // 5c. A screen shake moves the stage drawn so far, labels and all, and nothing after it
        // (D-310): the pattern is the display clock's, so every host draws the same frames.
        const wobble = shake_mod.offset(frame.shake, self.animation_clock);
        self.shake_px = .{ wobble[0] * image_mod.SCALE, wobble[1] * image_mod.SCALE };
        if (self.canvas) |cv| effects_mod.shift(cv.pixels, @intCast(cv.width), @intCast(cv.height), self.shake_px[0], self.shake_px[1]);

        // 6. Top Status HUD Bar. Everything from here down is the window's own furniture, so the
        // band check skips it by kind (P43-02). It stays put while the camera moves.
        if (self.canvas) |*cv| {
            cv.rect_kind = .chrome;
            cv.origin_x = 0;
        }
        if (self.chrome_visible(frame)) {
        // The status line and timeline are the developer HUD (D-333); a player sees the stage.
        if (self.dev_hud) {
        self.fill_rect(0, 0, self.width, 48, Color.hud_bg);
        self.draw_line(0, 48, self.width, 48, Color.panel_border);

        var top_buf: [224]u8 = undefined;
        // Kept facts the profile cannot write, or entries from another build it keeps unread
        // (P74-09, D-360).
        var profile_buf: [40]u8 = undefined;
        const profile_part: []const u8 = if (frame.profile_unsaved)
            " | Profile: not saved"
        else if (frame.profile_unknown > 0)
            std.fmt.bufPrint(&profile_buf, " | Profile: {d} unread", .{frame.profile_unknown}) catch ""
        else
            "";
        // Message boxes past the queue of eight are dropped, never blocking a tick; the log
        // keeps each line, and the developer sees how many boxes went (P74-17, D-366).
        var note_buf: [80]u8 = undefined;
        const dropped = (self.talk_messages orelse &self.messages).dropped;
        const profile_note: []const u8 = if (dropped > 0)
            std.fmt.bufPrint(&note_buf, "{s} | Boxes dropped: {d}", .{ profile_part, dropped }) catch profile_part
        else
            profile_part;
        // The browser page has no speed keys, so its HUD does not offer them (jam F9, D-351).
        const speed_hint: []const u8 = if (builtin.cpu.arch.isWasm()) "" else " ([-]/[+] speed)";
        const top_text = if (self.menu.open)
            std.fmt.bufPrint(
                &top_buf,
                "BeSpoke Engine | Tick: {d:>3} | Facts: {d}{s} | [PAUSED] (Space to run)",
                .{ frame.tick, frame.fact_count, profile_note },
            ) catch "BeSpoke Engine"
        else if (is_paused)
            std.fmt.bufPrint(
                &top_buf,
                "BeSpoke Engine | Tick: {d:>3} | Facts: {d}{s} | [PAUSED] (Space to run, N to step)",
                .{ frame.tick, frame.fact_count, profile_note },
            ) catch "BeSpoke Engine"
        else if (self.current_tick_interval_ms >= 1000)
            std.fmt.bufPrint(
                &top_buf,
                "BeSpoke Engine | Tick: {d:>3} | Facts: {d}{s} | [RUNNING {d:.1}s]{s}",
                .{
                    frame.tick,
                    frame.fact_count,
                    profile_note,
                    @as(f32, @floatFromInt(self.current_tick_interval_ms)) / 1000.0,
                    speed_hint,
                },
            ) catch "BeSpoke Engine"
        else
            std.fmt.bufPrint(
                &top_buf,
                "BeSpoke Engine | Tick: {d:>3} | Facts: {d}{s} | [RUNNING {d}ms]{s}",
                .{
                    frame.tick,
                    frame.fact_count,
                    profile_note,
                    self.current_tick_interval_ms,
                    speed_hint,
                },
            ) catch "BeSpoke Engine";
        const status_col = if (is_paused or self.menu.open) Color.status_paused else Color.status_running;
        self.draw_text(top_text, 20, 16, 2, status_col);
        } else if (frame.status_len > 0) {
            // The player's status line takes the developer line's band (P74-19, D-368): an
            // overlay on the art's top rows, so no room, walk box, or hit test moves.
            self.fill_rect(0, 0, self.width, 48, Color.hud_bg);
            self.draw_line(0, 48, self.width, 48, Color.panel_border);
            self.draw_text(frame.get_status(), 20, 16, 2, Color.status_running);
        }

        // 6-host. The theme's own HUD elements, above the status bar (D-041)
        if (self.theme) |t| if (t.hud) |draw| draw(&self.canvas.?, frame);

        // 6a. Multi-Character Party Member Portraits (P21-01, D-025)
        if (frame.party_count > 1) {
            for (frame.party[0..frame.party_count], 0..) |member, p_idx| {
                const prect = get_party_portrait_rect(p_idx, frame.party_count, self.width);
                const is_active = (p_idx == frame.active_party_index);
                const is_hovered = (self.hovered_party_member != null and self.hovered_party_member.? == p_idx);

                const bg_col = if (is_active)
                    Color{ .r = 30, .g = 58, .b = 138, .a = 240 }
                else if (is_hovered)
                    Color{ .r = 51, .g = 65, .b = 85, .a = 240 }
                else
                    Color{ .r = 20, .g = 30, .b = 45, .a = 220 };

                const border_col = if (is_active)
                    Color{ .r = 250, .g = 204, .b = 21 }
                else if (is_hovered)
                    Color.white
                else
                    Color{ .r = 71, .g = 85, .b = 105 };

                self.fill_rect(prect.x, prect.y, prect.w, prect.h, bg_col);
                self.draw_rect_outline(prect.x, prect.y, prect.w, prect.h, border_col);
                if (is_active) {
                    self.draw_rect_outline(prect.x + 1, prect.y + 1, prect.w - 2, prect.h - 2, Color{ .r = 253, .g = 224, .b = 71 });
                }

                // Member icon token
                self.fill_circle(prect.x + 12, prect.y + 15, 6, border_col);

                // Portrait tag: "[1] <member name>"
                var pbuf: [32]u8 = undefined;
                const ptext = std.fmt.bufPrint(&pbuf, "[{d}] {s}", .{ p_idx + 1, words(member.get_name()) }) catch member.get_name();
                const text_col = if (is_active) Color{ .r = 254, .g = 240, .b = 138 } else Color.hud_text;
                self.draw_text(ptext, prect.x + 22, prect.y + 8, 1, text_col);
            }
        }

        // 6b. Interactive Time-Travel Timeline Scrubber Bar (P9-02, D-011), developer HUD only.
        if (self.dev_hud) {
        const tb_x: i32 = 20;
        const tb_y: i32 = 50;
        const tb_w: i32 = self.width - 40;
        const tb_h: i32 = 22;

        self.fill_rect(tb_x, tb_y, tb_w, tb_h, Color{ .r = 15, .g = 23, .b = 42, .a = 230 });
        self.draw_rect_outline(tb_x, tb_y, tb_w, tb_h, Color{ .r = 71, .g = 85, .b = 105 });

        if (frame.max_history_tick > 0) {
            const cur_t: f32 = @as(f32, @floatFromInt(frame.tick));
            const max_t: f32 = @as(f32, @floatFromInt(frame.max_history_tick));
            const ratio: f32 = @min(1.0, cur_t / max_t);
            const playhead_x = tb_x + @as(i32, @intFromFloat(ratio * @as(f32, @floatFromInt(tb_w))));

            // Elapsed bar fill
            self.fill_rect(tb_x + 2, tb_y + 3, playhead_x - tb_x, tb_h - 6, Color{ .r = 37, .g = 99, .b = 235, .a = 180 });

            // Playhead indicator
            self.fill_rect(playhead_x - 3, tb_y - 2, 6, tb_h + 4, Color.white);
            self.draw_rect_outline(playhead_x - 3, tb_y - 2, 6, tb_h + 4, Color.cue_alert);
        }

        var tb_text_buf: [80]u8 = undefined;
        // The newest tick can run one ahead of the last snapshot; the label never reads 29/28.
        const tb_last = @max(frame.tick, frame.max_history_tick);
        const tb_text = std.fmt.bufPrint(&tb_text_buf, "TIMELINE [Tick {d:>2}/{d:>2}] (Click or [< / >] to Scrub | Space: Pause)", .{ frame.tick, tb_last }) catch "TIMELINE";
        // Centred in the bar at the readable size (D-091); it was drawn 1 px under the fill's
        // top edge at scale 1 and read as cut off.
        const tb_scale: i32 = if (font.text_width(tb_text, 2) <= tb_w - 16) 2 else 1;
        const tb_text_y = tb_y + @divTrunc(tb_h - font.FONT_HEIGHT * tb_scale, 2);
        self.draw_text_fit(tb_text, tb_x + 8, tb_text_y, tb_w - 16, tb_scale, Color.hud_text);
        }

        const bar_y = self.height - 80;

        // 7a. Adventure Action Sentence Line (LucasArts / Sierra Standard)
        var action_sentence_buf: [128]u8 = undefined;
        if (self.action_sentence(frame, active_vs, &action_sentence_buf)) |sentence| {
            self.draw_text(sentence, 24, bar_y - 24, 2, Color{ .r = 250, .g = 204, .b = 21 });
        }

        // 7b. Adventure Verb Bar & Inventory Tray (P7-02, P7-03, D-009)
        self.fill_rect(0, bar_y - 6, self.width, 42, Color{ .r = 15, .g = 23, .b = 42, .a = 240 });
        self.draw_line(0, bar_y - 6, self.width, bar_y - 6, Color.panel_border);

        // Verb Buttons: custom verbset (P68-01, D-319) or stock 5 (WALK, LOOK, TALK, TAKE, USE)
        if (active_vs) |vs| {
            for (vs.verbs, 0..) |v, vi| {
                const bx = 20 + @as(i32, @intCast(vi)) * 74;
                const is_active = (vi == self.active_custom_verb);
                const scale: i32 = if (font.text_width(v.label, 2) <= 62) 2 else 1;
                const lw = font.text_width(v.label, scale);
                const ly = bar_y + @divTrunc(26 - font.FONT_HEIGHT * scale, 2);
                if (is_active) {
                    self.fill_rect(bx, bar_y, 68, 26, Color.wp_hover);
                    self.draw_rect_outline(bx, bar_y, 68, 26, Color.white);
                    self.draw_text(v.label, bx + @divTrunc(68 - lw, 2), ly, scale, Color.black);
                } else {
                    self.fill_rect(bx, bar_y, 68, 26, Color{ .r = 30, .g = 41, .b = 59 });
                    self.draw_rect_outline(bx, bar_y, 68, 26, Color{ .r = 71, .g = 85, .b = 105 });
                    self.draw_text(v.label, bx + @divTrunc(68 - lw, 2), ly, scale, Color.hud_text);
                }
            }
        } else {
            var vi: usize = 0;
            while (vi < 5) : (vi += 1) {
                const verb: AdventureVerb = @enumFromInt(@as(u8, @intCast(vi)));
                const bx = 20 + @as(i32, @intCast(vi)) * 74;
                const is_active = (self.active_verb == verb);

                if (is_active) {
                    self.fill_rect(bx, bar_y, 68, 26, Color.wp_hover);
                    self.draw_rect_outline(bx, bar_y, 68, 26, Color.white);
                    const label = verb.label();
                    const lw = font.text_width(label, 2);
                    self.draw_text(label, bx + @divTrunc(68 - lw, 2), bar_y + 6, 2, Color.black);
                } else {
                    self.fill_rect(bx, bar_y, 68, 26, Color{ .r = 30, .g = 41, .b = 59 });
                    self.draw_rect_outline(bx, bar_y, 68, 26, Color{ .r = 71, .g = 85, .b = 105 });
                    const label = verb.label();
                    const lw = font.text_width(label, 2);
                    self.draw_text(label, bx + @divTrunc(68 - lw, 2), bar_y + 6, 2, Color.hud_text);
                }
            }
        }

        // Inventory Tray (P7-03, P11-03)
        self.draw_text("ITEMS:", 400, bar_y + 6, 2, Color.hud_subtext);
        if (frame.inventory_count == 0) {
            self.draw_text("(Empty)", INVENTORY_X, bar_y + 6, 2, Color{ .r = 100, .g = 116, .b = 139 });
        } else {
            var slots: [8]InventorySlot = undefined;
            for (inventory_layout(self.width, frame.inventory[0..frame.inventory_count], &slots), 0..) |slot, idx| {
                const is_selected = (self.selected_inventory_item != null and self.selected_inventory_item.? == idx);
                const bg_col = if (is_selected) Color{ .r = 85, .g = 65, .b = 25 } else Color{ .r = 45, .g = 35, .b = 20 };
                const border_col = if (is_selected) Color{ .r = 250, .g = 204, .b = 21 } else Color.item_gold;
                const text_col = if (is_selected) Color{ .r = 254, .g = 240, .b = 138 } else Color.item_gold;

                self.fill_rect(slot.x, bar_y, slot.w, 26, bg_col);
                self.draw_rect_outline(slot.x, bar_y, slot.w, 26, border_col);
                if (is_selected) {
                    // Double border for glowing selected highlight
                    self.draw_rect_outline(slot.x + 1, bar_y + 1, slot.w - 2, 24, Color{ .r = 253, .g = 224, .b = 71 });
                }
                const dot_r: i32 = if (slot.scale == 2) 5 else 3;
                self.fill_circle(slot.x + 10, bar_y + 13, dot_r, border_col);
                const text_y = bar_y + 13 - @divTrunc(7 * slot.scale, 2);
                self.draw_text(slot.label, slot.x + 18, text_y, slot.scale, text_col);
            }
        }

        // 7c. Distaff Staff HUD (P22-02, D-029)
        if (frame.distaff.enabled) {
            self.render_distaff(&frame.distaff);
        }

        // 8. Bottom Controls HUD Bar: key help is the developer HUD (D-333), except the
        // distaff's note keys, which a player needs to play.
        // The command bar owns this strip when it shows (D-334).
        if ((self.dev_hud or frame.distaff.enabled) and !self.command_bar_shown(frame)) {
        self.fill_rect(0, self.height - 44, self.width, 44, Color.hud_bg);
        self.draw_line(0, self.height - 44, self.width, self.height - 44, Color.panel_border);
        const theme_footer: ?FooterHint = if (self.theme) |t| (if (t.footer) |ask| ask(frame) else null) else null;
        if (frame.distaff.enabled) {
            // Letter keys play notes in this mode, so advertise the shortcuts that still work
            const distaff_footer = if (frame.distaff.effective_slots() >= 8)
                "[C..B / 8 / Shift+C]: Notes | [Bksp]: Clear | [F1]: Debug | [`]: REPL | [Space]: Pause"
            else
                "[C D E F G A B]: Notes | [Bksp]: Clear | [F1]: Debug | [`]: REPL | [Space]: Pause";
            self.draw_footer_text(
                distaff_footer,
                Color{ .r = 250, .g = 204, .b = 21 },
            );
        } else if (self.footer_text) |text| {
            self.draw_footer_text(text, Color.hud_subtext);
        } else if (theme_footer) |hint| {
            self.draw_footer_text(hint.text, hint.color);
        } else {
            self.draw_footer_text(
                if (builtin.cpu.arch.isWasm())
                    "[Click]: Act | [Right-Click]: Verb | [Space]: Pause | [P]: Menu | [C]: REPL"
                else
                    "[Click]: Act | [Right-Click]: Verb | [-]/[+]: Speed | [Space]: Pause | [P]: Menu | [C]: REPL",
                Color.hud_subtext,
            );
        }
        }

        // 8. The message log under the stage (D-099): the newest line brightest at the bottom,
        // older lines dimmer above it, each wrapped to the band, on a dark band so they read
        // over any backdrop.
        const log_edge = self.log_right(frame.distaff.enabled);
        const log_text_width = log_edge - 24;
        var log: [LOG_ROWS]LogRow = undefined;
        if (self.log_since == null or self.animation_clock < self.log_since.?) self.log_since = self.animation_clock;
        // A faded log keeps its room (`log_reserve`), so an open card does not move as it goes.
        const log_alpha = self.log_opacity();
        const log_n = if (self.log_visible and log_alpha > 0) self.log_rows_for(&log, log_text_width) else 0;
        if (log_n > 0) {
            const bottom = self.log_bottom();
            const top = bottom - self.log_reserve_for(log_text_width);
            const log_fill_width = if (frame.distaff.enabled) log_edge - 16 else self.width - 32;
            self.fill_rect(16, top, log_fill_width, bottom - top, faded(Color.hud_bg, log_alpha));
            const shades = [_]Color{ Color{ .r = 100, .g = 116, .b = 139 }, Color.hud_subtext, Color.hud_text };
            for (log[0..log_n], 0..) |row, i| {
                const y = top + 3 + @as(i32, @intCast(i)) * LOG_ROW + 2;
                self.draw_text_fit(row.text, 24, y, log_text_width, 2, faded(shades[shades.len - 1 - @min(row.age, shades.len - 1)], log_alpha));
            }
        }
        }

        // 9. Dialogue panel: a waiting click-through message (D-080) covers the speaker, wrapped
        // line, and wrapped numbered choices (D-077) until the player dismisses it.
        // The panel is lifted clear of the log's own rows (D-099) and may cover the band's air:
        // it is drawn as the window's chrome, so the band check skips its rows while a stage
        // prompt under it stays measured (D-127).
        if (self.messages.front()) |beat| {
            const pname = display_mod.portrait_named(frame, beat.who());
            const inset_px: i32 = if (pname != null and has_portrait_art(self.art, pname.?)) DIALOGUE_PORTRAIT_PX else 0;
            const panel = self.place_card(get_message_panel_inset(beat, self.messages.hint(), self.width, self.height, self.bar_on() and !self.show_console, inset_px));
            const r = panel.rect;
            const ink = Color{ .r = 28, .g = 25, .b = 23 };
            const accent = Color{ .r = 180, .g = 83, .b = 9 };
            self.fill_rect(r.x, r.y, r.w, r.h, Color{ .r = 254, .g = 243, .b = 199 });
            self.draw_rect_outline(r.x, r.y, r.w, r.h, Color{ .r = 146, .g = 64, .b = 14 });
            self.draw_rect_outline(r.x + 2, r.y + 2, r.w - 4, r.h - 4, accent);
            if (inset_px > 0) {
                const box = Rect{ .x = r.x + 12, .y = r.y + 12, .w = inset_px, .h = inset_px };
                draw_dialogue_portrait(self, box, pname.?, beat.who().len > 0, accent);
            }
            for (panel.layout.slice()) |row| {
                const col = switch (row.kind) {
                    .speaker => accent,
                    .hint => Color{ .r = 120, .g = 53, .b = 15 },
                    else => ink,
                };
                self.draw_row(row, r.x + row.x, r.y + row.y, col);
            }
        } else if (self.active_balloon) |*b| {
            const live_p = display_mod.portrait_of(frame, b.speaker);
            b.set_portrait(if (live_p != null and has_portrait_art(self.art, live_p.?)) live_p else null);
            const panel = self.dialogue_panel_for(b);
            const r = panel.rect;
            const ink = Color{ .r = 28, .g = 25, .b = 23 };
            const accent = Color{ .r = 180, .g = 83, .b = 9 };

            self.fill_rect(r.x, r.y, r.w, r.h, Color{ .r = 254, .g = 243, .b = 199 });
            self.draw_rect_outline(r.x, r.y, r.w, r.h, Color{ .r = 146, .g = 64, .b = 14 });
            self.draw_rect_outline(r.x + 2, r.y + 2, r.w - 4, r.h - 4, accent);
            if (panel.layout.inset_w > 0) {
                const box = Rect{ .x = r.x + 12, .y = r.y + 12, .w = panel.layout.inset_w, .h = panel.layout.inset_h };
                const talking = self.talk.talking(b.speaker, self.animation_clock);
                draw_dialogue_portrait(self, box, b.get_portrait(), talking, accent);
            }

            // Choice backgrounds first, so the rows draw over them.
            const box_x = if (panel.layout.inset_w > 0) r.x + panel.layout.text_x - 4 else r.x + 8;
            const row_w = r.w - (box_x - r.x) - 8 - panel.scrollbar_w;
            for (0..panel.layout.choice_count) |slot| {
                const actual_idx = b.scroll_offset + slot;
                const is_hovered = self.hovered_choice != null and self.hovered_choice.? == actual_idx;
                const top = r.y + panel.layout.choice_top[slot];
                const height = panel.layout.choice_bottom[slot] - panel.layout.choice_top[slot];
                if (is_hovered) {
                    self.fill_rect(box_x, top, row_w, height, Color.wp_hover);
                    self.draw_rect_outline(box_x, top, row_w, height, Color.white);
                } else {
                    self.fill_rect(box_x, top, row_w, height, Color{ .r = 253, .g = 230, .b = 138 });
                    self.draw_rect_outline(box_x, top, row_w, height, Color{ .r = 217, .g = 119, .b = 6 });
                }
            }

            for (panel.layout.slice()) |row| {
                const x = r.x + row.x;
                const y = r.y + row.y;
                switch (row.kind) {
                    .speaker => self.draw_row(row, x, y, accent),
                    // A heading reads as a title: the speaker's accent, set apart from the body.
                    .heading => self.draw_row(row, x, y, Color{ .r = 146, .g = 64, .b = 14 }),
                    .hint => self.draw_row(row, x, y, Color{ .r = 120, .g = 53, .b = 15 }),
                    .prompt => self.draw_row(row, x, y, ink),
                    .choice => {
                        const actual_idx = b.scroll_offset + row.choice;
                        const is_hovered = self.hovered_choice != null and self.hovered_choice.? == actual_idx;
                        const col = if (is_hovered) Color.black else Color{ .r = 120, .g = 53, .b = 15 };
                        if (row.numbered) {
                            var num_buf: [8]u8 = undefined;
                            const num = std.fmt.bufPrint(&num_buf, "[{d}]", .{actual_idx + 1}) catch "[?]";
                            self.draw_text(num, x - panel.layout.indent, y, 2, col);
                        }
                        self.draw_row(row, x, y, col);
                    },
                }
            }

            // A scroll bar along the right edge when choices exceed the visible six (D-084): the
            // track spans the visible choices, and the thumb's size and place show which of all
            // the choices are in view. The wheel and arrow keys scroll.
            if (panel.scrollbar_w > 0 and panel.layout.choice_count > 0) {
                const last = panel.layout.choice_count - 1;
                const track_x = r.x + r.w - panel.scrollbar_w - 4;
                const track_top = r.y + panel.layout.choice_top[0];
                const track_h = panel.layout.choice_bottom[last] - panel.layout.choice_top[0];
                const total: i32 = b.choice_count;
                const shown: i32 = b.visible_choice_count();
                const thumb_h = @max(12, @divTrunc(track_h * shown, total));
                const thumb_y = track_top + @divTrunc((track_h - thumb_h) * @as(i32, b.scroll_offset), @max(1, total - shown));
                self.fill_rect(track_x, track_top, panel.scrollbar_w - 4, track_h, Color{ .r = 253, .g = 230, .b = 138 });
                self.draw_rect_outline(track_x, track_top, panel.scrollbar_w - 4, track_h, Color{ .r = 146, .g = 64, .b = 14 });
                self.fill_rect(track_x + 2, thumb_y + 2, panel.scrollbar_w - 8, thumb_h - 4, accent);
            }
        }
        // 10. In-Engine Debug Inspector Overlay (P9-01, D-011)
        if (self.show_debug_overlay) {
            const dbg_w: i32 = 340;
            const dbg_h: i32 = self.height - 180;
            const dbg_x: i32 = self.width - dbg_w - 20;
            const dbg_y: i32 = 80;

            self.fill_rect(dbg_x, dbg_y, dbg_w, dbg_h, Color{ .r = 10, .g = 15, .b = 30, .a = 240 });
            self.draw_rect_outline(dbg_x, dbg_y, dbg_w, dbg_h, Color.wp_hover);
            self.draw_text("=== RELATIONAL WORLD INSPECTOR (F1/D) ===", dbg_x + 12, dbg_y + 10, 1, Color.wp_hover);

            var cur_y: i32 = dbg_y + 26;
            self.draw_text("ACTIVE FACTS:", dbg_x + 12, cur_y, 1, Color.hud_subtext);
            cur_y += 14;

            const overlay_facts = self.shown_facts(frame);
            var fi: usize = 0;
            while (fi < overlay_facts.len and fi < 10) : (fi += 1) {
                const df = &overlay_facts[fi];
                var fbuf: [96]u8 = undefined;
                const fstr = if (df.expires_at_tick > 0)
                    std.fmt.bufPrint(&fbuf, " - {s}({s}, {s}) [exp:{d}]", .{ df.get_relation(), df.get_subject(), df.get_object(), df.expires_at_tick }) catch "?"
                else
                    std.fmt.bufPrint(&fbuf, " - {s}({s}, {s})", .{ df.get_relation(), df.get_subject(), df.get_object() }) catch "?";
                self.draw_text(fstr, dbg_x + 12, cur_y, 1, Color.hud_text);
                cur_y += 12;
            }

            cur_y += 6;
            self.draw_line(dbg_x + 10, cur_y, dbg_x + dbg_w - 10, cur_y, Color{ .r = 71, .g = 85, .b = 105 });
            cur_y += 6;

            self.draw_text("ACTIVE FIBERS & STACKS:", dbg_x + 12, cur_y, 1, Color.hud_subtext);
            cur_y += 14;

            var fib_i: usize = 0;
            while (fib_i < frame.debug_fiber_count and fib_i < 5) : (fib_i += 1) {
                const fib = &frame.debug_fibers[fib_i];
                var fib_buf: [96]u8 = undefined;
                const fib_str = std.fmt.bufPrint(&fib_buf, " #{d} [{s}] pc:{d:>3} depth:{d} prio:{d} ({s})", .{
                    fib.id, fib.get_owner(), fib.pc, fib.interrupt_depth, fib.priority, fib.get_state(),
                }) catch "?";
                self.draw_text(fib_str, dbg_x + 12, cur_y, 1, Color.hud_text);
                cur_y += 12;
            }

            cur_y += 6;
            self.draw_line(dbg_x + 10, cur_y, dbg_x + dbg_w - 10, cur_y, Color{ .r = 71, .g = 85, .b = 105 });
            cur_y += 6;

            self.draw_text("SPATIAL TOPOLOGY & AGENTS:", dbg_x + 12, cur_y, 1, Color.hud_subtext);
            cur_y += 14;
            for (frame.entities[0..frame.entity_count]) |e| {
                var ent_buf: [64]u8 = undefined;
                const status = if (e.is_moving) "moving" else "idle";
                const ent_str = std.fmt.bufPrint(&ent_buf, " * {s}: ({d}, {d}) [{s}]", .{ e.get_name(), e.x, e.y, status }) catch "?";
                self.draw_text(ent_str, dbg_x + 12, cur_y, 1, Color.white);
                cur_y += 12;
            }
        }

        // 10b. Typed-command bar (P26-03, D-057): one entry box in the strip under the verb bar
        // (D-334). Empty, it shows its help as dimmed placeholder text.
        if (self.command_bar_shown(frame)) {
            const bar = get_command_bar_rect(self.width, self.height);
            const focused = self.command_bar_focused;
            self.fill_rect(0, self.height - COMMAND_STRIP_H, self.width, COMMAND_STRIP_H, Color.hud_bg);
            self.draw_line(0, self.height - COMMAND_STRIP_H, self.width, self.height - COMMAND_STRIP_H, Color.panel_border);
            self.fill_rect(bar.x, bar.y, bar.w, bar.h, Color{ .r = 15, .g = 23, .b = 42, .a = 235 });
            self.draw_rect_outline(bar.x, bar.y, bar.w, bar.h, if (focused) Color.wp_hover else Color{ .r = 51, .g = 65, .b = 85 });
            const text_y = bar.y + @divTrunc(bar.h - font.FONT_HEIGHT * 2, 2);
            const typed = self.command_input[0..self.command_len];
            if (typed.len > 0) {
                var line_buf: [160]u8 = undefined;
                const line = std.fmt.bufPrint(&line_buf, "> {s}{s}", .{ typed, if (focused) "_" else "" }) catch "> _";
                self.draw_text_fit(line, bar.x + 10, text_y, bar.w - 20, 2, Color.white);
            } else {
                self.draw_text("> ", bar.x + 10, text_y, 2, if (focused) Color.white else Color.hud_subtext);
                const ph_x = bar.x + 10 + font.text_width("> ", 2);
                if (focused) self.draw_text("_", ph_x, text_y, 2, Color.white);
                // During an ask the prompt stands where the help would (P74-10, D-362).
                const hint = if (frame.asking()) frame.get_ask_prompt() else COMMAND_PLACEHOLDER;
                self.draw_text_fit(hint, ph_x + (if (focused) font.text_width("_", 2) + 4 else 0), text_y, bar.x + bar.w - 10 - ph_x - 20, 2, if (frame.asking()) Color.white else Color.placeholder);
            }
        }

        // 11. Live Interactive REPL Console Drawer (P9-03, D-011)
        if (self.show_console) {
            const con_x: i32 = 20;
            const con_w: i32 = self.width - 40;
            const con_h: i32 = 160;
            const con_y: i32 = self.height - con_h - 48;

            self.fill_rect(con_x, con_y, con_w, con_h, Color{ .r = 8, .g = 12, .b = 24, .a = 245 });
            self.draw_rect_outline(con_x, con_y, con_w, con_h, Color{ .r = 245, .g = 158, .b = 11 });
            self.draw_text(">>> BESPOKE LIVE REPL (Tab/C to Close | Type 'help' for commands) <<<", con_x + 14, con_y + 10, 1, Color{ .r = 245, .g = 158, .b = 11 });

            // History log
            var log_y: i32 = con_y + 26;
            var hi: usize = 0;
            while (hi < self.console_history_count) : (hi += 1) {
                const htext = self.console_history[hi][0..self.console_history_lens[hi]];
                self.draw_text(htext, con_x + 14, log_y, 1, Color.hud_subtext);
                log_y += 16;
            }

            // Input prompt line
            self.fill_rect(con_x + 10, con_y + con_h - 32, con_w - 20, 24, Color{ .r = 15, .g = 23, .b = 42 });
            self.draw_rect_outline(con_x + 10, con_y + con_h - 32, con_w - 20, 24, Color{ .r = 71, .g = 85, .b = 105 });

            var prompt_buf: [140]u8 = undefined;
            const cur_input = self.console_input[0..self.console_len];
            const prompt_text = std.fmt.bufPrint(&prompt_buf, "> {s}_", .{cur_input}) catch "> _";
            self.draw_text(prompt_text, con_x + 18, con_y + con_h - 26, 2, Color.white);
        }

        // 12. The game menu over the dimmed stage (P76-02, D-384)
        if (self.menu.open) {
            if (self.menu.page == .state) self.render_state_overlay(frame) else self.draw_menu();
        }

        // 12b. The theme's overlays, above everything else (D-041)
        if (self.canvas) |*cv| cv.rect_kind = .overlay;
        if (self.theme) |t| if (t.overlay) |draw| draw(&self.canvas.?, frame);
        if (self.canvas) |*cv| cv.rect_kind = .chrome;

        // 12b'. A room fading in comes up from black (D-299).
        if (fade_phase == .in) self.darken_stage(fade_phase.in.num, fade_phase.in.den);

        self.show_frame();
    }

    /// Brings what the menu shows up to date with the window: the slots its save list holds and
    /// what this window can do. The browser's host sets its own offers.
    fn sync_menu(self: *DisplayWindow) void {
        self.menu.newest = null;
        for (&self.menu.occupied, 0..) |*held, i| {
            const info = &self.save_manager.slots[i];
            held.* = info.occupied;
            if (!info.occupied or (info.corrupted and !info.has_backup)) continue;
            const best = if (self.menu.newest) |n| self.save_manager.slots[n].metadata.timestamp else null;
            if (best == null or info.metadata.timestamp > best.?) self.menu.newest = @intCast(i);
        }
        self.menu.offers.music = if (self.audio_bridge.soundtrack) |st| st.tracks.len > 0 else false;
        if (!self.menu_host_offers) {
            self.menu.offers.slots = menu_mod.SLOTS;
            self.menu.offers.quit = true;
            self.menu.offers.sound = self.audio_bridge.audio_enabled;
            self.menu.offers.state = self.dev_hud;
        }
    }

    /// Display frames an ending is on the stage before its card, at 60 a second.
    pub const ENDING_PAUSE: u64 = 90;

    /// The opening card (P76-07, D-390), over a game that is loaded and has not begun.
    pub fn open_title(self: *DisplayWindow, title: []const u8) void {
        self.menu.set_name(title);
        if (comptime builtin.os.tag != .freestanding) if (!self.menu_host_offers) self.save_manager.refresh_slots();
        self.sync_menu();
        self.show_card(.opening);
    }

    fn show_card(self: *DisplayWindow, card: menu_mod.Card) void {
        // A half-typed command has nowhere to go under a card.
        self.command_bar_focused = false;
        self.command_len = 0;
        self.menu.show_card(card);
    }

    /// Whether an ended game gets its card: a script that leaves every entry out has none, and
    /// its player types an ending.
    pub fn ending_card(self: *const DisplayWindow) bool {
        if (!self.cards) return false;
        var menu = self.menu;
        menu.page = .ending;
        var buf: [menu_mod.MAX_ROWS]menu_mod.Row = undefined;
        return menu.rows(&buf).len > 0;
    }

    /// Brings the ending card up once the game is over and its last words are read, and takes
    /// it down when the run is replaced under it, as a developer's rewind does.
    fn follow_ending(self: *DisplayWindow) void {
        if (!self.menu.over) {
            if (self.menu.card == .ending) self.menu.close();
            self.ended_at = null;
            return;
        }
        if (self.menu.open or !self.cards) return;
        const reading = self.messages.pending() or self.balloons.count > 0 or if (self.talk_messages) |m| m.pending() else false;
        // A clock set back, as a page's is when it loads, starts the pause again.
        const at = if (reading or (self.ended_at orelse 0) > self.animation_clock) null else self.ended_at;
        self.ended_at = at orelse self.animation_clock;
        if (at == null or self.animation_clock - at.? < ENDING_PAUSE) return;
        if (comptime builtin.os.tag != .freestanding) if (!self.menu_host_offers) self.save_manager.refresh_slots();
        self.sync_menu();
        if (self.ending_card()) self.show_card(.ending);
    }

    /// Opens the menu at `page`; one the game leaves out opens nothing.
    pub fn open_menu(self: *DisplayWindow, page: menu_mod.Page) UserAction {
        // The browser's slots are in its runtime's memory, not in files.
        if (comptime builtin.os.tag != .freestanding) if (!self.menu_host_offers) self.save_manager.refresh_slots();
        self.sync_menu();
        const allowed = switch (page) {
            .save => self.menu.shows(.save),
            .load => self.menu.shows(.load),
            else => true,
        };
        if (!allowed) return .none;
        if (self.menu.over and self.ending_card()) self.show_card(.ending) else self.menu.show(page);
        self.play_sfx(.click);
        return .toggle_menu;
    }

    fn menu_action(self: *DisplayWindow, choice: menu_mod.Choice) UserAction {
        // The new volume first, so the click answers at the volume just chosen.
        if (choice == .volume) self.apply_sound();
        self.play_sfx(.click);
        return switch (choice) {
            .none => .none,
            .closed => .toggle_menu,
            .save => |slot| .{ .save_slot = slot },
            .load => |slot| .{ .load_slot = slot },
            .restart => .restart,
            .undo => .undo,
            .sound => .toggle_sound,
            .volume => .set_volume,
            .quit => .quit,
        };
    }

    /// A key while the menu is open, in SDL's codes; the browser maps its own to them.
    pub fn menu_key(self: *DisplayWindow, frame: *const RenderFrame, sym: Keycode) UserAction {
        self.sync_menu();
        // The State page's own keys come first, so its arrows and Enter pick nothing here.
        if (self.menu.page == .state and self.inspector_key(frame, sym)) return .none;
        return switch (sym) {
            Keys.up => self.menu_action(self.menu.input(.up)),
            Keys.down => self.menu_action(self.menu.input(.down)),
            Keys.left => self.menu_action(self.menu.input(.left)),
            Keys.right => self.menu_action(self.menu.input(.right)),
            Keys.enter, Keys.kp_enter => self.menu_action(self.menu.input(.enter)),
            Keys.escape => self.menu_action(self.menu.input(.back)),
            key('p') => self.menu_action(self.menu.input(.close)),
            key('1')...key('9') => self.menu_action(self.menu.digit(@intCast(sym - key('0')))),
            else => .none,
        };
    }

    /// A tap on row `index` of the menu in the phone panel (P76-05, D-387); a volume goes to `level`.
    pub fn menu_tap(self: *DisplayWindow, index: usize, level: u8) UserAction {
        self.sync_menu();
        var buf: [menu_mod.MAX_ROWS]menu_mod.Row = undefined;
        const list = self.menu.rows(&buf);
        if (index >= list.len) return .none;
        self.menu.selected = index;
        return self.menu_action(switch (list[index]) {
            .volume => |volume| self.menu.set_level(volume, level),
            else => |row| self.menu.pick(row),
        });
    }

    pub fn menu_click(self: *DisplayWindow, frame: *const RenderFrame, x: i32, y: i32) UserAction {
        self.sync_menu();
        if (self.menu.page == .state) {
            _ = self.inspector_click(frame, x, y);
            return .none;
        }
        return self.menu_action(self.menu.click(x, y, self.width, self.height));
    }

    /// The desktop window turns its own sound on and off and keeps the player's choice beside
    /// the saves; the browser's page owns both.
    fn desktop_menu(self: *DisplayWindow, action: UserAction) UserAction {
        switch (action) {
            .toggle_sound => {
                self.menu.sound.on = !self.menu.sound.on;
                self.apply_sound();
            },
            .set_volume => {},
            else => return action,
        }
        // Settings that cannot be written still hold for this visit.
        if (comptime builtin.os.tag != .freestanding) self.menu.sound.write(self.save_manager.io, self.save_manager.save_dir) catch {};
        return .none;
    }

    /// The sound the player chose last time (P76-03, D-385).
    fn read_sound(self: *DisplayWindow) void {
        self.menu.sound = audio_mod.PlayerSound.read(self.save_manager.io, self.save_manager.save_dir);
        self.apply_sound();
    }

    /// Passes the menu's sound settings to the synthesizer. A browser's page starts and stops
    /// its own sound, so there the switch mutes nothing here.
    pub fn apply_sound(self: *DisplayWindow) void {
        var player = self.menu.sound;
        if (self.menu_host_offers) player.on = true;
        self.audio_bridge.set_player_sound(player);
    }

    /// The game menu (P76-02, D-384): a title, a status line, and one row for each choice.
    fn draw_menu(self: *DisplayWindow) void {
        self.sync_menu();
        const opening = self.menu.card == .opening;
        self.fill_rect(0, 0, self.width, self.height, Color{ .r = 5, .g = 8, .b = 18, .a = if (opening) 170 else 150 });
        const box = self.menu.panel(self.width, self.height);
        if (opening and self.show_stage_chrome and !self.hud_hidden_active) {
            // The verb and command bars have nothing to act on before the game begins.
            const bars = 88;
            self.fill_rect(0, self.height - bars, self.width, bars, Color{ .r = 5, .g = 8, .b = 18 });
        }
        if (self.menu.page == .opening) {
            self.draw_title(box);
        } else {
            self.fill_rect(box.x, box.y, box.w, box.h, Color{ .r = 12, .g = 19, .b = 34, .a = 250 });
            self.draw_rect_outline(box.x, box.y, box.w, box.h, Color.wp_hover);
            self.draw_centred(self.menu.title(), box.y + 24, box, 4, Color.white);
            if (self.menu.page != .ending) self.draw_centred(self.menu.status(), box.y + 70, box, 2, Color.status_running);
        }
        if (self.menu.page == .ending) {
            var lines: [menu_mod.ENDING_ROWS][]const u8 = undefined;
            for (self.menu.ended_rows(self.width, &lines), 0..) |line, i|
                self.draw_centred(line, box.y + 72 + @as(i32, @intCast(i)) * menu_mod.ENDING_ROW, box, 2, Color.hud_text);
            self.draw_centred(self.menu.status(), self.menu.row_rect(0, self.width, self.height).y - 30, box, 2, Color.status_running);
        }
        if (self.menu.page == .help) self.draw_menu_help(box);

        var buf: [menu_mod.MAX_ROWS]menu_mod.Row = undefined;
        for (self.menu.rows(&buf), 0..) |row, i| {
            const r = self.menu.row_rect(i, self.width, self.height);
            const picked = i == self.menu.selected;
            self.fill_rect(r.x, r.y, r.w, r.h, if (picked) Color{ .r = 22, .g = 101, .b = 52 } else Color{ .r = 30, .g = 41, .b = 59 });
            self.draw_rect_outline(r.x, r.y, r.w, r.h, if (picked) Color.status_running else Color{ .r = 71, .g = 85, .b = 105 });
            switch (row) {
                .volume => |volume| self.draw_menu_volume(volume, r),
                .slot => |slot| self.draw_menu_slot(slot, r),
                else => {
                    var line_buf: [96]u8 = undefined;
                    const text = self.menu.row_label(row);
                    const keyed = row == .entry and row.entry == .resume_game and !self.pause_key_taken;
                    self.draw_row_text(if (keyed) std.fmt.bufPrint(&line_buf, "{s} [P]", .{text}) catch text else text, r);
                },
            }
        }
    }

    /// The game's title, as large as fits in two rows, and the card's status line under it.
    fn draw_title(self: *DisplayWindow, box: menu_mod.Rect) void {
        const text = self.menu.title();
        var rows: [3][]const u8 = undefined;
        var scale: i32 = 9;
        const count = while (true) : (scale -= 1) {
            const n = dialogue_panel.wrap(text, @intCast(@divTrunc(box.w, font.char_width(scale))), &rows);
            if (n <= 2 or scale == 2) break @min(n, 2);
        };
        const line_h = (font.FONT_HEIGHT + 3) * scale;
        const rows_top = self.menu.row_rect(0, self.width, self.height).y;
        var y = box.y + @divTrunc(rows_top - 40 - box.y - @as(i32, @intCast(count)) * line_h, 2);
        for (rows[0..count]) |row| {
            const x = box.x + @divTrunc(box.w - font.text_width(row, scale), 2);
            self.draw_text(row, x + scale, y + scale, scale, Color{ .r = 5, .g = 8, .b = 18 });
            self.draw_text(row, x, y, scale, Color.white);
            y += line_h;
        }
        self.draw_centred(self.menu.status(), rows_top - 30, box, 2, Color.status_running);
    }

    fn draw_centred(self: *DisplayWindow, text: []const u8, y: i32, box: menu_mod.Rect, scale: i32, col: Color) void {
        if (text.len == 0) return;
        const room = box.w - 32;
        var sc = scale;
        while (sc > 1 and font.text_width(text, sc) > room) sc -= 1;
        const w = @min(font.text_width(text, sc), room);
        self.draw_text_fit(text, box.x + @divTrunc(box.w - w, 2), y, room, sc, col);
    }

    fn draw_row_text(self: *DisplayWindow, text: []const u8, r: menu_mod.Rect) void {
        const scale: i32 = if (r.h >= 40) 3 else 2;
        self.draw_centred(text, r.y + @divTrunc(r.h - font.FONT_HEIGHT * scale, 2), r, scale, Color.white);
    }

    /// A volume: its name, then a minus, a cell for each step, and a plus.
    fn draw_menu_volume(self: *DisplayWindow, volume: menu_mod.Volume, r: menu_mod.Rect) void {
        const bar = menu_mod.Slider.of(r);
        const scale: i32 = if (r.h >= 40) 3 else 2;
        const mid = r.y + @divTrunc(r.h - font.FONT_HEIGHT * scale, 2);
        // Volumes can be set with the sound off; the row reads as waiting for it.
        const lit = if (self.menu.sound.on) Color.white else Color.hud_subtext;
        self.draw_text_fit(self.menu.volume_label(volume), r.x + 16, mid, bar.minus.x - r.x - 24, scale, lit);
        self.draw_centred("-", mid, bar.minus, scale, lit);
        self.draw_centred("+", mid, bar.plus, scale, lit);
        const level = self.menu.level(volume);
        for (1..audio_mod.VOLUME_STEPS + 1) |step| {
            const cell = bar.cell(@intCast(step));
            if (step <= level) self.fill_rect(cell.x, cell.y, cell.w, cell.h, lit);
            self.draw_rect_outline(cell.x, cell.y, cell.w, cell.h, Color.hud_subtext);
        }
    }

    /// A save slot: its number, the picture kept with it, the room, and how long it had run.
    fn draw_menu_slot(self: *DisplayWindow, slot: u8, r: menu_mod.Rect) void {
        const info = &self.save_manager.slots[slot];
        const mid = r.y + @divTrunc(r.h, 2);
        var num: [4]u8 = undefined;
        self.draw_text(std.fmt.bufPrint(&num, "{d}", .{slot + 1}) catch "", r.x + 16, mid - 10, 3, Color.white);
        const px: i32 = if (r.h >= 60) 4 else if (r.h >= 40) 3 else 0;
        const text_x = r.x + 56 + @as(i32, save_mod.THUMB_WIDTH) * px + 16;
        const room = r.x + r.w - text_x - 12;
        const says = self.slot_words(slot);
        if (says.time_len == 0) return self.draw_text_fit(says.name(), text_x, mid - 7, room, 2, if (info.occupied) Color.cue_alert else Color.hud_subtext);
        const meta = &info.metadata;
        for (0..save_mod.THUMB_HEIGHT) |ty| for (0..save_mod.THUMB_WIDTH) |tx| {
            const rgb = save_mod.unpack_rgb332(meta.thumbnail[ty * save_mod.THUMB_WIDTH + tx]);
            self.fill_rect(
                r.x + 56 + @as(i32, @intCast(tx)) * px,
                mid - @divTrunc(@as(i32, save_mod.THUMB_HEIGHT) * px, 2) + @as(i32, @intCast(ty)) * px,
                px,
                px,
                Color{ .r = rgb.r, .g = rgb.g, .b = rgb.b },
            );
        };
        self.draw_text_fit(says.name(), text_x, mid - 20, room, 2, Color.white);
        self.draw_text_fit(says.time(), text_x, mid + 6, room, 2, Color.hud_subtext);
    }

    /// What a save slot says: the room and how long the game had run, or, with no time, that it
    /// is empty or damaged.
    pub const SlotWords = struct {
        name_buf: [96]u8 = undefined,
        name_len: usize = 0,
        time_buf: [64]u8 = undefined,
        time_len: usize = 0,

        pub fn name(self: *const SlotWords) []const u8 {
            return self.name_buf[0..self.name_len];
        }

        pub fn time(self: *const SlotWords) []const u8 {
            return self.time_buf[0..self.time_len];
        }
    };

    pub fn slot_words(self: *const DisplayWindow, slot: u8) SlotWords {
        const info = &self.save_manager.slots[slot];
        var out = SlotWords{};
        // A damaged slot whose backup reads shows the backup, which is what loading it restores.
        const readable = info.occupied and (!info.corrupted or info.has_backup);
        var room_buf: [64]u8 = undefined;
        const raw = info.metadata.get_scene_name();
        const text = if (!info.occupied)
            self.menu.words(.menu_slot_empty)
        else if (!readable)
            self.menu.words(.menu_slot_damaged)
        else if (self.menu.world) |w| dialogue_panel.named(w, raw, &room_buf) else raw;
        out.name_len = text_limits.fit(&out.name_buf, text).len;
        if (readable) {
            var time_buf: [64]u8 = undefined;
            out.time_len = text_limits.fit(&out.time_buf, self.menu.slot_time(info.metadata.current_tick, &time_buf)).len;
        }
        return out;
    }

    /// The Help lines that hold for this game. A text-first game (D-191) has no verbs to click
    /// and no keys but its command line's.
    fn help_keys(self: *const DisplayWindow, buf: *[8]phrase_mod.Key) []const phrase_mod.Key {
        const clicked = self.show_stage_chrome;
        const l_is_free = self.log_fades and self.log_always and for (self.menu.buttons) |b| {
            if (b.key == 'L') break false;
        } else true;
        const lines = [_]struct { key: phrase_mod.Key, holds: bool }{
            .{ .key = .help_walk, .holds = clicked and !self.menu.unseen },
            .{ .key = .help_click, .holds = clicked },
            .{ .key = .help_verb, .holds = clicked },
            .{ .key = .help_type, .holds = clicked and self.command_bar_enabled },
            .{ .key = .help_typed, .holds = !clicked },
            .{ .key = .help_choose, .holds = clicked },
            .{ .key = .help_log, .holds = clicked and l_is_free },
            .{ .key = .help_menu, .holds = clicked and !self.pause_key_taken },
        };
        var count: usize = 0;
        for (lines) |line| if (line.holds) {
            buf[count] = line.key;
            count += 1;
        };
        return buf[0..count];
    }

    /// How to play: the game's own words when its script gives them, else the lines that hold
    /// for this game and the buttons it declares.
    fn draw_menu_help(self: *DisplayWindow, box: menu_mod.Rect) void {
        const columns: usize = @intCast(@divTrunc(box.w - 48, font.text_width("MM", 2) - font.text_width("M", 2)));
        const bottom = self.menu.row_rect(0, self.width, self.height).y - 6;
        var y = box.y + 80;
        const own = self.menu.words(.menu_help_text);
        if (own.len > 0) {
            self.draw_help_lines(own, columns, box.x + 24, &y, bottom);
            return;
        }
        var keys: [8]phrase_mod.Key = undefined;
        for (self.help_keys(&keys)) |line| self.draw_help_lines(self.menu.words(line), columns, box.x + 24, &y, bottom);
        for (self.menu.buttons) |b| {
            if (b.key == 0 or !self.show_stage_chrome) continue;
            var buf: [96]u8 = undefined;
            self.draw_help_lines(std.fmt.bufPrint(&buf, "{c}: {s}", .{ b.key, b.label }) catch b.label, columns, box.x + 24, &y, bottom);
        }
    }

    fn draw_help_lines(self: *DisplayWindow, text: []const u8, columns: usize, x: i32, y: *i32, bottom: i32) void {
        if (text.len == 0) return;
        var rows: [16][]const u8 = undefined;
        for (rows[0..dialogue_panel.wrap(text, columns, &rows)]) |row| {
            if (y.* + font.FONT_HEIGHT * 2 > bottom) return;
            self.draw_text(row, x, y.*, 2, Color.hud_text);
            y.* += 20;
        }
        y.* += 6;
    }

    fn show_frame(self: *DisplayWindow) void {
        // 12c. A short window shows the whole logical frame, band included, scaled down.
        self.present_scaled();

        // 13. Present: a window on screen shows the canvas through its texture.
        // The browser has no SDL; its host copies the canvas itself.
        if (comptime builtin.os.tag != .freestanding) {
            if (self.renderer != null) {
                self.present();
                // One shown frame: the desktop loop presents at the display rate (D-152).
                // A paused game's art, balloons, and timed boxes wait with its clock (D-381).
                if (!self.holds_clock()) self.animation_clock +%= 1;
            }
        }
    }

    fn present(self: *DisplayWindow) void {
        const r: *c.SDL_Renderer = @ptrCast(self.renderer.?);
        const t: *c.SDL_Texture = @ptrCast(self.texture orelse return);
        const cv = self.canvas orelse return;
        _ = c.SDL_UpdateTexture(t, null, cv.pixels.ptr, cv.width * 4);
        // Clear the whole target first so the bars beside a letterboxed frame are black
        // rather than the last frame's edge (D-125). The texture fills the logical viewport.
        _ = c.SDL_SetRenderDrawColor(r, 0, 0, 0, 255);
        _ = c.SDL_RenderClear(r);
        _ = c.SDL_RenderCopy(r, t, null, null);
        c.SDL_RenderPresent(r);
    }
};

test "renderer coordinate conversion and hit testing" {
    const testing = std.testing;

    const pt = world_to_screen(20, 0, 960, 540);
    // Center is (480, 290). With world_x=20: 480 - 280 + 20*14 = 200 + 280 = 480.
    try testing.expectEqual(@as(i32, 480), pt.x);
    try testing.expectEqual(@as(i32, 290), pt.y);

    const waypoints = [_]RenderWaypoint{
        .{
            .id = 1,
            .room = EntityId.from_int(1),
            .x = 0,
            .y = 0,
            .name = undefined,
            .name_len = 0,
        },
        .{
            .id = 2,
            .room = EntityId.from_int(1),
            .x = 20,
            .y = 0,
            .name = undefined,
            .name_len = 0,
        },
    };

    // Hit test exact waypoint 2 coordinates
    const hit_id = hit_test_waypoint(pt.x, pt.y, &waypoints, 960, 540);
    try testing.expectEqual(@as(?WaypointId, 2), hit_id);

    // Hit test off-screen / empty area
    const miss_id = hit_test_waypoint(10, 10, &waypoints, 960, 540);
    try testing.expectEqual(@as(?WaypointId, null), miss_id);

    const hotspots = [_]RenderHotspot{
        .{
            .entity = EntityId.from_int(50),
            .room = EntityId.from_int(1),
            .x = 20,
            .y = 0,
            .radius = 10,
            .name = undefined,
            .name_len = 0,
            .examine_text = undefined,
            .examine_len = 0,
        },
    };

    const hs_hit = hit_test_hotspot(pt.x, pt.y, &hotspots, 960, 540, null);
    try testing.expectEqual(@as(?usize, 0), hs_hit);

    const hs_miss = hit_test_hotspot(10, 10, &hotspots, 960, 540, null);
    try testing.expectEqual(@as(?usize, null), hs_miss);

    // Hit test verb buttons
    const btn_look = hit_test_verb_button(100, 540 - 70, 540);
    try testing.expectEqual(@as(?AdventureVerb, .look_at), btn_look);

    const btn_miss = hit_test_verb_button(10, 10, 540);
    try testing.expectEqual(@as(?AdventureVerb, null), btn_miss);

    // Test entity visual standoff for multiple actors at the same position
    const entities = [_]RenderEntity{
        .{
            .entity = EntityId.from_int(10),
            .x = 0,
            .y = 0,
            .current_wp = 1,
            .is_moving = false,
            .name = undefined,
            .name_len = 0,
        },
        .{
            .entity = EntityId.from_int(11),
            .x = 0,
            .y = 0,
            .current_wp = 1,
            .is_moving = false,
            .name = undefined,
            .name_len = 0,
        },
    };
    const e0_layout = get_entity_screen_layout(0, &entities, 960, 540);
    const e1_layout = get_entity_screen_layout(1, &entities, 960, 540);
    // Entity 0 shifted left by 30, entity 1 shifted right by 30 with non-overlapping staggered labels
    try testing.expect(e0_layout.pos.x < e1_layout.pos.x);
    try testing.expectEqual(@as(i32, 200 - 30), e0_layout.pos.x);
    try testing.expectEqual(@as(i32, 200 + 30), e1_layout.pos.x);
    try testing.expect(e0_layout.label_y != e1_layout.label_y);
    try testing.expect(e0_layout.status_y != e1_layout.status_y);

    // Hit test actor coordinates
    const act0_hit = hit_test_actor(e0_layout.pos.x, e0_layout.pos.y, &entities, 960, 540, null);
    try testing.expectEqual(@as(?usize, 0), act0_hit);

    const act1_hit = hit_test_actor(e1_layout.pos.x, e1_layout.pos.y, &entities, 960, 540, null);
    try testing.expectEqual(@as(?usize, 1), act1_hit);
}

test "P11-03: inventory item hit testing and two-operand combining interaction" {
    const testing = std.testing;

    var inv = [_]RenderInventoryItem{
        .{
            .entity = EntityId.from_int(101),
            .name = undefined,
            .name_len = 0,
        },
        .{
            .entity = EntityId.from_int(102),
            .name = undefined,
            .name_len = 0,
        },
    };
    const name0 = "Syrup";
    @memcpy(inv[0].name[0..name0.len], name0);
    inv[0].name_len = name0.len;

    const name1 = "Tape";
    @memcpy(inv[1].name[0..name1.len], name1);
    inv[1].name_len = name1.len;

    // Hit test item 0 and item 1
    // screen_h = 540, bar_y = 540 - 78 = 462
    const hit_item0 = hit_test_inventory_item(490, 470, 960, 540, &inv);
    try testing.expectEqual(@as(?usize, 0), hit_item0);

    const hit_item1 = hit_test_inventory_item(600, 470, 960, 540, &inv);
    try testing.expectEqual(@as(?usize, 1), hit_item1);

    // Test selection and cancellation state in DisplayWindow
    var win = try DisplayWindow.init(std.testing.io, "Test Window", 960, 540);
    defer win.deinit();

    try testing.expect(win.selected_inventory_item == null);
    win.selected_inventory_item = 0;
    try testing.expectEqual(@as(?usize, 0), win.selected_inventory_item);

    // Deselect
    win.selected_inventory_item = null;
    try testing.expect(win.selected_inventory_item == null);
}

test "P12-03: display renderer dynamically recognizes scene themes from RenderFrame" {
    const testing = std.testing;

    var frame = std.mem.zeroes(RenderFrame);

    // 1. Spitting competition theme
    const spit_scene = "Spitting Competition";
    @memcpy(frame.current_scene[0..spit_scene.len], spit_scene);
    frame.current_scene_len = spit_scene.len;
    try testing.expectEqualStrings("Spitting Competition", frame.get_current_scene());

    // 2. Wine cellar theme
    const cellar_scene = "Wine Cellar";
    @memcpy(frame.current_scene[0..cellar_scene.len], cellar_scene);
    frame.current_scene_len = cellar_scene.len;
    try testing.expectEqualStrings("Wine Cellar", frame.get_current_scene());

    // 3. Tavern theme
    const tavern_scene = "Tavern";
    @memcpy(frame.current_scene[0..tavern_scene.len], tavern_scene);
    frame.current_scene_len = tavern_scene.len;
    try testing.expectEqualStrings("Tavern", frame.get_current_scene());

    // Verify headless window can render all frames without panic
    var win = try DisplayWindow.init(std.testing.io, "Scene Switcher Test", 960, 540);
    defer win.deinit();

    win.render_frame(&frame, false);
}

test "P13-03/D-077: the dialogue panel wraps, scrolls, and selects choices" {
    const testing = std.testing;

    var win = try DisplayWindow.init(std.testing.io, "Dialogue Test", 960, 600);
    defer win.deinit();

    const choices = [_][]const u8{
        "Ask about the cat",
        "Rent motorcycle",
        "Inquire about the templar church",
        "Ask about the harbour",
        "Buy bottled spring water",
        "Examine tourist postcards",
        "Ask about the rector",
        "Say goodbye and leave",
    };

    // Show dialogue with 8 choices
    win.show_dialogue(
        EntityId.from_int(1),
        Point{ .x = 400, .y = 350 },
        "Harbour Clerk",
        "Bonjour! Can I help you with something?",
        &choices,
    );

    try testing.expect(win.active_balloon != null);
    const balloon = &win.active_balloon.?;

    // 1. Verify capacity and sizing
    try testing.expectEqual(@as(u8, 8), balloon.choice_count);
    try testing.expectEqual(@as(u8, 6), balloon.visible_choice_count());
    try testing.expectEqual(@as(u8, 2), balloon.max_scroll_offset());
    try testing.expectEqual(@as(u8, 0), balloon.scroll_offset);

    // The panel is centred above the verb bar, as wide as its rows plus a scroll bar, and
    // holds six visible choices (D-077, D-084).
    const panel = get_dialogue_panel(balloon, 960, 540, false);
    try testing.expectEqual(panel.layout.width + SCROLLBAR_W, panel.rect.w);
    try testing.expect(panel.rect.w < 920);
    try testing.expectEqual(@divTrunc(960 - panel.rect.w, 2), panel.rect.x);
    try testing.expect(panel.rect.y >= 76);
    try testing.expect(panel.rect.y + panel.rect.h <= 540 - 110);
    try testing.expectEqual(@as(usize, 6), panel.layout.choice_count);
    try testing.expectEqual(SCROLLBAR_W, panel.scrollbar_w);
    // Scrolling never changes the panel's width.
    balloon.scroll_offset = balloon.max_scroll_offset();
    try testing.expectEqual(panel.rect.w, get_dialogue_panel(balloon, 960, 540, false).rect.w);
    balloon.scroll_offset = 0;
    try testing.expectEqualStrings("Harbour Clerk", balloon.get_speaker_name());

    const mid_x = panel.rect.x + 40;
    const row_y = struct {
        fn of(p: *const DialoguePanel, slot: usize) i32 {
            return p.rect.y + p.layout.choice_top[slot] + 4;
        }
    }.of;

    // 2. Hit-testing at scroll_offset == 0
    try testing.expectEqual(@as(?u8, 0), hit_test_dialogue_panel(mid_x, row_y(&panel, 0), balloon, &panel));
    try testing.expectEqual(@as(?u8, 1), hit_test_dialogue_panel(mid_x, row_y(&panel, 1), balloon, &panel));

    // 3. Scroll offset == 2: slot 0 is choice 2 and slot 5 is choice 7.
    win.active_balloon.?.scroll_offset = 2;
    const balloon_scrolled = &win.active_balloon.?;
    const scrolled = get_dialogue_panel(balloon_scrolled, 960, 540, false);
    try testing.expectEqual(@as(?u8, 2), hit_test_dialogue_panel(mid_x, row_y(&scrolled, 0), balloon_scrolled, &scrolled));
    try testing.expectEqual(@as(?u8, 7), hit_test_dialogue_panel(mid_x, row_y(&scrolled, 5), balloon_scrolled, &scrolled));

    // Miss outside the panel, and on the prompt row above the choices.
    try testing.expectEqual(@as(?u8, null), hit_test_dialogue_panel(10, 10, balloon_scrolled, &scrolled));
    try testing.expectEqual(@as(?u8, null), hit_test_dialogue_panel(mid_x, scrolled.rect.y + 4, balloon_scrolled, &scrolled));

    // A long line wraps inside the panel instead of running past its edge, and the speaker's
    // entity name is shown as a display name.
    win.show_dialogue(EntityId.from_int(2), Point{ .x = 0, .y = 0 }, "HarbourWarden", "You wield that sword like a mop handle! " ++ "You wield that sword like a mop handle! " ++ "You wield that sword like a mop handle! ", &[_][]const u8{"Unfortunately for you, they'll be too busy picking apart your reputation."});
    const long = &win.active_balloon.?;
    try testing.expectEqualStrings("Harbour Warden", long.get_speaker_name());
    const narrow = get_dialogue_panel(long, 640, 540, false);
    var rows: usize = 0;
    for (narrow.layout.slice()) |row| {
        try testing.expect(row.x + font.text_width(row.text, 2) <= narrow.rect.w - 12);
        rows += 1;
    }
    try testing.expect(rows >= 6);

    // 4. Dismiss dialogue
    win.dismiss_dialogue();
    try testing.expect(win.active_balloon == null);
}

test "P14-02: set_cue_banner supports long examine descriptions up to 256 bytes without truncation" {
    const testing = std.testing;

    var win = try DisplayWindow.init(std.testing.io, "Banner Test", 1280, 720);
    defer win.deinit();

    const long_msg = "Room Desk: A wooden desk with a black marker, masking tape, and breakfast syrup.";
    win.set_cue_banner(long_msg, 120);

    try testing.expectEqual(long_msg.len, win.cue_banner_len);
    try testing.expectEqualStrings(long_msg, win.cue_banner_text[0..win.cue_banner_len]);
    try testing.expectEqualStrings(long_msg, win.log_line(0));
}

test "D-099: the message log keeps the three newest lines under the stage, and the panel stays clear of it" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer win.deinit();
    win.set_cue_banner("One.", 0);
    win.set_cue_banner("Two.", 0);
    // The same line again, as a host setting its banner every frame, is not repeated.
    win.set_cue_banner("Two.", 0);
    win.set_cue_banner("Three.", 0);
    win.set_cue_banner("Four.", 0);
    try testing.expectEqual(@as(usize, 3), win.log_count);
    try testing.expectEqualStrings("Two.", win.log_line(0));
    try testing.expectEqualStrings("Four.", win.log_line(2));

    // Lines do not time out: hundreds of frames later the log is unchanged.
    const frame = std.mem.zeroes(RenderFrame);
    for (0..200) |_| win.render_frame(&frame, false);
    try testing.expectEqual(@as(usize, 3), win.log_count);
    // It is drawn above the action sentence: its band sits there.
    try testing.expectEqual(Color.hud_bg.r, @min(Color.hud_bg.r, win.canvas.?.get_pixel(20, win.log_bottom() - 2).r));

    // An open dialogue panel ends above the log.
    win.show_dialogue(EntityId.from_int(1), .{ .x = 600, .y = 300 }, "Pilot", "Which way?", &.{ "North", "South" });
    const panel = win.dialogue_panel_for(&win.active_balloon.?);
    try testing.expect(panel.rect.y + panel.rect.h <= win.log_bottom() - win.log_reserve());
}

/// The record of a string a frame drew, for the band tests (D-124, D-127).
fn drawn_text(probe: *const canvas_mod.TextProbe, text: []const u8) ?canvas_mod.TextDraw {
    for (probe.draws[0..probe.count]) |d| {
        if (std.mem.eql(u8, d.get_text(), text)) return d;
    }
    return null;
}

test "D-127: a person's prompt goes above them rather than under the message band" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer win.deinit();
    var probe = canvas_mod.TextProbe{};
    win.canvas.?.text_probe = &probe;
    defer win.canvas.?.text_probe = null;

    // A person on a mark at world y 8 draws at row 476, the row Q-013 describes. The prompt
    // under them would start at 512, inside the band's top of 504, so it goes above them; a
    // person high on the stage keeps it below. No proof scene is needed for either answer.
    var frame = std.mem.zeroes(RenderFrame);
    const name = "Innkeeper";
    @memcpy(frame.entities[0].name[0..name.len], name);
    frame.entities[0].name_len = name.len;
    frame.entities[0].entity = EntityId.from_int(7);
    frame.entity_count = 1;
    win.hovered_actor = 0;
    win.active_verb = .talk_to;

    frame.entities[0].y = 8;
    probe.count = 0;
    win.render_frame(&frame, false);
    const low = drawn_text(&probe, "[Talk to Innkeeper]") orelse return error.PromptNotDrawn;
    const low_row = world_to_screen(0, 8, win.width, win.height).y;
    try testing.expectEqual(@as(i32, 476), low_row);
    try testing.expect(low.y < low_row);
    try testing.expect(low.y + low.h <= message_band_top(win.height));

    frame.entities[0].y = 0;
    probe.count = 0;
    win.render_frame(&frame, false);
    const high = drawn_text(&probe, "[Talk to Innkeeper]") orelse return error.PromptNotDrawn;
    const high_row = world_to_screen(0, 0, win.width, win.height).y;
    try testing.expect(high.y > high_row);
    try testing.expect(high.y + high.h <= message_band_top(win.height));
}

test "D-124: a mark's name goes above the mark rather than under the message band" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer win.deinit();
    // The tallest band leaves a top of 504 on a 720-pixel window: a name under a mark at 500
    // would be covered, and one under a mark at 380 is far clear. The bar is counted even
    // with the window's bar off, so the answer does not change when a page turns it on.
    win.enable_command_bar(true);
    try testing.expect(win.mark_label_needs_air(500, 10));
    try testing.expect(!win.mark_label_needs_air(380, 10));
    win.enable_command_bar(false);
    try testing.expect(win.mark_label_needs_air(500, 10));
    try testing.expect(!win.mark_label_needs_air(470, 10));
}

test "D-099: a long log line wraps into rows at the band's width instead of shrinking" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer win.deinit();
    const max_w = win.width - 48;
    win.set_cue_banner("An older line.", 0);
    const long_line = "Hero: \"He's heading back to his post. Now, while his back's turned! I heave the weight into the line of his rope.\"  Mule: \"Hronk!\"  Hero: \"Caught.\"";
    win.set_cue_banner(long_line, 0);
    var rows: [LOG_ROWS]LogRow = undefined;
    const n = win.log_rows(&rows);
    // Two rows for the long line, one above for the older line, each at scale 2 within the band.
    try testing.expectEqual(@as(usize, 3), n);
    try testing.expectEqualStrings("An older line.", rows[0].text);
    try testing.expectEqual(@as(usize, 1), rows[0].age);
    for (rows[0..n]) |row| try testing.expect(font.text_width(row.text, 2) <= max_w);
    try testing.expect(std.mem.startsWith(u8, rows[1].text, "Hero:"));
    try testing.expect(std.mem.endsWith(u8, rows[2].text, "\"Caught.\""));
    try testing.expectEqual(win.log_bottom() - win.log_reserve(), win.log_bottom() - (3 * LOG_ROW + 6));

    // In a narrow window, a newest line too long for every row keeps its start and is cut on
    // the last row; the older lines give way to it.
    var narrow = try DisplayWindow.init_offscreen(std.testing.io, 640, 360);
    defer narrow.deinit();
    narrow.set_cue_banner("An older line.", 0);
    var huge: [250]u8 = undefined;
    for (&huge, 0..) |*ch, i| ch.* = if (i % 9 == 8) ' ' else 'a';
    narrow.set_cue_banner(&huge, 0);
    try testing.expectEqual(LOG_ROWS, narrow.log_rows(&rows));
    for (rows) |row| try testing.expectEqual(@as(usize, 0), row.age);
    try testing.expect(font.text_width(rows[LOG_ROWS - 1].text, 2) > narrow.width - 48);
}

test "P76-02: the menu saves and loads a slot, holds the clock while open, and closes on a load" {
    const testing = std.testing;
    const bytecode_mod = @import("../bytecode.zig");
    // Test handle_save_action with temporary directory
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const base_path = try tmp_dir.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(base_path);

    var sm = try save_mod.SaveManager.init(testing.allocator, testing.io, base_path);
    defer sm.deinit();

    var win = try DisplayWindow.init(std.testing.io, "Menu Test", 1280, 720);
    defer win.deinit();
    win.attach_save_manager(&sm);
    _ = win.open_menu(.main);

    var world = try save_mod.World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = save_mod.SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var chunk = bytecode_mod.BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    _ = try chunk.emit_op(.halt);
    var vm = save_mod.VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();
    var bridge = display_mod.DisplayBridge.init();

    _ = world.step_tick();
    _ = world.step_tick();
    var is_paused = false;

    // Render with the menu open
    var frame = std.mem.zeroes(RenderFrame);
    win.render_frame(&frame, is_paused);

    // Save to Slot 2 via handle_save_action
    try testing.expect(win.handle_save_action(.{ .save_slot = 2 }, &world, &spatial, &vm, &bridge, &is_paused));
    // The menu stays open and says the game was kept.
    try testing.expect(win.menu.open);
    try testing.expectEqualStrings("[Game saved.]", win.menu.status());
    try testing.expect(sm.get_slot_info(2).?.occupied);
    // An empty slot loads nothing, and the menu says why.
    try testing.expect(win.handle_save_action(.{ .load_slot = 1 }, &world, &spatial, &vm, &bridge, &is_paused));
    try testing.expect(win.menu.open and win.menu.status().len > 0);

    // Advance tick to 4, then Load Slot 2 via handle_save_action
    _ = world.step_tick();
    _ = world.step_tick();
    try testing.expectEqual(@as(u64, 4), world.current_tick);

    try testing.expect(win.handle_save_action(.{ .load_slot = 2 }, &world, &spatial, &vm, &bridge, &is_paused));
    try testing.expectEqual(@as(u64, 2), world.current_tick);
    try testing.expect(is_paused and !win.menu.open);

    // D-381: a player has no key to run a paused clock, so a load leaves it running, and the
    // P menu holds the clock only while it is open.
    win.set_dev_hud(false, false);
    try testing.expect(win.handle_save_action(.{ .load_slot = 2 }, &world, &spatial, &vm, &bridge, &is_paused));
    try testing.expect(!is_paused and !win.holds_clock());
    _ = win.open_menu(.main);
    try testing.expect(win.handle_save_action(.toggle_menu, &world, &spatial, &vm, &bridge, &is_paused));
    try testing.expect(win.holds_clock());
    is_paused = true;
    win.menu.close();
    try testing.expect(win.handle_save_action(.toggle_menu, &world, &spatial, &vm, &bridge, &is_paused));
    try testing.expect(!is_paused and !win.holds_clock());
}

test "P21-01: party portrait layout and hit-testing" {
    const testing = std.testing;
    const screen_w: i32 = 1280;
    const party_count: usize = 3;

    // Single party member has no interactive portrait HUD
    try testing.expectEqual(@as(?usize, null), hit_test_party_portrait(1000, 15, 1, screen_w));

    // 3 party members: rects calculated from right margin
    const r0 = get_party_portrait_rect(0, party_count, screen_w);
    const r1 = get_party_portrait_rect(1, party_count, screen_w);
    const r2 = get_party_portrait_rect(2, party_count, screen_w);

    try testing.expect(r0.x < r1.x);
    try testing.expect(r1.x < r2.x);
    try testing.expectEqual(r0.y, r1.y);
    try testing.expectEqual(r0.w, r1.w);
    try testing.expectEqual(r0.h, r1.h);

    // Hit testing inside bounds
    try testing.expectEqual(@as(?usize, 0), hit_test_party_portrait(r0.x + 10, r0.y + 10, party_count, screen_w));
    try testing.expectEqual(@as(?usize, 1), hit_test_party_portrait(r1.x + 10, r1.y + 10, party_count, screen_w));
    try testing.expectEqual(@as(?usize, 2), hit_test_party_portrait(r2.x + 10, r2.y + 10, party_count, screen_w));

    // Hit testing outside bounds
    try testing.expectEqual(@as(?usize, null), hit_test_party_portrait(r0.x - 5, r0.y, party_count, screen_w));
    try testing.expectEqual(@as(?usize, null), hit_test_party_portrait(r0.x, r0.y + 50, party_count, screen_w));
}

test "P22-02: distaff panel geometry, note hit-testing, and reach limits" {
    const testing = std.testing;
    const w = DEFAULT_WIDTH;
    const h = DEFAULT_HEIGHT;
    const panel = get_distaff_panel_rect(w, h);

    // Panel stays on screen and above the verb/inventory row.
    try testing.expect(panel.x >= 0 and panel.x + panel.w <= w);
    try testing.expect(panel.y + panel.h <= h - 78);

    // Buttons stay inside the panel and do not overlap.
    var d: u8 = 0;
    while (d < 7) : (d += 1) {
        const r = get_distaff_note_button_rect(d, panel);
        try testing.expect(r.x >= panel.x and r.x + r.w <= panel.x + panel.w);
        if (d > 0) try testing.expect(r.x >= get_distaff_note_button_rect(d - 1, panel).x + DISTAFF_BUTTON_W);
        const cx = r.x + @divTrunc(r.w, 2);
        const cy = r.y + @divTrunc(r.h, 2);
        try testing.expectEqual(@as(?u8, d), hit_test_distaff_note(cx, cy, w, h, 7));
    }

    // Beyond reach, a note button does not respond.
    const b_rect = get_distaff_note_button_rect(6, panel);
    try testing.expectEqual(@as(?u8, null), hit_test_distaff_note(b_rect.x + 2, b_rect.y + 2, w, h, 3));
    try testing.expectEqual(@as(?u8, null), hit_test_distaff_note(5, 5, w, h, 7));

    // Pitch maps upward; E4 sits on the bottom staff line, and noteheads stay in the panel.
    try testing.expectEqual(distaff_staff_bottom(panel), get_distaff_note_y(2, panel));
    try testing.expect(get_distaff_note_y(6, panel) < get_distaff_note_y(0, panel));
    try testing.expect(get_distaff_note_y(0, panel) + 5 < get_distaff_note_button_rect(0, panel).y);
    try testing.expect(get_distaff_note_y(6, panel) - 5 > panel.y + 14);

    try testing.expectEqual(@as(?u8, 0), distaff_key_to_degree(c.SDLK_c));
    try testing.expectEqual(@as(?u8, 5), distaff_key_to_degree(c.SDLK_a));
    try testing.expectEqual(@as(?u8, 7), distaff_key_to_degree(c.SDLK_8));
    try testing.expectEqual(@as(?u8, 7), distaff_event_to_degree(c.SDLK_c, c.KMOD_LSHIFT));
    try testing.expectEqual(@as(?u8, 0), distaff_event_to_degree(c.SDLK_c, c.KMOD_NONE));
    try testing.expectEqual(@as(?u8, null), distaff_key_to_degree(c.SDLK_h));

    // P69-01: 8-slot adaptive buttons fit inside the same 336 px panel without overlap, and C5 stays inside it.
    var d8: u8 = 0;
    while (d8 < 8) : (d8 += 1) {
        const r = get_distaff_note_button_rect_for(d8, 8, panel);
        try testing.expect(r.x >= panel.x and r.x + r.w <= panel.x + panel.w);
        if (d8 > 0) try testing.expect(r.x >= get_distaff_note_button_rect_for(d8 - 1, 8, panel).x + DISTAFF_BUTTON_W_8);
        const cx = r.x + @divTrunc(r.w, 2);
        const cy = r.y + @divTrunc(r.h, 2);
        try testing.expectEqual(@as(?u8, d8), hit_test_distaff_note_slots(cx, cy, w, h, 8, 8));
        if (d8 == 7) try testing.expectEqual(@as(?u8, null), hit_test_distaff_note_slots(cx, cy, w, h, 7, 8));
    }
    try testing.expect(get_distaff_note_y(7, panel) < get_distaff_note_y(6, panel));
    try testing.expect(get_distaff_note_y(7, panel) - 5 > panel.y + 14);
}

test "P42-06: the distaff reserves the message log's right edge" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(std.testing.io, DEFAULT_WIDTH, DEFAULT_HEIGHT);
    defer win.deinit();

    const panel = get_distaff_panel_rect(win.width, win.height);
    try testing.expectEqual(win.width - 24, win.log_right(false));
    try testing.expectEqual(panel.x - 12, win.log_right(true));
    try testing.expect(win.log_right(true) < win.log_right(false));

    // A line long enough to reach the panel wraps inside the reserved column instead.
    win.set_cue_banner("Maren: \"The brazier catches. Firelight climbs the stairwell while the old iron cools and the tower waits for a draft.\"", 0);
    var rows: [LOG_ROWS]LogRow = undefined;
    const n = win.log_rows_for(&rows, win.log_right(true) - 24);
    try testing.expect(n > 0);
    for (rows[0..n]) |row| try testing.expect(font.text_width(row.text, 2) <= win.log_right(true) - 24);

    var probe = canvas_mod.TextProbe{};
    win.canvas.?.text_probe = &probe;
    defer win.canvas.?.text_probe = null;
    var frame = std.mem.zeroes(RenderFrame);
    frame.distaff = .{ .enabled = true, .reach = 4 };
    win.render_frame(&frame, false);
    const band_top = message_band_top(win.height);
    const band_bottom = win.log_bottom();
    for (probe.draws[0..probe.count]) |draw| {
        if (draw.kind != .chrome) continue;
        if (draw.y < band_top or draw.y >= band_bottom) continue;
        if (draw.x >= panel.x) continue;
        try testing.expect(draw.x + draw.w <= panel.x);
    }
}

test "P32-02a: an offscreen window draws deterministically and hashes what it drew" {
    const testing = std.testing;
    var window = try DisplayWindow.init_offscreen(std.testing.io, 640, 360);
    defer window.deinit();
    try testing.expect(!window.is_headless);

    var frame = std.mem.zeroes(RenderFrame);
    window.render_frame(&frame, true);
    const paused = window.frame_hash().?;
    window.render_frame(&frame, true);
    try testing.expectEqual(paused, window.frame_hash().?);

    // A different frame gives different pixels.
    window.render_frame(&frame, false);
    try testing.expect(window.frame_hash().? != paused);

    // Only an offscreen window has a frame to hash.
    const headless = DisplayWindow{
        .window = null,
        .renderer = null,
        .width = 640,
        .height = 360,
        .is_headless = true,
        .audio_bridge = window.audio_bridge,
        .owned_save_manager = window.owned_save_manager,
        .save_manager = window.save_manager,
    };
    try testing.expectEqual(@as(?u64, null), headless.frame_hash());
}

test "D-125: a logical size letterboxes the frame instead of stretching it" {
    const testing = std.testing;
    // A square window around a 16:9 frame: the software renderer needs no display, and it
    // runs the same logical-size viewport, scale, and copy SDL_RenderPresent shows (D-125).
    const surface = c.SDL_CreateRGBSurfaceWithFormat(0, 800, 800, 32, c.SDL_PIXELFORMAT_RGBA32) orelse
        return error.SurfaceFailed;
    defer c.SDL_FreeSurface(surface);
    const r = c.SDL_CreateSoftwareRenderer(surface) orelse return error.RendererFailed;
    defer c.SDL_DestroyRenderer(r);
    try testing.expectEqual(@as(c_int, 0), c.SDL_RenderSetLogicalSize(r, 1280, 720));

    const pixels = try std.heap.c_allocator.alloc(u8, 1280 * 720 * 4);
    defer std.heap.c_allocator.free(pixels);
    var cv = Canvas.init(pixels, 1280, 720);
    cv.fill_rect(0, 0, 1280, 720, Color{ .r = 255, .g = 0, .b = 0 });
    const t = c.SDL_CreateTexture(r, c.SDL_PIXELFORMAT_RGBA32, c.SDL_TEXTUREACCESS_STREAMING, 1280, 720) orelse
        return error.TextureFailed;
    defer c.SDL_DestroyTexture(t);
    _ = c.SDL_UpdateTexture(t, null, pixels.ptr, 1280 * 4);
    _ = c.SDL_SetRenderDrawColor(r, 0, 0, 0, 255);
    _ = c.SDL_RenderClear(r);
    try testing.expectEqual(@as(c_int, 0), c.SDL_RenderCopy(r, t, null, null));

    // 800x450 of the square is frame and rows 0..174 and 625..799 are bars, so the corners
    // stay black; a stretch would paint all 800 rows and 720 would not fit 800 columns.
    const px: [*]const u8 = @ptrCast(surface[0].pixels);
    const pitch: usize = @intCast(surface[0].pitch);
    const at = struct {
        fn red(p: [*]const u8, stride: usize, x: usize, y: usize) bool {
            const i = y * stride + x * 4;
            return p[i] == 255 and p[i + 1] == 0 and p[i + 2] == 0;
        }
    }.red;
    try testing.expect(!at(px, pitch, 0, 0));
    try testing.expect(!at(px, pitch, 400, 100));
    try testing.expect(at(px, pitch, 400, 400));
    try testing.expect(!at(px, pitch, 400, 700));
}

test "P43-03: a short window shows the logical frame scaled down" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen_scaled(std.testing.io, 2, 2, 4, 4);
    defer win.deinit();
    // The drawing size stays logical, so layout and probes never see the smaller window.
    try testing.expectEqual(@as(i32, 4), win.width);
    try testing.expectEqual(@as(i32, 4), win.height);
    try testing.expectEqual(@as(i32, 2), win.scaled_canvas.?.width);

    const red = Color{ .r = 255, .g = 0, .b = 0 };
    const blue = Color{ .r = 0, .g = 0, .b = 255 };
    win.canvas.?.fill_rect(0, 0, 4, 2, red);
    win.canvas.?.fill_rect(0, 2, 4, 2, blue);
    win.present_scaled();
    const scaled = &win.scaled_canvas.?;
    try testing.expectEqual(@as(u8, 255), scaled.get_pixel(0, 0).r);
    try testing.expectEqual(@as(u8, 255), scaled.get_pixel(1, 0).r);
    try testing.expectEqual(@as(u8, 255), scaled.get_pixel(0, 1).b);
    try testing.expectEqual(@as(u8, 255), scaled.get_pixel(1, 1).b);
    // The hash covers the pixels a viewer sees, not the logical ones.
    try testing.expect(win.frame_hash() != null);
}

const ThemeProbe = struct {
    var props: usize = 0;
    var actors: usize = 0;
    var walkways: usize = 0;

    fn reset() void {
        props = 0;
        actors = 0;
        walkways = 0;
    }
    fn decline_backdrop(_: *Canvas, _: *const RenderFrame) bool {
        return false;
    }
    fn paint_backdrop(w: *Canvas, _: *const RenderFrame) bool {
        w.fill_rect(0, 0, w.width, w.height, Color{ .r = 10, .g = 90, .b = 60 });
        return true;
    }
    fn count_prop(_: *Canvas, _: *const RenderFrame, view: PropView) bool {
        props += 1;
        return view.index == 0; // draws nothing for the first prop, declines the second
    }
    fn count_actor(_: *Canvas, _: *const RenderFrame, _: ActorView) bool {
        actors += 1;
        return false;
    }
    fn count_walkway(_: *Canvas, _: *const RenderFrame, _: Point, _: Point) bool {
        walkways += 1;
        return false;
    }
    fn hide(_: *const RenderFrame) bool {
        return false;
    }
    fn hint(_: *const RenderFrame) ?FooterHint {
        return .{ .text = "[X]: Probe" };
    }
};

test "P32-02b: a theme draws what it claims and the engine draws the rest" {
    const testing = std.testing;
    var window = try DisplayWindow.init_offscreen(std.testing.io, 640, 360);
    defer window.deinit();

    var frame = std.mem.zeroes(RenderFrame);
    frame.hotspot_count = 2;
    frame.hotspots[1].x = 10;
    frame.entity_count = 1;
    frame.waypoint_count = 2;
    frame.waypoints[0].id = 1;
    frame.waypoints[1].id = 2;
    frame.waypoints[1].x = 20;
    frame.edge_count = 1;
    frame.edges[0] = .{ .from = 1, .to = 2 };

    window.render_frame(&frame, true);
    const plain = window.frame_hash().?;

    // A theme that declines everything changes nothing, and is asked about every element.
    ThemeProbe.reset();
    const declining = Theme{
        .backdrop = ThemeProbe.decline_backdrop,
        .actor = ThemeProbe.count_actor,
        .walkway = ThemeProbe.count_walkway,
    };
    window.set_theme(&declining);
    window.render_frame(&frame, true);
    try testing.expectEqual(plain, window.frame_hash().?);
    try testing.expectEqual(@as(usize, 1), ThemeProbe.actors);
    try testing.expectEqual(@as(usize, 1), ThemeProbe.walkways);

    // Each claimed element changes the picture: a backdrop, a prop the theme takes over,
    // hidden walkways, a footer hint.
    const cases = [_]Theme{
        .{ .backdrop = ThemeProbe.paint_backdrop },
        .{ .prop = ThemeProbe.count_prop },
        .{ .shows_walkways = ThemeProbe.hide },
        .{ .footer = ThemeProbe.hint },
    };
    var seen: [cases.len]u64 = undefined;
    for (&cases, 0..) |*theme, i| {
        ThemeProbe.reset();
        window.set_theme(theme);
        window.render_frame(&frame, true);
        seen[i] = window.frame_hash().?;
        try testing.expect(seen[i] != plain);
        for (seen[0..i]) |earlier| try testing.expect(seen[i] != earlier);
        if (theme.prop != null) try testing.expectEqual(@as(usize, 2), ThemeProbe.props);
    }

    // Removing the theme restores the neutral picture.
    window.set_theme(null);
    window.render_frame(&frame, true);
    try testing.expectEqual(plain, window.frame_hash().?);
}

test "P32-02c: a host key binding returns its action before the engine's own key" {
    const testing = std.testing;
    if (c.SDL_InitSubSystem(c.SDL_INIT_EVENTS) != 0) return error.SkipZigTest;
    defer c.SDL_QuitSubSystem(c.SDL_INIT_EVENTS);

    var window = try DisplayWindow.init_offscreen(std.testing.io, 640, 360);
    defer window.deinit();
    const frame = std.mem.zeroes(RenderFrame);

    const Press = struct {
        fn key(w: *DisplayWindow, f: *const RenderFrame, sym: Keycode) UserAction {
            // A poll that returned early leaves SDL's poll sentinel queued, and the next poll
            // would stop at it before reaching this key (the key would arrive a frame later).
            c.SDL_FlushEvents(c.SDL_FIRSTEVENT, c.SDL_LASTEVENT);
            var ev = std.mem.zeroes(c.SDL_Event);
            ev.type = c.SDL_KEYDOWN;
            ev.key.keysym.sym = sym;
            _ = c.SDL_PushEvent(&ev);
            return w.poll_events(f);
        }
    };

    // Without a theme, an unbound letter does nothing and the engine keeps its own keys.
    try testing.expectEqual(UserAction.none, Press.key(&window, &frame, c.SDLK_s));
    // A player's game has no clock keys until F8 shows the developer HUD (D-380).
    window.set_dev_hud(false, false);
    for ([_]c_int{ c.SDLK_SPACE, c.SDLK_n, c.SDLK_r, c.SDLK_LEFT, c.SDLK_RIGHT }) |sym|
        try testing.expectEqual(UserAction.none, Press.key(&window, &frame, sym));
    window.toggle_dev_hud();
    try testing.expectEqual(UserAction.rewind, Press.key(&window, &frame, c.SDLK_r));
    window.set_dev_hud(true, false);
    try testing.expectEqual(UserAction.step_tick, Press.key(&window, &frame, c.SDLK_n));

    const theme = Theme{ .keys = &.{
        .{ .key = c.SDLK_s, .action = 7 },
        .{ .key = c.SDLK_c, .action = 9 },
    } };
    window.set_theme(&theme);
    try testing.expectEqual(UserAction{ .custom = 7 }, Press.key(&window, &frame, c.SDLK_s));
    // The binding wins over the engine's REPL letter; the console stays closed.
    try testing.expectEqual(UserAction{ .custom = 9 }, Press.key(&window, &frame, c.SDLK_c));
    try testing.expect(!window.show_console);
    try testing.expectEqual(UserAction.step_tick, Press.key(&window, &frame, c.SDLK_n));

    // A script's button keys (P50-24, D-221) come after the host's bindings.
    window.set_theme(null);
    window.set_button_keys(&.{ 'P', 0, 'W' });
    try testing.expectEqual(UserAction{ .press_button = 0 }, Press.key(&window, &frame, c.SDLK_p));
    try testing.expectEqual(UserAction{ .press_button = 2 }, Press.key(&window, &frame, c.SDLK_w));
    window.set_theme(&theme);
    try testing.expectEqual(UserAction{ .custom = 7 }, Press.key(&window, &frame, c.SDLK_s));
}

test "P26-03: the command bar takes every key while focused and submits typed lines" {
    const testing = std.testing;
    if (c.SDL_InitSubSystem(c.SDL_INIT_EVENTS) != 0) return error.SkipZigTest;
    defer c.SDL_QuitSubSystem(c.SDL_INIT_EVENTS);

    var window = try DisplayWindow.init_offscreen(std.testing.io, 640, 360);
    defer window.deinit();
    const frame = std.mem.zeroes(RenderFrame);
    const keys = [_]KeyBinding{.{ .key = c.SDLK_t, .action = 7 }};
    const theme = Theme{ .keys = &keys };
    window.set_theme(&theme);

    const Input = struct {
        fn key(w: *DisplayWindow, f: *const RenderFrame, sym: Keycode) UserAction {
            c.SDL_FlushEvents(c.SDL_FIRSTEVENT, c.SDL_LASTEVENT);
            var ev = std.mem.zeroes(c.SDL_Event);
            ev.type = c.SDL_KEYDOWN;
            ev.key.keysym.sym = sym;
            _ = c.SDL_PushEvent(&ev);
            return w.poll_events(f);
        }
        // A synthetic SDL_TEXTINPUT crashes inside the SDL2-on-SDL3 compatibility layer, so text
        // goes straight to the handler the event calls; keys still travel through SDL.
        fn text(w: *DisplayWindow, f: *const RenderFrame, s: []const u8) void {
            _ = f;
            w.command_bar_text(s);
        }
    };

    // Disabled: Enter does nothing special, and bindings work.
    try testing.expectEqual(UserAction{ .custom = 7 }, Input.key(&window, &frame, c.SDLK_t));
    window.enable_command_bar(true);
    try testing.expectEqual(UserAction.none, Input.key(&window, &frame, c.SDLK_RETURN));
    try testing.expect(window.command_bar_focused);

    // Focused: the bound letter and the step key are text, not actions.
    try testing.expectEqual(UserAction.none, Input.key(&window, &frame, c.SDLK_t));
    try testing.expectEqual(UserAction.none, Input.key(&window, &frame, c.SDLK_n));
    Input.text(&window, &frame, "take sl");
    window.command_words.add("slip");
    window.command_words.add("take");
    _ = Input.key(&window, &frame, c.SDLK_TAB);
    try testing.expectEqualStrings("take slip ", window.command_input[0..window.command_len]);
    _ = Input.key(&window, &frame, c.SDLK_BACKSPACE);
    const submitted = Input.key(&window, &frame, c.SDLK_RETURN);
    try testing.expectEqualStrings("take slip", submitted.typed_command.buf[0..submitted.typed_command.len]);
    try testing.expectEqual(@as(usize, 0), window.command_len);

    // History: Up recalls the last line, Down past the end clears it.
    Input.text(&window, &frame, "read log");
    _ = Input.key(&window, &frame, c.SDLK_RETURN);
    _ = Input.key(&window, &frame, c.SDLK_UP);
    try testing.expectEqualStrings("read log", window.command_input[0..window.command_len]);
    _ = Input.key(&window, &frame, c.SDLK_UP);
    try testing.expectEqualStrings("take slip", window.command_input[0..window.command_len]);
    _ = Input.key(&window, &frame, c.SDLK_DOWN);
    _ = Input.key(&window, &frame, c.SDLK_DOWN);
    try testing.expectEqual(@as(usize, 0), window.command_len);

    // Esc leaves the bar; keys act again.
    _ = Input.key(&window, &frame, c.SDLK_ESCAPE);
    try testing.expect(!window.command_bar_focused);
    try testing.expectEqual(UserAction{ .custom = 7 }, Input.key(&window, &frame, c.SDLK_t));
    try testing.expectEqual(UserAction.step_tick, Input.key(&window, &frame, c.SDLK_n));
}

test "D-296: a click on the command bar focuses it instead of walking to the ground beneath" {
    const testing = std.testing;
    if (c.SDL_InitSubSystem(c.SDL_INIT_EVENTS) != 0) return error.SkipZigTest;
    defer c.SDL_QuitSubSystem(c.SDL_INIT_EVENTS);
    var window = try DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer window.deinit();
    // One mark, so a WALK click on open ground walks to it (4d).
    var frame = std.mem.zeroes(RenderFrame);
    frame.waypoint_count = 1;
    frame.waypoints[0].id = 1;
    const Press = struct {
        fn click(w: *DisplayWindow, f: *const RenderFrame, x: i32, y: i32) UserAction {
            c.SDL_FlushEvents(c.SDL_FIRSTEVENT, c.SDL_LASTEVENT);
            var ev = std.mem.zeroes(c.SDL_Event);
            ev.type = c.SDL_MOUSEBUTTONDOWN;
            ev.button.button = c.SDL_BUTTON_LEFT;
            ev.button.x = x;
            ev.button.y = y;
            _ = c.SDL_PushEvent(&ev);
            return w.poll_events(f);
        }
    };
    const bar = get_command_bar_rect(window.width, window.height);
    const x = bar.x + @divTrunc(bar.w, 2);
    const y = bar.y + @divTrunc(bar.h, 2);
    // Ground above the verb bar still walks with the bar on.
    window.enable_command_bar(true);
    try testing.expectEqual(UserAction{ .walk_player = 1 }, Press.click(&window, &frame, x, bar_band_top(window.height) - 20));
    try testing.expect(!window.command_bar_focused);
    try testing.expectEqual(UserAction.none, Press.click(&window, &frame, x, y));
    try testing.expect(window.command_bar_focused);
}

test "D-142: an empty focused command bar lets a number key answer the open choices" {
    const testing = std.testing;
    if (c.SDL_InitSubSystem(c.SDL_INIT_EVENTS) != 0) return error.SkipZigTest;
    defer c.SDL_QuitSubSystem(c.SDL_INIT_EVENTS);
    var window = try DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer window.deinit();
    const frame = std.mem.zeroes(RenderFrame);
    const Input = struct {
        fn key(w: *DisplayWindow, f: *const RenderFrame, sym: Keycode) UserAction {
            c.SDL_FlushEvents(c.SDL_FIRSTEVENT, c.SDL_LASTEVENT);
            var ev = std.mem.zeroes(c.SDL_Event);
            ev.type = c.SDL_KEYDOWN;
            ev.key.keysym.sym = sym;
            _ = c.SDL_PushEvent(&ev);
            return w.poll_events(f);
        }
    };
    window.enable_command_bar(true);
    const choices = [_][]const u8{ "Show the ticket.", "Not yet." };

    // The player typed `talk to pilot` and submitted it: the bar keeps focus, empty.
    window.command_bar_focused = true;
    window.show_dialogue(.none, .{ .x = 0, .y = 0 }, "Pilot", "Crossing tonight?", &choices);
    try testing.expectEqual(UserAction{ .dialogue_choice = 1 }, Input.key(&window, &frame, c.SDLK_2));
    // SDL's text event for the same key is dropped, so the bar stays empty and focused.
    window.command_bar_text_event("2");
    try testing.expectEqual(@as(usize, 0), window.command_len);
    try testing.expect(window.command_bar_focused);
    // The next digit typed with no choice open is text again.
    try testing.expectEqual(UserAction.none, Input.key(&window, &frame, c.SDLK_3));
    window.command_bar_text_event("3");
    try testing.expectEqualStrings("3", window.command_input[0..window.command_len]);

    // With text in the bar a digit is text, even with choices open.
    window.show_dialogue(.none, .{ .x = 0, .y = 0 }, "Pilot", "Crossing tonight?", &choices);
    try testing.expectEqual(UserAction.none, Input.key(&window, &frame, c.SDLK_1));
    window.command_bar_text_event("1");
    try testing.expectEqualStrings("31", window.command_input[0..window.command_len]);
    try testing.expect(window.active_balloon != null);

    // A digit past the last option stays text; the keypad answers like the top row.
    window.command_len = 0;
    try testing.expectEqual(UserAction.none, Input.key(&window, &frame, c.SDLK_7));
    window.command_bar_text_event("7");
    try testing.expectEqualStrings("7", window.command_input[0..window.command_len]);
    window.command_len = 0;
    try testing.expectEqual(UserAction{ .dialogue_choice = 0 }, Input.key(&window, &frame, c.SDLK_KP_1));
    window.command_bar_text_event("1");
    try testing.expectEqual(@as(usize, 0), window.command_len);
}

test "P76-07: an ending is seen before its card, and Continue is the newest save that reads" {
    const testing = std.testing;
    var sm = try save_mod.SaveManager.init(testing.allocator, testing.io, ".zig-cache/tmp");
    defer sm.deinit();
    var win = try DisplayWindow.init(testing.io, "Cards", 1280, 720);
    defer win.deinit();
    win.attach_save_manager(&sm);
    win.menu_host_offers = true;
    win.menu.offers = .{ .slots = menu_mod.SLOTS, .restart = true };
    for ([_]i64{ 4, 9, 7, 9 }, 0..) |time, i| {
        sm.slots[i].occupied = true;
        sm.slots[i].corrupted = false;
        sm.slots[i].metadata.timestamp = time;
    }
    win.sync_menu();
    try testing.expectEqual(@as(?u8, 1), win.menu.newest);
    // A damaged save with no backup is passed over.
    sm.slots[1].corrupted = true;
    sm.slots[1].has_backup = false;
    sm.slots[3].occupied = false;
    win.sync_menu();
    try testing.expectEqual(@as(?u8, 2), win.menu.newest);

    var frame = std.mem.zeroes(RenderFrame);
    const At = struct {
        fn draw(w: *DisplayWindow, f: *RenderFrame, clock: u64) ?menu_mod.Card {
            w.animation_clock = clock;
            w.render_frame(f, false);
            return w.menu.card;
        }
    };
    // Off, an ending is typed. On, it waits out its pause, from the last box read.
    win.menu.over = true;
    _ = At.draw(&win, &frame, 100);
    try testing.expectEqual(@as(?menu_mod.Card, null), At.draw(&win, &frame, 900));
    win.cards = true;
    win.queue_message("Keeper", "The edge was loose.");
    _ = At.draw(&win, &frame, 1000);
    try testing.expectEqual(@as(?menu_mod.Card, null), At.draw(&win, &frame, 2000));
    win.messages.clear();
    try testing.expectEqual(@as(?menu_mod.Card, null), At.draw(&win, &frame, 1999 + DisplayWindow.ENDING_PAUSE));
    try testing.expectEqual(@as(?menu_mod.Card, .ending), At.draw(&win, &frame, 2000 + DisplayWindow.ENDING_PAUSE));
    // A run replaced under the card takes it down.
    win.menu.over = false;
    try testing.expectEqual(@as(?menu_mod.Card, null), At.draw(&win, &frame, 3000));
    try testing.expect(!win.menu.open);
    // The menu's key opens the card at once, and a game with every entry left out has none.
    win.menu.over = true;
    _ = win.open_menu(.main);
    try testing.expectEqual(@as(?menu_mod.Card, .ending), win.menu.card);
    win.menu.close();
    win.menu.offers = .{};
    try testing.expect(!win.ending_card());
}

test "P76-02: the menu's keys, and the State page behind the developer HUD saves nothing" {
    const testing = std.testing;
    if (c.SDL_InitSubSystem(c.SDL_INIT_EVENTS) != 0) return error.SkipZigTest;
    defer c.SDL_QuitSubSystem(c.SDL_INIT_EVENTS);
    var window = try DisplayWindow.init_offscreen(std.testing.io, 640, 360);
    defer window.deinit();
    const frame = std.mem.zeroes(RenderFrame);
    const Press = struct {
        fn key(w: *DisplayWindow, f: *const RenderFrame, sym: Keycode) UserAction {
            c.SDL_FlushEvents(c.SDL_FIRSTEVENT, c.SDL_LASTEVENT);
            var ev = std.mem.zeroes(c.SDL_Event);
            ev.type = c.SDL_KEYDOWN;
            ev.key.keysym.sym = sym;
            _ = c.SDL_PushEvent(&ev);
            return w.poll_events(f);
        }
    };
    // A player's menu has no State row; the developer's does.
    window.set_dev_hud(false, false);
    try testing.expectEqual(UserAction.toggle_menu, Press.key(&window, &frame, c.SDLK_p));
    try testing.expect(window.menu.open and !window.menu.shows(.state));
    try testing.expectEqual(UserAction.toggle_menu, Press.key(&window, &frame, c.SDLK_p));
    try testing.expect(!window.menu.open);
    window.set_dev_hud(true, true);
    _ = Press.key(&window, &frame, c.SDLK_p);
    try testing.expect(window.menu.shows(.state));
    // Up from Resume wraps to Quit, and State is the row above it.
    _ = Press.key(&window, &frame, c.SDLK_UP);
    _ = Press.key(&window, &frame, c.SDLK_UP);
    try testing.expectEqual(UserAction.none, Press.key(&window, &frame, c.SDLK_RETURN));
    try testing.expectEqual(menu_mod.Page.state, window.menu.page);
    try testing.expectEqual(UserAction.none, Press.key(&window, &frame, c.SDLK_RETURN));
    try testing.expectEqual(UserAction.none, Press.key(&window, &frame, c.SDLK_3));
    try testing.expectEqual(UserAction.none, Press.key(&window, &frame, c.SDLK_SPACE));
    try testing.expectEqual(menu_mod.Page.state, window.menu.page);
    try testing.expectEqual(UserAction.toggle_menu, Press.key(&window, &frame, c.SDLK_ESCAPE));
    try testing.expect(!window.menu.open);
    // F2 opens the slots, and a number saves to an empty one.
    try testing.expectEqual(UserAction.toggle_menu, Press.key(&window, &frame, c.SDLK_F2));
    try testing.expectEqual(menu_mod.Page.save, window.menu.page);
    try testing.expectEqual(UserAction{ .save_slot = 3 }, Press.key(&window, &frame, c.SDLK_4));
}

test "P48-10: the State page shows the story's facts, and E shows the engine's bookkeeping too" {
    const testing = std.testing;
    var window = try DisplayWindow.init_offscreen(std.testing.io, 640, 360);
    defer window.deinit();
    const make = struct {
        fn fact(subject_name: []const u8, relation: []const u8) display_mod.RenderDebugFact {
            var f = std.mem.zeroes(display_mod.RenderDebugFact);
            @memcpy(f.subject_name[0..subject_name.len], subject_name);
            f.subject_len = @intCast(subject_name.len);
            @memcpy(f.relation_name[0..relation.len], relation);
            f.relation_len = @intCast(relation.len);
            f.subject = display_mod.EntityId.from_int(5);
            return f;
        }
    };
    var frame = std.mem.zeroes(RenderFrame);
    const facts = [_]display_mod.RenderDebugFact{ make.fact("Ines", "Carries"), make.fact("Ines", "Knows"), make.fact("Ines", "#DialogueOpen") };
    @memcpy(frame.debug_facts[0..facts.len], &facts);
    frame.debug_fact_count = facts.len;
    try testing.expectEqual(@as(usize, 2), window.shown_facts(&frame).len);
    try testing.expect(window.inspector_key(&frame, key('e')));
    try testing.expectEqual(@as(usize, 3), window.shown_facts(&frame).len);
    try testing.expect(window.inspector_key(&frame, key('e')));
    try testing.expectEqual(@as(usize, 2), window.shown_facts(&frame).len);
}

test "P27-03: State page keys select, recentre, go back, reset, filter, and click without saving" {
    const testing = std.testing;
    if (c.SDL_InitSubSystem(c.SDL_INIT_EVENTS) != 0) return error.SkipZigTest;
    defer c.SDL_QuitSubSystem(c.SDL_INIT_EVENTS);
    var window = try DisplayWindow.init_offscreen(std.testing.io, 640, 360);
    defer window.deinit();
    const Fact = struct {
        fn make(subject: u32, subject_name: []const u8, relation: []const u8, object: u32, object_name: []const u8) display_mod.RenderDebugFact {
            var f = std.mem.zeroes(display_mod.RenderDebugFact);
            @memcpy(f.subject_name[0..subject_name.len], subject_name);
            f.subject_len = @intCast(subject_name.len);
            @memcpy(f.relation_name[0..relation.len], relation);
            f.relation_len = @intCast(relation.len);
            @memcpy(f.object_name[0..object_name.len], object_name);
            f.object_len = @intCast(object_name.len);
            f.subject = display_mod.EntityId.from_int(subject);
            f.object_raw = object;
            f.object_is_entity = true;
            return f;
        }
    };
    var frame = std.mem.zeroes(RenderFrame);
    const facts = [_]display_mod.RenderDebugFact{
        Fact.make(5, "Ines", "Carries", 9, "Slip"),
        Fact.make(5, "Ines", "Believes", 12, "PellAlibi"),
        Fact.make(8, "Halloran", "Warned", 5, "Ines"),
        Fact.make(9, "Slip", "LyingIn", 11, "Archive"),
    };
    @memcpy(frame.debug_facts[0..facts.len], &facts);
    frame.debug_fact_count = facts.len;
    const Press = struct {
        fn key(w: *DisplayWindow, f: *const RenderFrame, sym: Keycode) UserAction {
            c.SDL_FlushEvents(c.SDL_FIRSTEVENT, c.SDL_LASTEVENT);
            var ev = std.mem.zeroes(c.SDL_Event);
            ev.type = c.SDL_KEYDOWN;
            ev.key.keysym.sym = sym;
            _ = c.SDL_PushEvent(&ev);
            return w.poll_events(f);
        }
        fn click(w: *DisplayWindow, f: *const RenderFrame, x: i32, y: i32) UserAction {
            c.SDL_FlushEvents(c.SDL_FIRSTEVENT, c.SDL_LASTEVENT);
            var ev = std.mem.zeroes(c.SDL_Event);
            ev.type = c.SDL_MOUSEBUTTONDOWN;
            ev.button.button = c.SDL_BUTTON_LEFT;
            ev.button.x = x;
            ev.button.y = y;
            _ = c.SDL_PushEvent(&ev);
            return w.poll_events(f);
        }
    };
    window.menu.show(.state);
    const id = display_mod.EntityId.from_int;

    // Ines (5) is the default centre; her ring is Halloran (8), Slip (9), PellAlibi (12).
    try testing.expectEqual(UserAction.none, Press.key(&window, &frame, c.SDLK_RIGHT));
    try testing.expectEqual(@as(usize, 1), window.inspector_selected);
    _ = Press.key(&window, &frame, c.SDLK_LEFT);
    _ = Press.key(&window, &frame, c.SDLK_LEFT);
    try testing.expectEqual(@as(usize, 2), window.inspector_selected);
    _ = Press.key(&window, &frame, c.SDLK_RIGHT);
    _ = Press.key(&window, &frame, c.SDLK_RIGHT);
    // Enter centres on Slip and remembers Ines; Slip's ring is Ines (5), Archive (11).
    try testing.expectEqual(UserAction.none, Press.key(&window, &frame, c.SDLK_RETURN));
    try testing.expectEqual(@as(?display_mod.EntityId, id(9)), window.inspector_focus);
    try testing.expectEqual(@as(usize, 1), window.inspector_history_len);
    try testing.expectEqual(@as(usize, 0), window.inspector_selected);
    _ = Press.key(&window, &frame, c.SDLK_BACKSPACE);
    try testing.expectEqual(@as(?display_mod.EntityId, id(5)), window.inspector_focus);
    try testing.expectEqual(@as(usize, 0), window.inspector_history_len);
    // Backspace with no history and Home both leave the default centre.
    _ = Press.key(&window, &frame, c.SDLK_BACKSPACE);
    try testing.expectEqual(@as(?display_mod.EntityId, id(5)), window.inspector_focus);
    _ = Press.key(&window, &frame, c.SDLK_HOME);
    try testing.expectEqual(@as(?display_mod.EntityId, null), window.inspector_focus);

    // F cycles the filter: beliefs leave Ines one neighbour, so Right stays on it.
    _ = Press.key(&window, &frame, c.SDLK_f);
    try testing.expectEqual(state_graph.Filter.Kind.beliefs, window.inspector_filter.kind);
    _ = Press.key(&window, &frame, c.SDLK_RIGHT);
    try testing.expectEqual(@as(usize, 0), window.inspector_selected);
    _ = Press.key(&window, &frame, c.SDLK_f);
    try testing.expectEqualStrings("Believes", window.inspector_filter.relation());
    for (0..4) |_| _ = Press.key(&window, &frame, c.SDLK_f);
    try testing.expectEqual(state_graph.Filter.Kind.all, window.inspector_filter.kind);

    // A click on a ring node recentres; the drawer stays open and nothing saves or loads.
    const layout = window.inspector_layout(&frame).?;
    const halloran = layout.ring[0];
    try testing.expectEqual(id(8), halloran.entity);
    try testing.expectEqual(UserAction.none, Press.click(&window, &frame, halloran.x, halloran.y));
    try testing.expectEqual(@as(?display_mod.EntityId, id(8)), window.inspector_focus);
    try testing.expect(window.menu.open);

    // A focus the frame no longer mentions falls back to the default and drops the history.
    frame.debug_fact_count = 1;
    try testing.expectEqual(UserAction.none, Press.key(&window, &frame, c.SDLK_RIGHT));
    try testing.expectEqual(@as(?display_mod.EntityId, null), window.inspector_focus);
    try testing.expectEqual(@as(usize, 0), window.inspector_history_len);
    try testing.expectEqual(UserAction.toggle_menu, Press.key(&window, &frame, c.SDLK_ESCAPE));
}

test "D-080: click-through messages hide the choices until each is dismissed" {
    const testing = std.testing;
    if (c.SDL_InitSubSystem(c.SDL_INIT_EVENTS) != 0) return error.SkipZigTest;
    defer c.SDL_QuitSubSystem(c.SDL_INIT_EVENTS);
    var window = try DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer window.deinit();
    const frame = std.mem.zeroes(RenderFrame);
    const Input = struct {
        fn key(w: *DisplayWindow, f: *const RenderFrame, sym: Keycode) UserAction {
            c.SDL_FlushEvents(c.SDL_FIRSTEVENT, c.SDL_LASTEVENT);
            var ev = std.mem.zeroes(c.SDL_Event);
            ev.type = c.SDL_KEYDOWN;
            ev.key.keysym.sym = sym;
            _ = c.SDL_PushEvent(&ev);
            return w.poll_events(f);
        }
        fn click(w: *DisplayWindow, f: *const RenderFrame, x: i32, y: i32) UserAction {
            c.SDL_FlushEvents(c.SDL_FIRSTEVENT, c.SDL_LASTEVENT);
            var ev = std.mem.zeroes(c.SDL_Event);
            ev.type = c.SDL_MOUSEBUTTONDOWN;
            ev.button.button = c.SDL_BUTTON_LEFT;
            ev.button.x = x;
            ev.button.y = y;
            _ = c.SDL_PushEvent(&ev);
            return w.poll_events(f);
        }
    };

    const choices = [_][]const u8{ "First answer", "Second answer" };
    window.show_dialogue(.none, .{ .x = 0, .y = 0 }, "HarbourWarden", "A question?", &choices);
    window.queue_message("HarbourWarden", "A line said aloud.");
    window.queue_message("", "Their point.");
    try testing.expect(window.has_messages());
    try testing.expectEqualStrings("Harbour Warden", window.messages.front().?.speaker());

    // Number keys cannot answer the hidden choices; Enter dismisses one message.
    try testing.expectEqual(UserAction.none, Input.key(&window, &frame, c.SDLK_1));
    try testing.expectEqual(UserAction.none, Input.key(&window, &frame, c.SDLK_RETURN));
    try testing.expectEqualStrings("Their point.", window.messages.front().?.text());

    // A click on the first choice's place dismisses the last message instead of answering.
    const panel = window.dialogue_panel_for(&window.active_balloon.?);
    const choice_y = panel.rect.y + panel.layout.choice_top[0] + 4;
    try testing.expectEqual(UserAction.none, Input.click(&window, &frame, panel.rect.x + 80, choice_y));
    try testing.expect(!window.has_messages());

    // With every message read, the choices answer again.
    try testing.expectEqual(UserAction{ .dialogue_choice = 0 }, Input.click(&window, &frame, panel.rect.x + 80, choice_y));
}

test "D-091: bar text fits its bar: footers wrap at a separator, long text ends in an ellipsis" {
    const testing = std.testing;
    const hint = "[S]: Spit! | [C]: Conch | [D]: Treacle Cider | [P]: Pegs | [-]/[+]: Speed | [Space]: Pause | [< / >]: Scrub";
    const split = footer_split(hint).?;
    try testing.expectEqualStrings(" | ", hint[split .. split + 3]);
    // Both halves fit a 1280-pixel window's footer at scale 2.
    try testing.expect(font.text_width(hint[0..split], 2) <= 1240);
    try testing.expect(font.text_width(hint[split + 3 ..], 2) <= 1240);
    try testing.expectEqual(@as(?usize, null), footer_split("no separators here"));

    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings("short", fit_with_ellipsis("short", 600, 1, &buf));
    const cut = fit_with_ellipsis("TIMELINE [Tick 12/34] (Click or [< / >] to Scrub)", 60, 1, &buf);
    try testing.expectEqualStrings("TIMELIN...", cut);
    try testing.expect(font.text_width(cut, 1) <= 60);
}

test "P48-21: ellipsis fitting and inventory layout slice by characters and preserve valid UTF-8" {
    const testing = std.testing;
    var buf: [64]u8 = undefined;
    const epee = "\xc3\x89p\xc3\xa9e d'or"; // 9 chars, 11 bytes
    try testing.expectEqualStrings(epee, fit_with_ellipsis(epee, 9 * font.char_width(1), 1, &buf));
    const cafe = "Caf\xc3\xa9 de l'\xc5\x92il"; // 14 chars, 17 bytes
    const cut = fit_with_ellipsis(cafe, 7 * font.char_width(1), 1, &buf);
    try testing.expect(std.unicode.utf8ValidateSlice(cut));
    try testing.expectEqualStrings("Caf\xc3\xa9...", cut);
    try testing.expect(font.text_width(cut, 1) <= 7 * font.char_width(1));

    var items: [8]RenderInventoryItem = undefined;
    var slots: [8]InventorySlot = undefined;
    const long_accented = "\xc3\x89p\xc3\xa9e c\xc3\xa9l\xc3\xa8ste dor\xc3\xa9e"; // 19 chars, 23 bytes
    for (0..8) |i| {
        items[i] = std.mem.zeroes(RenderInventoryItem);
        @memcpy(items[i].name[0..long_accented.len], long_accented);
        items[i].name_len = long_accented.len;
    }
    const laid = inventory_layout(640, &items, &slots);
    try testing.expectEqual(@as(usize, 8), laid.len);
    for (laid) |slot| {
        try testing.expect(std.unicode.utf8ValidateSlice(slot.label));
    }
}

test "D-092: an action waits until the player walks to its target, and is never lost" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer win.deinit();

    var frame = std.mem.zeroes(RenderFrame);
    const player = EntityId.from_int(7);
    frame.player = player;
    frame.entity_count = 1;
    frame.entities[0] = .{ .entity = player, .name = undefined, .name_len = 0, .x = 0, .y = 0, .current_wp = 1, .is_moving = false };
    const talk: UserAction = .{ .interact_actor = .{ .verb = .talk_to, .actor_index = 0 } };

    // Already at the mark: the action goes at once.
    try testing.expectEqual(talk, win.approach_then(&frame, talk, 1, "Clerk"));
    try testing.expect(win.approach == null);

    // Elsewhere: the window walks the player and holds the action until it arrives.
    try testing.expectEqual(UserAction{ .walk_player = 2 }, win.approach_then(&frame, talk, 2, "Clerk"));
    try testing.expectEqual(UserAction.none, win.poll_events(&frame));
    frame.entities[0].is_moving = true;
    frame.tick = 5;
    try testing.expectEqual(UserAction.none, win.poll_events(&frame));
    frame.entities[0].is_moving = false;
    frame.entities[0].current_wp = 2;
    try testing.expectEqual(talk, win.poll_events(&frame));
    try testing.expect(win.approach == null);

    // A walk that stops somewhere else drops the action.
    frame.entities[0].current_wp = 1;
    _ = win.approach_then(&frame, talk, 2, "Clerk");
    _ = win.poll_events(&frame);
    frame.entities[0].is_moving = true;
    _ = win.poll_events(&frame);
    frame.entities[0].is_moving = false;
    frame.entities[0].current_wp = 3;
    try testing.expectEqual(UserAction.none, win.poll_events(&frame));
    try testing.expect(win.approach == null);

    // A host that never walks the player still gets the action, after the grace ticks.
    frame.entities[0].current_wp = 1;
    frame.tick = 10;
    _ = win.approach_then(&frame, talk, 2, "Clerk");
    _ = win.poll_events(&frame);
    try testing.expect(win.approach != null);
    frame.tick = 10 + APPROACH_GRACE_TICKS;
    try testing.expectEqual(talk, win.poll_events(&frame));

    // No player on stage: act at once.
    frame.player = null;
    try testing.expectEqual(talk, win.approach_then(&frame, talk, 2, "Clerk"));
}

test "D-093: a mark says 'Walk to' only when a click would walk, and a reached target clears" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer win.deinit();
    win.hovered_wp = 6;
    win.hovered_actor = 0;
    win.active_verb = .pick_up;
    try testing.expect(!win.mark_hover_walks());
    win.active_verb = .walk;
    try testing.expect(win.mark_hover_walks());
    win.active_verb = .use_with;
    win.hovered_actor = null;
    try testing.expect(win.mark_hover_walks());

    var frame = std.mem.zeroes(RenderFrame);
    const player = EntityId.from_int(3);
    frame.player = player;
    frame.entity_count = 1;
    frame.entities[0] = .{ .entity = player, .name = undefined, .name_len = 0, .x = 0, .y = 0, .current_wp = 6, .is_moving = true };
    win.target_wp = 6;
    win.render_frame(&frame, false);
    try testing.expectEqual(@as(?WaypointId, 6), win.target_wp);
    frame.entities[0].is_moving = false;
    win.render_frame(&frame, false);
    try testing.expectEqual(@as(?WaypointId, null), win.target_wp);
    // The highlight follows the click order: with TAKE a person beats the mark under it,
    // with WALK the mark wins.
    win.hovered_wp = 6;
    win.hovered_hotspot = 1;
    win.hovered_actor = 0;
    win.active_verb = .pick_up;
    try testing.expectEqual(HoverKind.person, win.hover_target());
    win.active_verb = .walk;
    try testing.expectEqual(HoverKind.mark, win.hover_target());
    win.hovered_wp = null;
    try testing.expectEqual(HoverKind.prop, win.hover_target());
    win.active_verb = .use_with;
    win.hovered_actor = null;
    try testing.expectEqual(HoverKind.prop, win.hover_target());
    try testing.expectEqualStrings("Cargo Hold", words("CargoHold"));
    try testing.expectEqualStrings("Berth 12", words("Berth12"));
    try testing.expectEqualStrings("Tide Clock", words("TideClock"));
}

test "the item tray fits the window: a full tray shrinks its labels and every box stays clickable" {
    const testing = std.testing;
    var inv: [8]RenderInventoryItem = undefined;
    const names = [_][]const u8{ "SignalLamp", "LedgerPages", "CopperWire", "OilCan", "BrassKey", "RopeCoil", "TideChart", "SpareLantern" };
    for (names, 0..) |n, i| {
        inv[i] = std.mem.zeroes(RenderInventoryItem);
        @memcpy(inv[i].name[0..n.len], n);
        inv[i].name_len = @intCast(n.len);
    }
    var slots: [8]InventorySlot = undefined;
    const laid = inventory_layout(1280, &inv, &slots);
    try testing.expectEqual(@as(usize, 8), laid.len);
    try testing.expectEqual(@as(i32, 1), laid[0].scale);
    const last = laid[7];
    try testing.expect(last.x + last.w <= 1280);
    for (laid, 0..) |slot, i| {
        try testing.expectEqual(@as(?usize, i), hit_test_inventory_item(slot.x + 2, 720 - 70, 1280, 720, &inv));
    }
    // A short tray keeps the full-size labels.
    const two = inventory_layout(1280, inv[0..2], &slots);
    try testing.expectEqual(@as(i32, 2), two[0].scale);
    try testing.expectEqualStrings("Signal Lamp", two[0].label);
}

test "D-097: the window's key type is SDL's, so bindings need no SDL to declare" {
    try std.testing.expect(Keycode == c.SDL_Keycode);
    try std.testing.expectEqual(@as(Keycode, c.SDLK_a), key('a'));
    try std.testing.expectEqual(@as(Keycode, c.SDLK_z), key('z'));
    try std.testing.expectEqual(@as(Keycode, c.SDLK_1), key('1'));
    try std.testing.expectEqual(@as(Keycode, c.SDLK_RIGHT), Keys.right);
    try std.testing.expectEqual(@as(Keycode, c.SDLK_LEFT), Keys.left);
    try std.testing.expectEqual(@as(Keycode, c.SDLK_HOME), Keys.home);
    try std.testing.expectEqual(@as(Keycode, c.SDLK_RETURN), Keys.enter);
    try std.testing.expectEqual(@as(Keycode, c.SDLK_KP_ENTER), Keys.kp_enter);
    try std.testing.expectEqual(@as(Keycode, c.SDLK_BACKSPACE), Keys.backspace);
    try std.testing.expectEqual(@as(Keycode, c.SDLK_TAB), Keys.tab);
    try std.testing.expectEqual(@as(Keycode, c.SDLK_ESCAPE), Keys.escape);
    try std.testing.expectEqual(@as(Keycode, c.SDLK_UP), Keys.up);
    try std.testing.expectEqual(@as(Keycode, c.SDLK_DOWN), Keys.down);
}

test "P48-11: a Looks fact picks what a thing shows, and a part is drawn above and clicked as its host" {
    const ink = image_mod.Pixel{ .r = 9, .g = 9, .b = 9, .a = 255 };
    var px: [12 * 24]image_mod.Pixel = @splat(ink);
    const body = image_mod.Image{ .name = "Body", .width = 12, .height = 24, .frame_width = 12, .frame_height = 12, .pixels = &px };
    var head_px: [4 * 4]image_mod.Pixel = @splat(ink);
    const head = image_mod.Image{ .name = "Head", .width = 4, .height = 4, .frame_width = 4, .frame_height = 4, .pixels = &head_px };
    const person = EntityId.from_int(7);
    const hat = EntityId.from_int(9);
    const idle_one = [_]image_mod.Step{.{ .frame = 1, .duration = 6 }};
    const art = image_mod.Art{
        .images = &.{ body, head },
        .sprites = &.{ .{ .entity = person, .image = 0 }, .{ .entity = hat, .image = 1 } },
        .looks = &.{.{ .name = "BodyLit", .image = 0, .animations = .{ &idle_one, &.{}, &.{}, &.{}, &.{} } ++ @as([image_mod.ANIM_COUNT - 5][]const image_mod.Step, @splat(&.{})) }},
        .parts = &.{.{ .entity = hat, .host = person, .dx = 0, .dy = -12 }},
    };
    try art.validate();
    var frame = std.mem.zeroes(RenderFrame);
    // No fact: the sprite, idling on frame 0. A Looks fact: the look, idling on frame 1.
    try std.testing.expectEqual(@as(u16, 0), shown_for(&art, &frame, person).?.frame_at(.idle, 0));
    frame.looks[0] = .{ .entity = person };
    @memcpy(frame.looks[0].name[0..7], "BodyLit");
    frame.looks[0].len = 7;
    frame.look_count = 1;
    try std.testing.expectEqual(@as(u16, 1), shown_for(&art, &frame, person).?.frame_at(.idle, 0));

    // The hat hangs 12 art pixels above the body's bottom centre, above the body's frame, and a
    // click on it reaches the person.
    var entity = RenderEntity{ .entity = person, .name = undefined, .name_len = 0, .x = 10, .y = 4, .current_wp = 1, .is_moving = false };
    const feet = world_to_screen(10, 4, 1280, 720);
    const box = part_box(&art, art.parts[0], 1, feet);
    try std.testing.expectEqual(feet.y - 48 - 16, box.y);
    try std.testing.expectEqual(@as(?usize, 0), hit_test_actor(feet.x, box.y + 4, (&entity)[0..1], 1280, 720, &art));
    try std.testing.expectEqual(@as(?usize, null), hit_test_actor(feet.x, box.y + 4, (&entity)[0..1], 1280, 720, &image_mod.Art{ .images = &.{ body, head }, .sprites = art.sprites }));

    // A part that is also on stage is never hit on its own spot; clicks there pass it by.
    const both = [_]RenderEntity{ .{ .entity = hat, .name = undefined, .name_len = 0, .x = 30, .y = 4, .current_wp = 1, .is_moving = false }, entity };
    const hat_feet = get_entity_screen_pos(0, &both, 1280, 720);
    try std.testing.expect(is_part(&art, hat));
    try std.testing.expectEqual(@as(?usize, null), hit_test_actor(hat_feet.x, hat_feet.y, &both, 1280, 720, &art));
}

test "P46-05: a sprite is clicked anywhere in its frame, and an area anywhere in its rectangle" {
    const ink = image_mod.Pixel{ .r = 9, .g = 9, .b = 9, .a = 255 };
    var px: [12 * 24]image_mod.Pixel = @splat(ink);
    const sheet = image_mod.Image{ .name = "Keeper", .width = 12, .height = 24, .frame_width = 12, .frame_height = 24, .pixels = &px };
    const person = EntityId.from_int(7);
    const door = EntityId.from_int(8);
    const art = image_mod.Art{
        .images = &.{sheet},
        .sprites = &.{.{ .entity = person, .image = 0 }},
        .areas = &.{.{ .entity = door, .x = 96, .y = 62, .w = 24, .h = 42 }},
    };
    var entity = RenderEntity{ .entity = person, .name = undefined, .name_len = 0, .x = 10, .y = 4, .current_wp = 1, .is_moving = false };
    const feet = world_to_screen(10, 4, 1280, 720);
    // The head, 90 pixels above the feet, hits the sprite; without art only the feet do.
    try std.testing.expectEqual(@as(?usize, 0), hit_test_actor(feet.x, feet.y - 90, (&entity)[0..1], 1280, 720, &art));
    try std.testing.expectEqual(@as(?usize, null), hit_test_actor(feet.x, feet.y - 90, (&entity)[0..1], 1280, 720, null));
    try std.testing.expectEqual(@as(?usize, null), hit_test_actor(feet.x + 30, feet.y - 50, (&entity)[0..1], 1280, 720, &art));
    try std.testing.expectEqual(@as(?usize, 0), hit_test_actor(feet.x, feet.y, (&entity)[0..1], 1280, 720, &art));
    var hs = RenderHotspot{ .entity = door, .room = .none, .x = 40, .y = 4, .radius = 6, .name = undefined, .name_len = 0, .examine_text = undefined, .examine_len = 0 };
    // The door's area is art (96..120, 62..104), screen (384..480, 248..416), whatever its spot.
    try std.testing.expectEqual(@as(?usize, 0), hit_test_hotspot(400, 260, (&hs)[0..1], 1280, 720, &art));
    try std.testing.expectEqual(@as(?usize, 0), hit_test_hotspot(479, 415, (&hs)[0..1], 1280, 720, &art));
    try std.testing.expectEqual(@as(?usize, null), hit_test_hotspot(480, 300, (&hs)[0..1], 1280, 720, &art));
    // A walk to the door aims for its area's foot.
    try std.testing.expectEqual(Point{ .x = 432, .y = 416 }, prop_anchor(&art, hs, 1280, 720));
}

test "P48-25: prop band probe, Look-only hit testing, area-only parts, and E toggle reset" {
    const ink = image_mod.Pixel{ .r = 9, .g = 9, .b = 9, .a = 255 };
    var look_px: [6 * 8]image_mod.Pixel = @splat(ink);
    const look_sheet = image_mod.Image{ .name = "TallLook", .width = 6, .height = 8, .frame_width = 6, .frame_height = 8, .pixels = &look_px };
    var part_px: [4 * 4]image_mod.Pixel = @splat(ink);
    const part_sheet = image_mod.Image{ .name = "FlamePart", .width = 4, .height = 4, .frame_width = 4, .frame_height = 4, .pixels = &part_px };

    const person = EntityId.from_int(10);
    const door = EntityId.from_int(11);
    const brazier = EntityId.from_int(12);
    const spark = EntityId.from_int(13);

    const art = image_mod.Art{
        .images = &.{ look_sheet, part_sheet },
        .looks = &.{
            .{ .name = "Tall", .image = 0 },
            .{ .name = "Flame", .image = 1 },
        },
        .parts = &.{.{ .entity = spark, .host = door, .dx = 0, .dy = -10 }},
        .areas = &.{.{ .entity = door, .x = 40, .y = 20, .w = 20, .h = 20 }},
    };

    var frame = std.mem.zeroes(RenderFrame);
    frame.looks[0] = .{ .entity = person, .len = 4 };
    @memcpy(frame.looks[0].name[0..4], "Tall");
    frame.looks[1] = .{ .entity = spark, .len = 5 };
    @memcpy(frame.looks[1].name[0..5], "Flame");
    frame.look_count = 2;

    frame.entities[0] = .{ .entity = person, .name = undefined, .name_len = 0, .x = 10, .y = 5, .current_wp = 1, .is_moving = false };
    frame.entity_count = 1;
    frame.hotspots[0] = .{ .entity = brazier, .room = .none, .x = 20, .y = 5, .radius = 4, .name = undefined, .name_len = 0, .examine_text = undefined, .examine_len = 0 };
    frame.hotspots[1] = .{ .entity = door, .room = .none, .x = 30, .y = 5, .radius = 4, .name = undefined, .name_len = 0, .examine_text = undefined, .examine_len = 0 };
    frame.hotspot_count = 2;
    @memcpy(frame.hotspots[0].name[0..7], "Brazier");
    frame.hotspots[0].name_len = 7;
    @memcpy(frame.hotspots[1].name[0..4], "Door");
    frame.hotspots[1].name_len = 4;

    // 1. Look-only person (no Sprite entry) is hit at top of TallLook frame (y - 28 px), and
    //    Look-only part on an area-only prop is hit above the area rect.
    const feet = world_to_screen(10, 5, 1280, 720);
    try std.testing.expectEqual(@as(?usize, 0), hit_test_actor_in(feet.x, feet.y - 28, &frame, 1280, 720, &art));
    const dbox = area_rect(art.areas[0]);
    try std.testing.expectEqual(@as(?usize, 1), hit_test_hotspot_in(dbox.x + @divTrunc(dbox.w, 2), dbox.y + dbox.h - 48, &frame, 1280, 720, &art));

    // 2. Second hotspot (idx == 1) still probes as `.prop` when rendered.
    var saves = save_mod.SaveManager{ .allocator = std.testing.allocator, .io = std.Io.failing, .save_dir = "", .slots = undefined, .session_start_ms = 0, .accumulated_playtime_secs = 0 };
    for (0..save_mod.MAX_SLOTS + 1) |i| saves.slots[i] = .{ .slot_id = @intCast(i) };
    var audio_bridge = @import("../audio.zig").AudioBridge{};
    const pixels = try std.testing.allocator.alloc(u8, 1280 * 720 * 4);
    defer std.testing.allocator.free(pixels);
    var win = DisplayWindow.init_canvas(pixels, 1280, 720, &audio_bridge, &saves);
    win.set_art(&art);
    var probe = canvas_mod.RectProbe{};
    win.canvas.?.rect_probe = &probe;
    win.render_frame(&frame, false);
    var saw_brazier_prop = false;
    var saw_door_prop = false;
    for (probe.draws[0..probe.count]) |row| {
        if (row.kind == .prop and std.mem.eql(u8, row.get_name(), "Brazier")) saw_brazier_prop = true;
        if (row.kind == .prop and std.mem.eql(u8, row.get_name(), "Door")) saw_door_prop = true;
    }
    try std.testing.expect(saw_brazier_prop);
    try std.testing.expect(saw_door_prop);

    // 3. Pressing 'e' clears inspector_filter and inspector_history_len.
    win.inspector_history_len = 2;
    win.inspector_selected = 3;
    win.inspector_filter = .{ .kind = .beliefs };
    try std.testing.expect(win.inspector_key(&frame, key('e')));
    try std.testing.expectEqual(@as(usize, 0), win.inspector_history_len);
    try std.testing.expectEqual(@as(usize, 0), win.inspector_selected);
    try std.testing.expectEqual(state_graph.Filter.Kind.all, win.inspector_filter.kind);
}

test "P76-03: the desktop keeps the player's sound between visits, and its music plays while it is set" {
    const testing = std.testing;
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const base_path = try tmp_dir.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(base_path);
    var sm = try save_mod.SaveManager.init(testing.allocator, testing.io, base_path);
    defer sm.deinit();
    const frame = std.mem.zeroes(RenderFrame);
    const music = [_]audio_mod.Music{.{ .name = "Quay", .pattern = std.mem.zeroes(audio_mod.BgmPattern) }};
    const st = audio_mod.Soundtrack{ .tracks = &music };
    {
        var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
        defer win.deinit();
        win.attach_save_manager(&sm);
        win.audio_bridge.audio_enabled = true;
        win.audio_bridge.set_soundtrack(&st);
        const Do = struct {
            fn keys(w: *DisplayWindow, f: *const RenderFrame, codes: []const Keycode) !void {
                for (codes) |code| try testing.expectEqual(UserAction.none, w.desktop_menu(w.menu_key(f, code)));
            }
        };
        _ = win.open_menu(.main);
        win.render_frame(&frame, false);
        try testing.expect(win.audio_bridge.music_held and !win.audio_bridge.music_preview);
        // Resume, Save, Load, Sound.
        try Do.keys(&win, &frame, &.{ Keys.down, Keys.down, Keys.down, Keys.enter });
        try testing.expectEqual(menu_mod.Page.sound, win.menu.page);
        win.render_frame(&frame, false);
        try testing.expect(win.audio_bridge.music_preview);
        try Do.keys(&win, &frame, &.{ Keys.enter, Keys.down, Keys.left, Keys.left, Keys.down, Keys.left });
        try testing.expectEqual(audio_mod.PlayerSound{ .on = false, .music = 8, .effects = 9 }, win.audio_bridge.player);
        // Off is off whatever the game's own volume, which stays as it was.
        try testing.expectEqual(@as(u8, 80), win.audio_bridge.master_volume);
        _ = win.menu_key(&frame, key('p'));
        win.render_frame(&frame, false);
        try testing.expect(!win.audio_bridge.music_preview and !win.audio_bridge.music_held);
    }
    var next = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer next.deinit();
    next.attach_save_manager(&sm);
    next.read_sound();
    try testing.expectEqual(audio_mod.PlayerSound{ .on = false, .music = 8, .effects = 9 }, next.audio_bridge.player);
    try testing.expect(!next.menu.sound.on);
}

test "P76-02: the menu's text stays inside its panel on every page" {
    const testing = std.testing;
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const base_path = try tmp_dir.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(base_path);
    var sm = try save_mod.SaveManager.init(testing.allocator, testing.io, base_path);
    defer sm.deinit();
    var world = try save_mod.World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    try world.set_phrase("MenuRestart", "Begin the whole long night again from the very first bell");

    // A long room name, a damaged slot with a backup, a damaged one without, and an empty one.
    const long_scene = "TheOuterHarbourWatchCourtyard";
    sm.slots[0].occupied = true;
    @memcpy(sm.slots[0].metadata.scene_name[0..long_scene.len], long_scene);
    sm.slots[0].metadata.scene_name_len = long_scene.len;
    sm.slots[1].occupied = true;
    sm.slots[1].corrupted = true;
    sm.slots[1].has_backup = true;
    sm.slots[2].occupied = true;
    sm.slots[2].corrupted = true;

    for ([_][2]i32{ .{ 1280, 720 }, .{ 640, 360 } }) |size| {
        var win = try DisplayWindow.init_offscreen(testing.io, size[0], size[1]);
        defer win.deinit();
        win.attach_save_manager(&sm);
        win.menu.world = &world;
        win.menu.offers.restart = true;
        for ([_]menu_mod.Page{ .main, .save, .load, .confirm_restart, .confirm_save, .sound, .help }) |page| {
            win.menu.show(page);
            if (page == .main) win.menu.say("[Game saved.]");
            var probe = canvas_mod.TextProbe{};
            win.canvas.?.text_probe = &probe;
            defer win.canvas.?.text_probe = null;
            win.draw_menu();
            const box = win.menu.panel(size[0], size[1]);
            var seen: usize = 0;
            for (probe.draws[0..probe.count]) |d| {
                seen += 1;
                try testing.expect(d.x >= box.x and d.x + d.w <= box.x + box.w);
                try testing.expect(d.y >= box.y and d.y + d.h <= box.y + box.h);
            }
            try testing.expect(seen >= 2);
        }
    }
}

test "D-279: a layer's behind colour repaints the backdrop over feet above its baseline" {
    const sky = image_mod.Pixel{ .r = 20, .g = 90, .b = 160, .a = 255 };
    const hedge = image_mod.Pixel{ .r = 40, .g = 40, .b = 200, .a = 255 };
    const clear = image_mod.Pixel{ .r = 0, .g = 0, .b = 0, .a = 0 };
    const n = @as(usize, image_mod.ART_WIDTH) * image_mod.ART_HEIGHT;
    const back_px = try std.testing.allocator.alloc(image_mod.Pixel, n);
    defer std.testing.allocator.free(back_px);
    @memset(back_px, sky);
    const layer_px = try std.testing.allocator.alloc(image_mod.Pixel, n);
    defer std.testing.allocator.free(layer_px);
    @memset(layer_px, clear);
    // A hedge on the layer: art columns 60 to 90, rows 20 to 50, with its baseline at row 50.
    for (20..51) |y| for (60..91) |x| {
        layer_px[y * image_mod.ART_WIDTH + x] = hedge;
    };
    const scene = EntityId.from_int(3);
    const rules = [_]image_mod.LayerRule{.{ .kind = .behind, .colour = .{ .r = 40, .g = 40, .b = 200 }, .y = 50 }};
    const art = image_mod.Art{
        .images = &.{
            .{ .name = "Back", .width = 320, .height = 180, .frame_width = 320, .frame_height = 180, .pixels = back_px },
            .{ .name = "Layer", .width = 320, .height = 180, .frame_width = 320, .frame_height = 180, .pixels = layer_px },
        },
        .backdrops = &.{.{ .scene = scene, .image = 0 }},
        .layers = &.{.{ .scene = scene, .image = 1, .rules = &rules }},
    };
    try art.validate();
    var win = try DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer win.deinit();
    win.set_art(&art);
    var frame = std.mem.zeroes(RenderFrame);
    frame.scene_entity = scene;
    const box = Rect{ .x = 70 * 4, .y = 30 * 4, .w = 8 * 4, .h = 16 * 4 };
    const ink = Color{ .r = 9, .g = 9, .b = 9, .a = 255 };
    const at: usize = @intCast(((30 * 4 + 2) * 1280 + 72 * 4) * 4);

    // Feet on row 45, above the baseline: the walker is behind, so the hedge shows over it.
    win.canvas.?.fill_rect(box.x, box.y, box.w, box.h, ink);
    win.cover_behind(&frame, box, 46 * 4, null);
    try std.testing.expectEqualSlices(u8, &.{ sky.r, sky.g, sky.b }, win.canvas.?.pixels[at..][0..3]);

    // Feet on row 55, below the baseline: the walker is in front and stays drawn.
    win.canvas.?.fill_rect(box.x, box.y, box.w, box.h, ink);
    win.cover_behind(&frame, box, 56 * 4, null);
    try std.testing.expectEqualSlices(u8, &.{ ink.r, ink.g, ink.b }, win.canvas.?.pixels[at..][0..3]);
}

test "D-280: a person in a scaled scene is drawn and clicked at the size their feet give" {
    const ink = image_mod.Pixel{ .r = 9, .g = 9, .b = 9, .a = 255 };
    var px: [12 * 24]image_mod.Pixel = @splat(ink);
    const sheet = image_mod.Image{ .name = "Keeper", .width = 12, .height = 24, .frame_width = 12, .frame_height = 24, .pixels = &px };
    const person = EntityId.from_int(7);
    const scene = EntityId.from_int(3);
    const art = image_mod.Art{
        .images = &.{sheet},
        .sprites = &.{.{ .entity = person, .image = 0 }},
        .scalers = &.{.{ .scene = scene, .far_y = 0, .far_pct = 50, .near_y = 179, .near_pct = 100 }},
    };
    try art.validate();
    var frame = std.mem.zeroes(RenderFrame);
    frame.scene_entity = scene;
    frame.entities[0] = .{ .entity = person, .name = undefined, .name_len = 0, .x = 10, .y = -20, .current_wp = 1, .is_moving = false };
    frame.entity_count = 1;
    const feet = get_entity_screen_pos(0, frame.entities[0..1], 1280, 720);
    const pct = person_percent(&art, &frame, feet);
    try std.testing.expect(pct > 50 and pct < 100);
    const box = actor_box(&art, &frame, person, feet).?;
    try std.testing.expectEqual(scaled_px(24, pct), box.h);
    try std.testing.expect(box.h < 24 * 4);
    // Just above the scaled head is no longer the person, though a full-size frame reached it.
    const above = box.y - 4;
    try std.testing.expect(above > feet.y - 24 * 4);
    try std.testing.expectEqual(@as(?usize, null), hit_test_actor_in(feet.x, above, &frame, 1280, 720, &art));
    try std.testing.expectEqual(@as(?usize, 0), hit_test_actor_in(feet.x, box.y + 2, &frame, 1280, 720, &art));
    // With no scaler the box is the full 4x frame, as before.
    const plain = image_mod.Art{ .images = art.images, .sprites = art.sprites };
    try std.testing.expectEqual(@as(i32, 24 * 4), actor_box(&plain, &frame, person, feet).?.h);
}

test "D-309: a height draws a person above or below the floor, cut at the feet, and clicked where drawn" {
    const testing = std.testing;
    const sky = image_mod.Pixel{ .r = 20, .g = 90, .b = 160, .a = 255 };
    const ink = image_mod.Pixel{ .r = 9, .g = 9, .b = 9, .a = 255 };
    const n = @as(usize, image_mod.ART_WIDTH) * image_mod.ART_HEIGHT;
    const back_px = try testing.allocator.alloc(image_mod.Pixel, n);
    defer testing.allocator.free(back_px);
    @memset(back_px, sky);
    var px: [12 * 24]image_mod.Pixel = @splat(ink);
    const person = EntityId.from_int(7);
    const scene = EntityId.from_int(3);
    const floor = [_]image_mod.ArtPoint{ .{ .x = 10, .y = 100 }, .{ .x = 150, .y = 100 }, .{ .x = 150, .y = 170 }, .{ .x = 10, .y = 170 } };
    const ledge = [_]image_mod.ArtPoint{ .{ .x = 151, .y = 100 }, .{ .x = 300, .y = 100 }, .{ .x = 300, .y = 170 }, .{ .x = 151, .y = 170 } };
    const art = image_mod.Art{
        .images = &.{
            .{ .name = "Back", .width = 320, .height = 180, .frame_width = 320, .frame_height = 180, .pixels = back_px },
            .{ .name = "Keeper", .width = 12, .height = 24, .frame_width = 12, .frame_height = 24, .pixels = &px },
        },
        .backdrops = &.{.{ .scene = scene, .image = 0 }},
        .sprites = &.{.{ .entity = person, .image = 1 }},
        .walk_areas = &.{ .{ .scene = scene, .points = &floor }, .{ .scene = scene, .points = &ledge, .height = 20 } },
    };
    try art.validate();
    var frame = std.mem.zeroes(RenderFrame);
    frame.scene_entity = scene;
    const stand = spatial_mod.art_to_world(200, 140);
    frame.entities[0] = .{ .entity = person, .name = undefined, .name_len = 0, .x = stand.x, .y = stand.y, .current_wp = 1, .is_moving = false };
    frame.entity_count = 1;
    const feet = get_entity_screen_pos(0, frame.entities[0..1], 1280, 720);

    // On the ledge the person is drawn 20 art pixels up; the box on the floor keeps the feet.
    try testing.expectEqual(@as(i32, 80), drawn_lift(&art, &frame, person, feet));
    const up = actor_box(&art, &frame, person, feet).?;
    try testing.expectEqual(feet.y - 80, up.y + up.h);
    try testing.expectEqual(feet.y, actor_floor_box(&art, &frame, person, feet).?.y + 96);
    // A click on the drawn figure finds them; one where the floor box would be does not.
    try testing.expectEqual(@as(?usize, 0), hit_test_actor_in(feet.x, up.y + 4, &frame, 1280, 720, &art));
    try testing.expectEqual(@as(?usize, null), hit_test_actor_in(feet.x, feet.y - 2, &frame, 1280, 720, &art));

    // A Lowered fact wins over the area: the figure sinks 10 art pixels, cut at the feet.
    frame.heights[0] = .{ .entity = person, .height = -10 };
    frame.height_count = 1;
    const down = actor_box(&art, &frame, person, feet).?;
    try testing.expectEqual(feet.y - 96 + 40, down.y);
    try testing.expectEqual(feet.y, down.y + down.h);
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();
    win.set_art(&art);
    win.render_frame(&frame, false);
    const at = struct {
        fn rgb(w: *DisplayWindow, x: i32, y: i32) [3]u8 {
            const i: usize = @intCast((y * 1280 + x) * 4);
            return w.canvas.?.pixels[i..][0..3].*;
        }
    };
    try testing.expectEqual([3]u8{ ink.r, ink.g, ink.b }, at.rgb(&win, feet.x, feet.y - 8));
    try testing.expectEqual([3]u8{ sky.r, sky.g, sky.b }, at.rgb(&win, feet.x, feet.y + 8));
    try testing.expectEqual([3]u8{ sky.r, sky.g, sky.b }, at.rgb(&win, feet.x, feet.y - 96 + 8));
    // The canvas clip is back off once the figure is drawn.
    try testing.expectEqual(std.math.maxInt(i32), win.canvas.?.clip_bottom);

    // A prop painted into the backdrop, with no sprite, stays put whatever its fact says.
    frame.heights[0] = .{ .entity = EntityId.from_int(9), .height = 30 };
    try testing.expectEqual(@as(i32, 0), drawn_lift(&art, &frame, EntityId.from_int(9), feet));
}

test "D-310: a screen shake moves the stage, not the furniture, and clicks follow it" {
    const testing = std.testing;
    const n = @as(usize, image_mod.ART_WIDTH) * image_mod.ART_HEIGHT;
    const pixels = try testing.allocator.alloc(image_mod.Pixel, n);
    defer testing.allocator.free(pixels);
    // Each art column is its own red, so a drawn pixel names the column it came from.
    for (0..image_mod.ART_HEIGHT) |y| for (0..image_mod.ART_WIDTH) |x| {
        pixels[y * image_mod.ART_WIDTH + x] = image_mod.Pixel.opaque_colour(.{ .r = @intCast(x / 2), .g = 90, .b = 30 });
    };
    const yard = EntityId.from_int(3);
    const art = image_mod.Art{
        .images = &.{.{ .name = "Yard", .width = image_mod.ART_WIDTH, .height = image_mod.ART_HEIGHT, .frame_width = image_mod.ART_WIDTH, .frame_height = image_mod.ART_HEIGHT, .pixels = pixels }},
        .backdrops = &.{.{ .scene = yard, .image = 0 }},
    };
    try art.validate();
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();
    win.set_art(&art);
    var frame = std.mem.zeroes(RenderFrame);
    frame.scene_entity = yard;
    const red_at = struct {
        fn x(w: *DisplayWindow, sx: i32, sy: i32) u8 {
            return w.canvas.?.pixels[@intCast((sy * 1280 + sx) * 4)];
        }
    };
    win.render_frame(&frame, false);
    const still_top = red_at.x(&win, 640, 10);
    try testing.expectEqual(@as(u8, 160 / 2), red_at.x(&win, 640, 300));

    frame.shake = .{ .left = 10, .strength = 3 };
    win.render_frame(&frame, false);
    const dx = win.shake_px[0];
    try testing.expect(dx != 0 or win.shake_px[1] != 0);
    try testing.expectEqual(@as(i32, 0), @rem(dx, 12));
    try testing.expectEqual(@as(u8, @intCast(@divFloor(640 - dx, 4) >> 1)), red_at.x(&win, 640, 300));
    // The status bar at the top is furniture and stays put.
    try testing.expectEqual(still_top, red_at.x(&win, 640, 10));
    // A click reads the stage where it is drawn.
    try testing.expectEqual(Point{ .x = 640 - dx, .y = 300 - win.shake_px[1] }, win.stage_point(640, 300));
    // Over the frames the stage moves both ways.
    var lefts = false;
    var rights = false;
    // An offscreen window's clock stands still, so the test moves it as a shown frame would.
    for (0..16) |k| {
        win.animation_clock = k;
        win.render_frame(&frame, false);
        lefts = lefts or win.shake_px[0] < 0;
        rights = rights or win.shake_px[0] > 0;
    }
    try testing.expect(lefts and rights);
    // Once it ends nothing moves.
    frame.shake = .{};
    win.render_frame(&frame, false);
    try testing.expectEqual([2]i32{ 0, 0 }, win.shake_px);
    try testing.expectEqual(@as(u8, 160 / 2), red_at.x(&win, 640, 300));
}

test "D-280: a scaled frame samples the art under each pixel's centre" {
    // Two art pixels across, left red and right blue, drawn 4 pixels wide: two of each.
    var px = [_]image_mod.Pixel{ .{ .r = 255, .g = 0, .b = 0, .a = 255 }, .{ .r = 0, .g = 0, .b = 255, .a = 255 } };
    const img = image_mod.Image{ .name = "Pair", .width = 2, .height = 1, .frame_width = 2, .frame_height = 1, .pixels = &px };
    var pixels: [8 * 2 * 4]u8 = @splat(0);
    var cv = Canvas.init(&pixels, 8, 2);
    cv.draw_image_scaled(&img, 0, 1, 0, 4, 2, false, null);
    try std.testing.expectEqual(@as(u8, 0), pixels[0]);
    for ([_]usize{ 1, 2 }) |x| try std.testing.expectEqual(@as(u8, 255), pixels[x * 4]);
    for ([_]usize{ 3, 4 }) |x| try std.testing.expectEqual(@as(u8, 255), pixels[x * 4 + 2]);
    try std.testing.expectEqual(@as(u8, 0), pixels[5 * 4 + 2]);
}

test "D-281: a mirror loop draws its frame flipped, and the pose picks the loop" {
    // One frame two art pixels across, left red and right blue.
    const red = image_mod.Pixel{ .r = 255, .g = 0, .b = 0, .a = 255 };
    const blue = image_mod.Pixel{ .r = 0, .g = 0, .b = 255, .a = 255 };
    var px = [_]image_mod.Pixel{ red, blue };
    const img = image_mod.Image{ .name = "Pair", .width = 2, .height = 1, .frame_width = 2, .frame_height = 1, .pixels = &px };
    const one = [_]image_mod.Step{.{ .frame = 0, .duration = 6 }};
    var anims: [image_mod.ANIM_COUNT][]const image_mod.Step = @splat(@as([]const image_mod.Step, &.{}));
    anims[@intFromEnum(image_mod.Anim.stand_right)] = &one;
    anims[@intFromEnum(image_mod.Anim.stand_left)] = &one;
    const shown = Shown{ .image = 0, .animations = anims, .mirror = image_mod.bit(.stand_left) };
    const left = shown.posed(.{ .face = .left }, 0);
    const right = shown.posed(.{ .face = .right }, 0);
    try std.testing.expect(left.mirror and !right.mirror);

    var win = try DisplayWindow.init_offscreen(std.testing.io, 64, 16);
    defer win.deinit();
    const cv = &win.canvas.?;
    const box = Rect{ .x = 0, .y = 0, .w = 8, .h = 4 };
    // Facing right, unflipped at full size: red on the left, as the 4x blit draws it.
    win.blit(cv, &img, right.frame, box, 100, right.mirror, null);
    try std.testing.expectEqual(@as(u8, 255), cv.pixels[0]);
    try std.testing.expectEqual(@as(u8, 255), cv.pixels[7 * 4 + 2]);
    // Facing left, the mirrored loop: blue on the left, red on the right.
    win.blit(cv, &img, left.frame, box, 100, left.mirror, null);
    try std.testing.expectEqual(@as(u8, 255), cv.pixels[0 + 2]);
    try std.testing.expectEqual(@as(u8, 0), cv.pixels[0]);
    try std.testing.expectEqual(@as(u8, 255), cv.pixels[7 * 4]);
}

test "D-297: a WALK click never walks into a shut area, and a person in an area with a scale is drawn at its size" {
    const scene = EntityId.from_int(3);
    const gate = EntityId.from_int(8);
    const yard = [_]image_mod.ArtPoint{ .{ .x = 20, .y = 100 }, .{ .x = 150, .y = 100 }, .{ .x = 150, .y = 170 }, .{ .x = 20, .y = 170 } };
    const lane = [_]image_mod.ArtPoint{ .{ .x = 150, .y = 100 }, .{ .x = 300, .y = 100 }, .{ .x = 300, .y = 170 }, .{ .x = 150, .y = 170 } };
    const art = image_mod.Art{ .walk_areas = &.{
        .{ .scene = scene, .points = &yard },
        .{ .scene = scene, .points = &lane, .name = gate, .scale = .{ .scene = scene, .far_y = 100, .far_pct = 50, .near_y = 170, .near_pct = 50 } },
    } };
    try art.validate();
    var frame = std.mem.zeroes(RenderFrame);
    frame.scene_entity = scene;
    const west = spatial_mod.art_to_world(30, 130);
    frame.waypoints[0] = .{ .id = 1, .room = scene, .x = west.x, .y = west.y, .name = undefined, .name_len = 0 };
    frame.waypoint_count = 1;
    // Open, a click on the lane walks onto it.
    try std.testing.expectEqual(spatial_mod.art_to_world(250, 130), walk_area_target(&frame, &art, 250 * 4 + 2, 130 * 4 + 2, 1280, 720).?.spot.?);
    // Shut, the same click stops at the yard's edge.
    frame.shut_areas[0] = gate;
    frame.shut_area_count = 1;
    try std.testing.expectEqual(spatial_mod.art_to_world(150, 130), walk_area_target(&frame, &art, 250 * 4 + 2, 130 * 4 + 2, 1280, 720).?.spot.?);
    // Feet on the lane are drawn at its 50%; in the yard at 100, as the scene has no scaler.
    try std.testing.expectEqual(@as(u16, 50), person_percent(&art, &frame, .{ .x = 250 * 4, .y = 130 * 4 }));
    try std.testing.expectEqual(@as(u16, 100), person_percent(&art, &frame, .{ .x = 50 * 4, .y = 130 * 4 }));
}

test "D-282: a WALK click on a walk area picks the floor point past the mark with a clear line" {
    const scene = EntityId.from_int(3);
    // An L of floor: an arm along the top at rows 100 to 120, and down the right at columns
    // 200 to 300. The top-left mark is nearer the bottom right than the top-right mark is, but
    // its line there leaves the floor.
    const ell = [_]image_mod.ArtPoint{ .{ .x = 20, .y = 100 }, .{ .x = 300, .y = 100 }, .{ .x = 300, .y = 170 }, .{ .x = 200, .y = 170 }, .{ .x = 200, .y = 120 }, .{ .x = 20, .y = 120 } };
    const art = image_mod.Art{ .walk_areas = &.{.{ .scene = scene, .points = &ell }} };
    try art.validate();
    var frame = std.mem.zeroes(RenderFrame);
    frame.scene_entity = scene;
    const west = spatial_mod.art_to_world(30, 110);
    const north_east = spatial_mod.art_to_world(290, 110);
    frame.waypoints[0] = .{ .id = 1, .room = scene, .x = west.x, .y = west.y, .name = undefined, .name_len = 0 };
    frame.waypoints[1] = .{ .id = 2, .room = scene, .x = north_east.x, .y = north_east.y, .name = undefined, .name_len = 0 };
    frame.waypoint_count = 2;

    // A click at art (210, 165), drawn 4x: from the north-east mark, not the west one.
    const t = walk_area_target(&frame, &art, 210 * 4 + 2, 165 * 4 + 2, 1280, 720).?;
    try std.testing.expectEqual(@as(WaypointId, 2), t.mark);
    try std.testing.expectEqual(spatial_mod.art_to_world(210, 165), t.spot.?);
    try std.testing.expect(!t.direct);
    // A click off the floor, below the top arm, goes to the arm's bottom edge.
    const edge = walk_area_target(&frame, &art, 100 * 4 + 2, 150 * 4 + 2, 1280, 720).?;
    try std.testing.expectEqual(spatial_mod.art_to_world(100, 120), edge.spot.?);
    // The player resting at the bend may walk straight there.
    const bend = spatial_mod.art_to_world(250, 115);
    frame.entities[0] = .{ .entity = EntityId.from_int(7), .name = undefined, .name_len = 0, .x = bend.x, .y = bend.y, .current_wp = 2, .is_moving = false };
    frame.entity_count = 1;
    frame.player = EntityId.from_int(7);
    try std.testing.expect(walk_area_target(&frame, &art, 210 * 4 + 2, 165 * 4 + 2, 1280, 720).?.direct);
    // A scene without walk areas is left to the nearest-mark walk.
    frame.scene_entity = EntityId.from_int(4);
    try std.testing.expectEqual(@as(?walk_area_mod.Target, null), walk_area_target(&frame, &art, 210 * 4 + 2, 165 * 4 + 2, 1280, 720));

    // The window hands the spot to the host once.
    var win = try DisplayWindow.init(std.testing.io, "Walk Area Test", 1280, 720);
    defer win.deinit();
    win.walk_spot = .{ .spot = t.spot.?, .direct = false };
    try std.testing.expectEqual(t.spot.?, win.take_walk_spot().?.spot);
    try std.testing.expectEqual(@as(?WalkSpot, null), win.take_walk_spot());
}

test "D-298: a speaker stands talking for their line's time and while their message waits; a walk wins" {
    const testing = std.testing;
    const hero = EntityId.from_int(5);
    var win = try DisplayWindow.init_offscreen(testing.io, 320, 180);
    defer win.deinit();
    var frame = std.mem.zeroes(RenderFrame);
    frame.tick = 4;
    frame.talkers[0] = .{ .entity = hero, .len = 40 };
    frame.talker_count = 1;
    var e = std.mem.zeroes(RenderEntity);
    e.entity = hero;
    @memcpy(e.name[0..4], "Hero");
    e.name_len = 4;
    e.pose = .{ .face = .right };

    // The frame that shows the line starts the talking: 40 bytes is 120 shown frames.
    win.animation_clock = 1000;
    win.render_frame(&frame, false);
    try testing.expect(win.talking_pose(e).talk);
    win.animation_clock = 1119;
    win.render_frame(&frame, false);
    try testing.expect(win.talking_pose(e).talk);
    win.animation_clock = 1120;
    try testing.expect(!win.talking_pose(e).talk);
    // Walking wins over talking.
    win.animation_clock = 1050;
    var walking = e;
    walking.pose = .{ .walk = .left, .walk4 = .left };
    try testing.expect(!win.talking_pose(walking).talk);
    // A click-through message from the speaker keeps them talking until it is dismissed.
    win.animation_clock = 5000;
    win.queue_message("Hero", "Fine weather for it.");
    try testing.expect(win.talking_pose(e).talk);
    _ = win.messages.advance();
    try testing.expect(!win.talking_pose(e).talk);
    // A host's own queue, lent for the draw, does the same.
    var lent = beats_mod.Beats{};
    lent.push("Hero", "And for the tide.");
    win.talk_messages = &lent;
    try testing.expect(win.talking_pose(e).talk);
    win.talk_messages = null;
    try testing.expect(!win.talking_pose(e).talk);
}

test "D-299: a picked palette blends in and out, a shade darkens its colours, and a room change fades" {
    const testing = std.testing;
    const sky = image_mod.Colour{ .r = 100, .g = 160, .b = 240 };
    const dusk_sky = image_mod.Colour{ .r = 60, .g = 40, .b = 120 };
    const pixels = try testing.allocator.alloc(image_mod.Pixel, image_mod.ART_WIDTH * image_mod.ART_HEIGHT);
    defer testing.allocator.free(pixels);
    @memset(pixels, image_mod.Pixel.opaque_colour(sky));
    const yard = EntityId.from_int(3);
    const lane = EntityId.from_int(4);
    const lamps = EntityId.from_int(5);
    const dusk = EntityId.from_int(6);
    const art = image_mod.Art{
        .images = &.{.{ .name = "Sky", .width = image_mod.ART_WIDTH, .height = image_mod.ART_HEIGHT, .frame_width = image_mod.ART_WIDTH, .frame_height = image_mod.ART_HEIGHT, .pixels = pixels }},
        .backdrops = &.{ .{ .scene = yard, .image = 0 }, .{ .scene = lane, .image = 0 } },
        .shades = &.{.{ .name = lamps, .percent = 50, .colours = &.{sky} }},
        .palettes = &.{.{ .name = dusk, .over = 120, .recolours = &.{.{ .from = sky, .to = dusk_sky }} }},
        .fade = 4,
    };
    try art.validate();
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();
    win.set_art(&art);
    var frame = std.mem.zeroes(RenderFrame);
    frame.scene_entity = yard;
    const Probe = struct {
        fn at(w: *DisplayWindow) [3]u8 {
            // Mid-stage, clear of the room's title and the message band.
            const p = w.canvas.?.pixels;
            const i: usize = (250 * 1280 + 640) * 4;
            return .{ p[i], p[i + 1], p[i + 2] };
        }
    };

    // A game opened with Palette(Dusk) holding shows dusk at once.
    frame.palettes_on[0] = dusk;
    frame.palettes_on_count = 1;
    win.animation_clock = 100;
    win.render_frame(&frame, false);
    try testing.expectEqual([3]u8{ 60, 40, 120 }, Probe.at(&win));
    // Forgetting it blends back over the palette's 120 frames: halfway at 60.
    frame.palettes_on_count = 0;
    win.animation_clock = 1000;
    win.render_frame(&frame, false);
    try testing.expectEqual([3]u8{ 60, 40, 120 }, Probe.at(&win));
    win.animation_clock = 1060;
    win.render_frame(&frame, false);
    try testing.expectEqual([3]u8{ 80, 100, 180 }, Probe.at(&win));
    win.animation_clock = 1120;
    win.render_frame(&frame, false);
    try testing.expectEqual([3]u8{ 100, 160, 240 }, Probe.at(&win));
    // A shade holds at once.
    frame.shaded[0] = lamps;
    frame.shaded_count = 1;
    win.render_frame(&frame, false);
    try testing.expectEqual([3]u8{ 50, 80, 120 }, Probe.at(&win));
    frame.shaded_count = 0;
    win.render_frame(&frame, false);
    try testing.expectEqual([3]u8{ 100, 160, 240 }, Probe.at(&win));

    // A room change fades: 2 frames out on the room left, then 2 in on the new one.
    frame.scene_entity = lane;
    win.animation_clock = 2000;
    win.render_frame(&frame, false);
    try testing.expectEqual([3]u8{ 50, 80, 120 }, Probe.at(&win));
    win.animation_clock = 2001;
    win.render_frame(&frame, false);
    try testing.expectEqual([3]u8{ 0, 0, 0 }, Probe.at(&win));
    win.animation_clock = 2002;
    win.render_frame(&frame, false);
    try testing.expectEqual([3]u8{ 50, 80, 120 }, Probe.at(&win));
    win.animation_clock = 2003;
    win.render_frame(&frame, false);
    try testing.expectEqual([3]u8{ 100, 160, 240 }, Probe.at(&win));
}

test "D-312: a window fed a tick fraction draws people and the camera between ticks, and is hit there" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();
    // An offscreen window keeps each tick's own positions, whatever the host's clock says.
    win.set_tick_elapsed(500, false);
    try testing.expect(win.tick_progress == null);

    const from = spatial_mod.art_to_world(100, 120);
    const to = spatial_mod.art_to_world(200, 120);
    const halfway = spatial_mod.art_to_world(150, 120);
    var frame = std.mem.zeroes(RenderFrame);
    frame.scene_entity = EntityId.from_int(3);
    frame.entity_count = 1;
    frame.entities[0] = .{ .entity = EntityId.from_int(9), .name = undefined, .name_len = 0, .x = from.x, .y = from.y, .current_wp = 1, .is_moving = true, .speed = @intCast(to.x - from.x) };
    frame.tick = 1;
    win.tick_progress = 0;
    win.render_frame(&frame, false);
    // The next tick moves the walker; its first draw shows the tick before, and halfway
    // through the interval the walker stands halfway.
    frame.tick = 2;
    frame.entities[0].x = to.x;
    win.tick_progress = motion_mod.FULL;
    win.render_frame(&frame, false);
    try testing.expectEqual(from.x, win.moved(&frame).entities[0].x);
    win.tick_progress = 500;
    win.render_frame(&frame, false);
    try testing.expectEqual(halfway.x, win.moved(&frame).entities[0].x);
    // A hover finds the walker where it is drawn, not where the world has it.
    const drawn = get_entity_screen_pos(0, win.moved(&frame).entities[0..1], 1280, 720);
    win.update_hover(&frame, drawn.x, drawn.y);
    try testing.expectEqual(@as(?usize, 0), win.hovered_actor);
    const ahead = get_entity_screen_pos(0, frame.entities[0..1], 1280, 720);
    win.update_hover(&frame, ahead.x, ahead.y);
    try testing.expect(win.hovered_actor == null);

    // The camera glides with the tick: halfway from art 0 to art 40 is screen pixel 80.
    frame.tick = 3;
    frame.camera_x = 40;
    win.render_frame(&frame, false);
    win.tick_progress = 500;
    win.render_frame(&frame, false);
    try testing.expectEqual(@as(i32, 20 * image_mod.SCALE), win.camera_px);
}

test "D-312: a host clock keeps its fraction on a new tick, and a cut draws a jump without a glide" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();
    const from = spatial_mod.art_to_world(100, 120);
    const to = spatial_mod.art_to_world(110, 120);
    var frame = std.mem.zeroes(RenderFrame);
    frame.scene_entity = EntityId.from_int(3);
    frame.entity_count = 1;
    frame.entities[0] = .{ .entity = EntityId.from_int(9), .name = undefined, .name_len = 0, .x = from.x, .y = from.y, .current_wp = 1, .is_moving = true, .speed = @intCast(to.x - from.x) };
    frame.tick = 1;
    // A desktop host's clock, paused: a step shows the new tick at once, not a frame of the
    // tick before.
    win.host_clock = true;
    win.tick_progress = motion_mod.FULL;
    win.render_frame(&frame, true);
    frame.tick = 2;
    frame.entities[0].x = to.x;
    try testing.expectEqual(to.x, win.moved(&frame).entities[0].x);
    try testing.expectEqual(@as(?u16, motion_mod.FULL), win.tick_progress);

    // A load that lands on the next tick number, a walker's step away, would glide from the
    // run it replaced; the host's cut draws it where the load put it.
    win.tick_progress = 500;
    frame.tick = 3;
    frame.entities[0].x = from.x;
    win.cut_motion();
    try testing.expectEqual(from.x, win.moved(&frame).entities[0].x);
}

test "D-308: a wide room draws the part the camera shows, eases to it, and is hit where it is drawn" {
    const testing = std.testing;
    const w: u16 = 640;
    const pixels = try testing.allocator.alloc(image_mod.Pixel, @as(usize, w) * image_mod.ART_HEIGHT);
    defer testing.allocator.free(pixels);
    // Each art column is its own red, so a drawn pixel names the column it came from.
    for (0..image_mod.ART_HEIGHT) |y| for (0..w) |x| {
        pixels[y * w + x] = image_mod.Pixel.opaque_colour(.{ .r = @intCast(x / 3), .g = 90, .b = 30 });
    };
    const quay = EntityId.from_int(3);
    const art = image_mod.Art{
        .images = &.{.{ .name = "Quay", .width = w, .height = image_mod.ART_HEIGHT, .frame_width = w, .frame_height = image_mod.ART_HEIGHT, .pixels = pixels }},
        .backdrops = &.{.{ .scene = quay, .image = 0 }},
    };
    try art.validate();
    try testing.expectEqual(w, art.room_width(quay));
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();
    win.set_art(&art);
    var frame = std.mem.zeroes(RenderFrame);
    frame.scene_entity = quay;
    // One mark at art x 500, off the first screen.
    const mark_at = spatial_mod.art_to_world(500, 120);
    frame.waypoint_count = 1;
    frame.waypoints[0] = .{ .id = 7, .room = quay, .x = mark_at.x, .y = mark_at.y, .name = undefined, .name_len = 0 };
    const red_at = struct {
        fn x(win_: *DisplayWindow, sx: usize) u8 {
            return win_.canvas.?.pixels[(250 * 1280 + sx) * 4];
        }
    };

    // A new room starts where its camera stands: art column 240 at the screen's left.
    frame.camera_x = 240;
    win.render_frame(&frame, false);
    try testing.expectEqual(@as(i32, 960), win.camera_px);
    try testing.expectEqual(@as(u8, 240 / 3), red_at.x(&win, 0));
    try testing.expectEqual(@as(u8, (240 + 319) / 3), red_at.x(&win, 1279));
    // The mark is drawn at room pixel 2002, screen pixel 1042, and a hover there finds it.
    win.update_hover(&frame, 500 * 4 + 2 - 960, 120 * 4 + 2);
    try testing.expectEqual(@as(?WaypointId, 7), win.hovered_wp);
    win.update_hover(&frame, 500 * 4 + 2, 120 * 4 + 2);
    try testing.expectEqual(@as(?WaypointId, null), win.hovered_wp);

    // A step back to 0 glides: part of the way each draw, there in a few dozen.
    frame.camera_x = 0;
    win.render_frame(&frame, false);
    try testing.expect(win.camera_px > 0 and win.camera_px < 960);
    var draws: usize = 1;
    while (win.camera_px != 0 and draws < 120) : (draws += 1) win.render_frame(&frame, false);
    try testing.expectEqual(@as(i32, 0), win.camera_px);
    try testing.expect(draws < 60);
    try testing.expectEqual(@as(u8, 0), red_at.x(&win, 0));
    // The window's furniture draws after the stage with the origin back at 0, so it stays put.
    frame.camera_x = 200;
    win.render_frame(&frame, false);
    try testing.expect(win.camera_px > 0);
    try testing.expectEqual(@as(i32, 0), win.canvas.?.origin_x);
}

test "P68-01 / D-319: Verbs fact swaps the verb bar, hits custom slots, and restores stock on forget" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();

    var verbs = [_]command_mod.VerbDecl{
        .{ .cue = "Swims", .label = "SWIM", .word = "Swim to", .at_range = false },
        .{ .cue = "Breathes", .label = "BREATHE", .word = "Breathe", .at_range = true },
    };
    const drowning = EntityId.from_int(42);
    const sets = [_]command_mod.VerbSetDecl{
        .{ .name = "Drowning", .entity = drowning, .verbs = &verbs },
    };
    win.set_verbsets(&sets);

    var frame = std.mem.zeroes(RenderFrame);
    frame.verbs_on[0] = drowning;
    frame.verbs_on_count = 1;

    // Active custom verbset replaces stock bar; hit-test admits slots 0..1 and rejects slot 2.
    const active = win.sync_verbset(&frame).?;
    try testing.expectEqual(drowning, active.entity);
    const bar_y = bar_band_top(720) + 10;
    try testing.expectEqual(@as(?u8, 0), hit_test_verb_slot(40, bar_y, 720, active.verbs.len));
    try testing.expectEqual(@as(?u8, 1), hit_test_verb_slot(114, bar_y, 720, active.verbs.len));
    try testing.expectEqual(@as(?u8, null), hit_test_verb_slot(188, bar_y, 720, active.verbs.len));

    win.hovered_wp = 1;
    win.hovered_hotspot = 0;
    try testing.expectEqual(HoverKind.prop, win.hover_target());
    win.render_frame(&frame, false);

    // Forgetting Verbs restores the stock 5-verb bar and WALK mark hover priority.
    frame.verbs_on_count = 0;
    try testing.expect(win.sync_verbset(&frame) == null);
    win.active_verb = .walk;
    try testing.expectEqual(HoverKind.mark, win.hover_target());
}

test "P68-02 / D-320: HudHidden hides stage chrome pixels and prioritizes props over marks" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();
    win.backdrop_color = Color{ .r = 12, .g = 34, .b = 56 };

    var frame = std.mem.zeroes(RenderFrame);
    frame.hud_hidden = true;
    try testing.expect(!win.chrome_visible(&frame));
    win.update_hover(&frame, 0, 0);
    win.hovered_wp = 1;
    win.hovered_hotspot = 0;
    win.active_verb = .walk;
    try testing.expectEqual(HoverKind.prop, win.hover_target());

    win.render_frame(&frame, false);
    const cv = win.canvas.?;
    const top_px = cv.pixels[(10 * 1280 + 10) * 4 ..][0..3];
    try testing.expectEqual(@as(u8, 12), top_px[0]);
    try testing.expectEqual(@as(u8, 34), top_px[1]);
    try testing.expectEqual(@as(u8, 56), top_px[2]);

    frame.hud_hidden = false;
    try testing.expect(win.chrome_visible(&frame));
}

test "P68-04 / D-322: Usable actor selection renders, takes non-walk hover priority, and clears when not usable" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();

    const max = EntityId.from_int(77);
    var frame = std.mem.zeroes(RenderFrame);
    frame.entity_count = 1;
    frame.entities[0] = .{
        .entity = max,
        .name = undefined,
        .name_len = 3,
        .x = 0,
        .y = 0,
        .current_wp = 1,
        .is_moving = false,
        .usable = true,
    };
    @memcpy(frame.entities[0].name[0..3], "Max");

    win.selected_tool_actor = max;
    win.active_verb = .walk;
    win.hovered_wp = 1;
    win.hovered_hotspot = 0;
    try testing.expectEqualStrings("Max", win.selected_tool_name(&frame).?);
    try testing.expectEqual(HoverKind.prop, win.hover_target());
    win.render_frame(&frame, false);

    frame.entities[0].usable = false;
    try testing.expect(win.sync_verbset(&frame) == null);
    try testing.expect(win.selected_tool_actor == null);
}

test "P69-02 / D-328: DistaffMode renders Standard without letters and Expert without staff lines or contour" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();

    const panel = get_distaff_panel_rect(1280, 720);
    const staff_x = panel.x + 24;
    const bottom = distaff_staff_bottom(panel);
    const gold_note = Color{ .r = 250, .g = 204, .b = 21 };

    var frame = std.mem.zeroes(RenderFrame);
    frame.distaff = .{
        .enabled = true,
        .mode = .practice,
        .played = .{ 0, 7, 0, 0 },
        .played_len = 2,
        .reach = 8,
        .slots = 8,
    };

    const count_gold = struct {
        fn in_rect(cv: anytype, x0: i32, y0: i32, w: i32, h: i32, col: Color) usize {
            var hits: usize = 0;
            var yy: i32 = y0;
            while (yy < y0 + h) : (yy += 1) {
                var xx: i32 = x0;
                while (xx < x0 + w) : (xx += 1) {
                    const idx: usize = (@as(usize, @intCast(yy)) * @as(usize, @intCast(cv.width)) + @as(usize, @intCast(xx))) * 4;
                    if (cv.pixels[idx] == col.r and cv.pixels[idx + 1] == col.g and cv.pixels[idx + 2] == col.b) {
                        hits += 1;
                    }
                }
            }
            return hits;
        }
    }.in_rect;

    // Practice shows staff lines and notehead letter next to slot 0's notehead.
    win.render_frame(&frame, false);
    const cv = win.canvas.?;
    const staff_px_idx = (@as(usize, @intCast(bottom)) * 1280 + @as(usize, @intCast(staff_x))) * 4;
    try testing.expectEqual(@as(u8, 71), cv.pixels[staff_px_idx]); // dim staff line present
    const slot0_x = panel.x + 70;
    const slot0_y = get_distaff_note_y(0, panel);
    try testing.expect(count_gold(cv, slot0_x + 9, slot0_y - 4, 8, 8, gold_note) > 0);

    // Standard keeps staff lines and pitch-height noteheads, drops notehead letters.
    frame.distaff.mode = .standard;
    win.render_frame(&frame, false);
    try testing.expectEqual(@as(u8, 71), cv.pixels[staff_px_idx]); // staff line still present
    try testing.expectEqual(@as(usize, 0), count_gold(cv, slot0_x + 9, slot0_y - 4, 8, 8, gold_note));
    const slot1_x = panel.x + 70 + 62;
    const slot1_y = get_distaff_note_y(7, panel);
    try testing.expect(count_gold(cv, slot1_x - 2, slot1_y - 2, 5, 5, gold_note) > 0);

    // Expert drops staff lines and moves both played noteheads to the neutral progress row.
    frame.distaff.mode = .expert;
    win.render_frame(&frame, false);
    try testing.expectEqual(Color.hud_bg.r, cv.pixels[staff_px_idx]);
    try testing.expectEqual(@as(usize, 0), count_gold(cv, slot1_x - 2, slot1_y - 2, 5, 5, gold_note));
    const expert_y = bottom - 3 * DISTAFF_STEP_PX;
    try testing.expect(count_gold(cv, slot1_x - 2, expert_y - 2, 5, 5, gold_note) > 0);
}

fn has_portrait_art(art: ?*const image_mod.Art, name: []const u8) bool {
    const a = art orelse return false;
    if (a.look_named(name) != null) return true;
    for (a.images) |img| {
        if (std.mem.eql(u8, img.name, name)) return true;
    }
    return false;
}

fn draw_dialogue_portrait(self: *DisplayWindow, box: Rect, name: []const u8, talking: bool, border: Color) void {
    self.fill_rect(box.x, box.y, box.w, box.h, Color{ .r = 30, .g = 27, .b = 24 });
    self.draw_rect_outline(box.x, box.y, box.w, box.h, border);
    const art = self.art orelse return;
    var img_opt: ?*const image_mod.Image = null;
    var frame_idx: u32 = 0;
    var mirror = false;
    if (art.look_named(name)) |look| {
        img_opt = &art.images[look.image];
        const shown = Shown{ .image = look.image, .animations = look.animations, .mirror = look.mirror };
        const res = shown.posed(.{ .talk = talking }, self.animation_clock);
        frame_idx = res.frame;
        mirror = res.mirror;
    } else {
        for (art.images) |*img| {
            if (std.mem.eql(u8, img.name, name)) {
                img_opt = img;
                break;
            }
        }
    }
    const img = img_opt orelse return;
    const fw: i32 = @intCast(img.frame_width);
    const fh: i32 = @intCast(img.frame_height);
    const avail_w = @max(1, box.w - 4);
    const avail_h = @max(1, box.h - 4);
    const dw = if (fw * avail_h >= fh * avail_w) avail_w else @max(1, @divTrunc(avail_h * fw, fh));
    const dh = if (fw * avail_h >= fh * avail_w) @max(1, @divTrunc(avail_w * fh, fw)) else avail_h;
    const dx = box.x + @divTrunc(box.w - dw, 2);
    const dy = box.y + @divTrunc(box.h - dh, 2);
    if (self.canvas) |*cv| {
        cv.draw_image_scaled(img, frame_idx, dx, dy, dw, dh, mirror, null);
    }
}

test "P69-04 / D-330: Portrait renders close-up inset in dialogue and beat panels without affecting message band checks" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();

    const teal = image_mod.Pixel{ .r = 20, .g = 180, .b = 170, .a = 255 };
    const coral = image_mod.Pixel{ .r = 220, .g = 90, .b = 70, .a = 255 };
    const px = [_]image_mod.Pixel{
        teal,  teal,  teal,  teal,  teal,  teal,  teal,  teal,
        teal,  coral, coral, coral, coral, coral, coral, teal,
        teal,  coral, coral, coral, coral, coral, coral, teal,
        teal,  coral, coral, coral, coral, coral, coral, teal,
        teal,  coral, coral, coral, coral, coral, coral, teal,
        teal,  coral, coral, coral, coral, coral, coral, teal,
        teal,  coral, coral, coral, coral, coral, coral, teal,
        teal,  teal,  teal,  teal,  teal,  teal,  teal,  teal,
    };
    const img = image_mod.Image{
        .name = "ElderFace",
        .width = 8,
        .height = 8,
        .frame_width = 8,
        .frame_height = 8,
        .pixels = &px,
    };
    const art = image_mod.Art{ .images = &.{img} };
    win.set_art(&art);

    const elder = EntityId.from_int(42);
    var frame = std.mem.zeroes(RenderFrame);
    frame.portrait_count = 1;
    frame.portraits[0] = .{ .entity = elder, .speaker_len = 5, .len = 9 };
    @memcpy(frame.portraits[0].speaker[0..5], "Elder");
    @memcpy(frame.portraits[0].name[0..9], "ElderFace");

    // 1. Click-through beat panel renders portrait pixel art on the left inside the box.
    win.queue_message("Elder", "Listen to the notes.");
    win.render_frame(&frame, false);
    const cv = win.canvas.?;
    const beat_panel = lift_panel(get_message_panel_inset(win.messages.front().?, win.messages.hint(), 1280, 720, false, DIALOGUE_PORTRAIT_PX), win.log_reserve());
    const cx = beat_panel.rect.x + 12 + @divTrunc(DIALOGUE_PORTRAIT_PX, 2);
    const cy = beat_panel.rect.y + 12 + @divTrunc(DIALOGUE_PORTRAIT_PX, 2);
    const mid = cv.get_pixel(cx, cy);
    try testing.expectEqual(@as(u8, coral.r), mid.r);
    try testing.expectEqual(@as(u8, coral.g), mid.g);
    _ = win.messages.advance();

    // 2. Branching choice balloon syncs Portrait, renders inset, and keeps choice hit-tests aligned.
    frame.dialogue.active = true;
    frame.dialogue.revision = 1;
    frame.dialogue.speaker = elder;
    frame.dialogue.speaker_name_len = 5;
    @memcpy(frame.dialogue.speaker_name[0..5], "Elder");
    frame.dialogue.prompt_len = 5;
    @memcpy(frame.dialogue.prompt[0..5], "Well?");
    frame.dialogue.choice_count = 1;
    frame.dialogue.choice_lens[0] = 4;
    @memcpy(frame.dialogue.choices[0][0..4], "Ask.");

    win.sync_dialogue_balloon(&frame);
    win.render_frame(&frame, false);
    const dpanel = win.dialogue_panel_for(&win.active_balloon.?);
    try testing.expectEqual(DIALOGUE_PORTRAIT_PX, dpanel.layout.inset_w);
    const dc_x = dpanel.rect.x + 12 + @divTrunc(DIALOGUE_PORTRAIT_PX, 2);
    const dc_y = dpanel.rect.y + 12 + @divTrunc(DIALOGUE_PORTRAIT_PX, 2);
    try testing.expectEqual(@as(u8, coral.r), cv.get_pixel(dc_x, dc_y).r);
    try testing.expectEqual(@as(?u8, null), hit_test_dialogue_panel(dc_x, dpanel.rect.y + dpanel.layout.choice_top[0] + 4, &win.active_balloon.?, &dpanel));
    try testing.expectEqual(@as(?u8, 0), hit_test_dialogue_panel(dpanel.rect.x + dpanel.layout.text_x + 4, dpanel.rect.y + dpanel.layout.choice_top[0] + 4, &win.active_balloon.?, &dpanel));
}

/// Whether a frame drew any string starting with `prefix` (D-333).
fn drew_text_starting(probe: *const canvas_mod.TextProbe, prefix: []const u8) bool {
    for (probe.draws[0..probe.count]) |d| {
        if (std.mem.startsWith(u8, d.get_text(), prefix)) return true;
    }
    return false;
}

test "D-334: the command bar sits under the verb bar and shows its help as placeholder text" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer win.deinit();
    var probe = canvas_mod.TextProbe{};
    win.canvas.?.text_probe = &probe;
    defer win.canvas.?.text_probe = null;
    var frame = std.mem.zeroes(RenderFrame);
    win.enable_command_bar(true);
    const bar = get_command_bar_rect(win.width, win.height);
    try testing.expect(bar.y > bar_band_top(win.height) + BAR_BAND_H);
    try testing.expect(bar.y + bar.h <= win.height);

    // Empty: the help shows dimmed inside the box, and no separate help line is drawn.
    win.render_frame(&frame, false);
    try testing.expect(drew_text_starting(&probe, COMMAND_PLACEHOLDER[0..20]));
    try testing.expect(!drew_text_starting(&probe, "[Enter]"));
    for (probe.draws[0..probe.count]) |d| {
        if (std.mem.startsWith(u8, d.get_text(), COMMAND_PLACEHOLDER[0..20])) try testing.expect(d.y >= bar.y and d.y + d.h <= bar.y + bar.h);
    }

    // Typing replaces the placeholder with the command.
    win.command_bar_focused = true;
    win.command_bar_text("look");
    probe.count = 0;
    win.render_frame(&frame, false);
    try testing.expect(drew_text_starting(&probe, "> look_"));
    try testing.expect(!drew_text_starting(&probe, COMMAND_PLACEHOLDER[0..20]));

    // The developer HUD's key help gives the strip to the bar.
    win.set_dev_hud(true, true);
    probe.count = 0;
    win.render_frame(&frame, false);
    try testing.expect(!drew_text_starting(&probe, "[Click]"));
}

test "D-333: the player HUD hides the status line, timeline, help footer, and log; F8 shows them" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(std.testing.io, 1280, 720);
    defer win.deinit();
    var probe = canvas_mod.TextProbe{};
    win.canvas.?.text_probe = &probe;
    defer win.canvas.?.text_probe = null;
    var frame = std.mem.zeroes(RenderFrame);
    frame.max_history_tick = 3;

    win.set_dev_hud(false, false);
    win.set_cue_banner("The valve hisses.", 0);
    // A reply opens a box when the log is hidden; the window's own chatter never does.
    try testing.expect(win.messages.pending());
    _ = win.messages.advance();
    win.notice_log("Walking to Rail...", 0);
    try testing.expect(!win.messages.pending());
    win.render_frame(&frame, false);
    try testing.expect(!drew_text_starting(&probe, "BeSpoke Engine"));
    try testing.expect(!drew_text_starting(&probe, "TIMELINE"));
    try testing.expect(!drew_text_starting(&probe, "[Click]"));
    try testing.expect(!drew_text_starting(&probe, "The valve hisses."));
    // The log still keeps every line for when it is shown.
    try testing.expectEqualStrings("Walking to Rail...", win.log_line(win.log_count - 1));

    win.toggle_dev_hud();
    try testing.expect(win.dev_hud and win.log_visible);
    probe.count = 0;
    win.render_frame(&frame, false);
    try testing.expect(drew_text_starting(&probe, "BeSpoke Engine"));
    try testing.expect(drew_text_starting(&probe, "TIMELINE"));
    try testing.expect(drew_text_starting(&probe, "[Click]"));
    try testing.expect(drew_text_starting(&probe, "The valve hisses."));
    // With the log shown, a reply goes to the log and opens no box.
    win.set_cue_banner("Nothing happens.", 0);
    try testing.expect(!win.messages.pending());

    // A `speech: log` game keeps its log under the player HUD.
    win.set_dev_hud(false, true);
    try testing.expect(!win.dev_hud and win.log_visible);
    win.toggle_dev_hud();
    win.toggle_dev_hud();
    try testing.expect(win.log_visible);
}

test "P74-17 / D-366: the desktop log marks a cut line and logs a dropped message" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();
    win.log_only(&@as([700]u8, @splat('l')));
    const line = win.log_line(win.log_count - 1);
    try testing.expectEqual(text_limits.LOG_LINE, line.len);
    try testing.expect(std.mem.endsWith(u8, line, "..."));
    for (0..text_limits.MESSAGE_QUEUE) |_| win.queue_message("Rival", "En garde.");
    win.queue_or_log("Rival", "Too slow.");
    try testing.expectEqual(@as(u32, 1), win.messages.dropped);
    try testing.expectEqualStrings("Rival: Too slow.", win.log_line(win.log_count - 1));
}

test "P74-18 / D-367: the desktop panel shows a prompt's heading on its own row" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();
    win.show_dialogue_headed(.none, .{ .x = 0, .y = 0 }, "Pilot", "Night Shift", "Which call first?", &.{ "The first.", "The second." });
    const panel = get_dialogue_panel(&win.active_balloon.?, 1280, 720, false);
    const rows = panel.layout.slice();
    try testing.expectEqual(dialogue_panel.RowKind.heading, rows[1].kind);
    try testing.expectEqualStrings("Night Shift", rows[1].text);
    try testing.expectEqualStrings("Which call first?", rows[2].text);
}

test "P74-19 / D-368: the player's status line takes the HUD band only when the frame has one" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();
    win.dev_hud = false;
    const frame = try testing.allocator.create(RenderFrame);
    defer testing.allocator.destroy(frame);
    frame.* = std.mem.zeroes(RenderFrame);
    const rgb = struct {
        fn at(w: *DisplayWindow, x: i32, y: i32) [3]u8 {
            const i: usize = @intCast((y * 1280 + x) * 4);
            return w.canvas.?.pixels[i..][0..3].*;
        }
    };
    win.render_frame(frame, false);
    const bare = rgb.at(&win, 1000, 4);
    const line = "REP 7 | MASK 3";
    @memcpy(frame.status[0..line.len], line);
    frame.status_len = line.len;
    win.render_frame(frame, false);
    try testing.expect(!std.mem.eql(u8, &bare, &rgb.at(&win, 1000, 4)));
    // The band ends at row 48; the stage below is untouched.
    try testing.expectEqual(rgb.at(&win, 1000, 60), blk: {
        frame.status_len = 0;
        win.render_frame(frame, false);
        break :blk rgb.at(&win, 1000, 60);
    });
}

test "P74-30 / D-376: cards sit on the stage's bottom edge, or in its middle for cards: centred" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();
    win.show_dialogue_headed(.none, .{ .x = 0, .y = 0 }, "Pilot", "Night Shift", "Which call first?", &.{ "The first.", "The second." });
    const bottom = win.dialogue_panel_for(&win.active_balloon.?).rect;
    win.cards_centred = true;
    const centred = win.dialogue_panel_for(&win.active_balloon.?).rect;
    try testing.expectEqual(bottom.x, centred.x);
    try testing.expectEqual(@divTrunc(720 - centred.h, 2), centred.y);
    try testing.expect(centred.y < bottom.y);
    // A card too tall to centre clear of the log and bars sits no lower than on the bottom edge.
    const tall = DialoguePanel{ .rect = .{ .x = 0, .y = 0, .w = 100, .h = 600 }, .layout = undefined, .scrollbar_w = 0 };
    try testing.expectEqual(win.place_card(tall).rect.y, @max(76, @min(60, lift_panel(tall, win.log_reserve()).rect.y)));
}

test "P74-24 / D-377: the log breaks a line at its newline and skips empty rows; a box keeps them" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();
    win.log_only("Fine.\n\n\n Not fine.");
    var rows: [LOG_ROWS]LogRow = undefined;
    try testing.expectEqual(@as(usize, 2), win.log_rows(&rows));
    try testing.expectEqualStrings("Fine.", rows[0].text);
    try testing.expectEqualStrings("Not fine.", rows[1].text);
    win.queue_message("", "Fine.\n\n Not fine.");
    const panel = get_message_panel(win.messages.front().?, 1280, 720, false);
    try testing.expectEqualStrings("Fine.", panel.layout.rows[0].text);
    try testing.expectEqualStrings("", panel.layout.rows[1].text);
    try testing.expectEqualStrings("Not fine.", panel.layout.rows[2].text);
}

test "P74-29 / D-379: a fading log fades ten seconds after its newest line, and L hides it for boxes" {
    const testing = std.testing;
    var win = try DisplayWindow.init_offscreen(testing.io, 1280, 720);
    defer win.deinit();
    const frame = try testing.allocator.create(RenderFrame);
    defer testing.allocator.destroy(frame);
    frame.* = std.mem.zeroes(RenderFrame);
    const Look = struct {
        fn at(w: *DisplayWindow, f: *const RenderFrame, clock: u64) [3]u8 {
            w.animation_clock = clock;
            w.render_frame(f, false);
            const i: usize = @intCast(((w.log_bottom() - 3) * 1280 + 900) * 4);
            return w.canvas.?.pixels[i..][0..3].*;
        }
    };
    win.set_dev_hud(false, true);
    const bare = Look.at(&win, frame, 0);
    win.set_cue_banner("The tide turns.", 0);
    const shown = Look.at(&win, frame, 100);
    try testing.expect(!std.mem.eql(u8, &bare, &shown));
    // Without `log: fades` it stays, and L does nothing.
    try testing.expectEqual(shown, Look.at(&win, frame, 5000));
    win.toggle_log();
    try testing.expect(win.log_visible);

    win.set_log_fades(true);
    win.set_cue_banner("The tide turns.", 0);
    try testing.expectEqual(shown, Look.at(&win, frame, 6000));
    try testing.expectEqual(shown, Look.at(&win, frame, 6000 + LOG_SHOW_FRAMES));
    const reserve = win.log_reserve();
    const half = Look.at(&win, frame, 6000 + LOG_SHOW_FRAMES + LOG_FADE_FRAMES / 2);
    try testing.expect(!std.mem.eql(u8, &half, &shown) and !std.mem.eql(u8, &half, &bare));
    try testing.expectEqual(bare, Look.at(&win, frame, 6000 + LOG_SHOW_FRAMES + LOG_FADE_FRAMES));
    try testing.expectEqual(reserve, win.log_reserve());
    // A faded log takes lines, not boxes, and a line brings it back; so does L.
    win.set_cue_banner("The tide turns.", 0);
    try testing.expect(!win.messages.pending());
    try testing.expectEqual(shown, Look.at(&win, frame, 7000));
    _ = Look.at(&win, frame, 9000);
    win.toggle_log();
    try testing.expect(!win.log_hidden);
    try testing.expectEqual(shown, Look.at(&win, frame, 9001));
    // Hidden, a reply opens a box and the log stays away until L.
    win.toggle_log();
    try testing.expect(win.log_hidden and !win.log_visible);
    win.set_cue_banner("A gull lands.", 0);
    try testing.expect(win.messages.pending() and !win.log_visible);
    // The developer HUD shows the log over the player's choice, and gives it back.
    win.toggle_dev_hud();
    try testing.expect(win.log_visible);
    win.toggle_dev_hud();
    try testing.expect(!win.log_visible);
    win.toggle_log();
    try testing.expect(win.log_visible);
    // With a command bar L brings back a faded or hidden log and never hides one (D-389).
    win.enable_command_bar(true);
    win.log_key();
    try testing.expect(win.log_visible and !win.log_hidden);
    win.toggle_log();
    try testing.expect(win.log_hidden);
    win.log_key();
    try testing.expect(win.log_visible and win.log_opacity() == 255);
    win.enable_command_bar(false);
    win.log_key();
    try testing.expect(win.log_hidden);
    win.log_key();
    try testing.expect(win.log_visible);
    // An ended game keeps its last words up, whole, however long ago they came (P76-06).
    win.set_cue_banner("The tide turns.", 0);
    try testing.expectEqual(shown, Look.at(&win, frame, 20_000));
    try testing.expectEqual(bare, Look.at(&win, frame, 30_000));
    win.menu.over = true;
    try testing.expectEqual(shown, Look.at(&win, frame, 30_001));
}

test "P76-04: a text-first game's Help says to type, and nothing about clicks and keys" {
    var window = try DisplayWindow.init_offscreen(std.testing.io, 800, 480);
    defer window.deinit();
    var keys: [8]phrase_mod.Key = undefined;
    try std.testing.expectEqualSlices(phrase_mod.Key, &.{ .help_walk, .help_click, .help_verb, .help_choose, .help_menu }, window.help_keys(&keys));
    // A log that fades needs its key said, unless the script has the key (P76-06).
    window.set_log_fades(true);
    try std.testing.expectEqualSlices(phrase_mod.Key, &.{ .help_walk, .help_click, .help_verb, .help_choose, .help_log, .help_menu }, window.help_keys(&keys));
    window.menu.buttons = &.{.{ .cue = "Lifts", .key = 'L', .label = "Lift" }};
    try std.testing.expectEqual(@as(usize, 5), window.help_keys(&keys).len);
    window.show_stage_chrome = false;
    try std.testing.expectEqualSlices(phrase_mod.Key, &.{.help_typed}, window.help_keys(&keys));
}
