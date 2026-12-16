const std = @import("std");
const ListWriter = @import("list_writer.zig").ListWriter;
const world_mod = @import("world.zig");
const spatial_mod = @import("spatial.zig");
const vm_mod = @import("vm.zig");
const dice_mod = @import("dice.zig");
const hypervisor_mod = @import("hypervisor.zig");
const temporal_mod = @import("temporal_snapshot.zig");
const MAX_BYTECODE_LEN = @import("bytecode.zig").MAX_BYTECODE_LEN;

pub const World = world_mod.World;
pub const EntityId = world_mod.EntityId;
pub const SpatialSystem = spatial_mod.SpatialSystem;
pub const WaypointId = spatial_mod.WaypointId;
pub const MotorAgent = spatial_mod.MotorAgent;
pub const VM = vm_mod.VM;
pub const TemporalHypervisor = hypervisor_mod.TemporalHypervisor;
pub const Fiber = vm_mod.Fiber;
pub const FiberState = vm_mod.FiberState;
pub const FiberStateTag = vm_mod.FiberStateTag;
pub const InterruptFrame = vm_mod.InterruptFrame;

/// The 1.0 save format (P48-17, D-174, D-187): `BSV1`, format 1, a CRC32, and the payload: the
/// metadata and the program identity (D-162), the temporal flag and envelope, the world, the
/// walking agents, and the VM with its fibers, rule edges, dice (D-168), and `when each` rows
/// (D-186). The u32 after the magic is the layout version: version 1 is the 1.0 layout, and
/// version 2 adds each fiber's hyper-temporal flag and routine entry (D-236), and version 3
/// adds each walking agent's spot past its last mark (D-282), and version 4 the turns of a
/// walk across the floor (D-285), and version 6 whether a walk brings its walker over to act
/// (D-220, so its end is no arrival). A later 1.x adds
/// versions and reads every earlier one; 1.0 reads no save written before it.
pub const SAVE_MAGIC = [4]u8{ 'B', 'S', 'V', '1' };
/// The magic of saves written before 1.0, which 1.0 does not read (D-174).
pub const PRE_1_0_SAVE_MAGIC = [4]u8{ 'B', 'S', 'A', 'V' };
pub const SAVE_VERSION: u32 = 6;
pub const MIN_SAVE_VERSION: u32 = 1;

/// Number of user-addressable save slots (1..8), plus slot 0 reserved for Quick-Save (P17-02, D-020).
pub const MAX_SLOTS: u8 = 8;
pub const QUICKSAVE_SLOT: u8 = 0;

/// Miniature graphical thumbnail dimensions stored in every save header (16x12 RGB332 = 192 bytes).
pub const THUMB_WIDTH: usize = 16;
pub const THUMB_HEIGHT: usize = 12;
pub const THUMB_SIZE: usize = THUMB_WIDTH * THUMB_HEIGHT;

/// Upper bound on save payload allocation at untrusted disk boundary (SECURITY.md).
pub const MAX_SAVE_PAYLOAD_SIZE: u32 = 32 * 1024 * 1024;

/// The most fibers a save may restore (D-236). Spawning stops at `MAX_FIBERS` (P39-02), but D-106
/// keeps a save that holds more readable, so this ceiling is generous rather than the spawn cap:
/// a fiber writes its whole stack into the payload, which bounds a real save far below it.
pub const MAX_RESTORE_FIBERS: u32 = 8 * @as(u32, @intCast(vm_mod.MAX_FIBERS));
/// The most rules a save may restore. Each is one payload byte, but the reader stages a table per
/// rule, so an untrusted count would multiply into memory many times over (D-236).
pub const MAX_RESTORE_RULES: u32 = 65_536;
/// The most walking agents a save may restore. Each brings a path of up to 65,535 waypoints.
pub const MAX_RESTORE_AGENTS: u32 = 65_536;

/// Which compiled program wrote a save (P48-08, D-162): a fingerprint of its build and the
/// script's declared `save version`. A zero fingerprint means unknown, as in saves written
/// before version 3 or by a host that passed no program; such saves load unchecked.
pub const ProgramIdentity = struct {
    fingerprint: u64 = 0,
    save_version: u32 = 0,

    pub fn known(self: ProgramIdentity) bool {
        return self.fingerprint != 0;
    }
};

/// The refusal a player reads when a save comes from another build of the game (D-162).
pub fn format_build_mismatch(buf: []u8, saved: ProgramIdentity, current: ProgramIdentity) []const u8 {
    return std.fmt.bufPrint(buf, "this save is from save version {d} of the game (build {x:0>8}); this build is save version {d} (build {x:0>8}) and cannot load it", .{
        saved.save_version,
        @as(u32, @truncate(saved.fingerprint >> 32)),
        current.save_version,
        @as(u32, @truncate(current.fingerprint >> 32)),
    }) catch "this save is from another build of the game";
}

pub const SaveError = error{
    /// The save was written by a different build of the game, and the builds' save versions do
    /// not make it loadable (D-162). Nothing was restored.
    SaveFromOtherBuild,
    /// The builds declare the same save version, but a saved fact cannot be placed in this one:
    /// its relation has no known object kind, or changed type or kind (D-178). Nothing was
    /// restored.
    SaveNotTranslatable,
    InvalidSaveMagic,
    /// The save was written by a BeSpoke before 1.0 (D-174).
    SaveFromBeforeOne,
    UnsupportedSaveVersion,
    ChecksumMismatch,
    SavePayloadTooLarge,
    InvalidSlotId,
    EmptySlot,
    CorruptedSaveUnrecoverable,
    MissingTemporalState,
    InvalidTemporalState,
};

/// Formats the actionable diagnostic for a save schema outside this engine's supported range
/// (P38-02, D-106). Save loaders still return `UnsupportedSaveVersion` for programmatic handling.
pub fn format_unsupported_version(buf: []u8, found: u32) []const u8 {
    if (MIN_SAVE_VERSION == SAVE_VERSION) return std.fmt.bufPrint(buf, "unsupported .sav format version {d}; this engine reads version {d}", .{ found, SAVE_VERSION }) catch "unsupported .sav format version";
    return std.fmt.bufPrint(buf, "unsupported .sav format version {d}; this engine supports versions {d} through {d}", .{
        found,
        MIN_SAVE_VERSION,
        SAVE_VERSION,
    }) catch "unsupported .sav format version";
}

/// Reads only the version field from an in-memory save envelope. Integrity and payload checks
/// remain the responsibility of `inspect_save_stream` and the restore functions.
pub fn version_from_bytes(bytes: []const u8) ?u32 {
    if (bytes.len < 8 or !std.mem.eql(u8, bytes[0..4], &SAVE_MAGIC)) return null;
    return std.mem.readInt(u32, bytes[4..8], .little);
}

/// Packs 8-bit R, G, B channels into a compact 1-byte RGB332 pixel (P17-01).
pub fn pack_rgb332(r: u8, g: u8, b: u8) u8 {
    return (r & 0xE0) | ((g & 0xE0) >> 3) | (b >> 6);
}

/// Unpacks a 1-byte RGB332 pixel back into 8-bit R, G, B channels (P17-01).
pub fn unpack_rgb332(pixel: u8) struct { r: u8, g: u8, b: u8 } {
    const r3: u16 = (pixel >> 5) & 0x07;
    const g3: u16 = (pixel >> 2) & 0x07;
    const b2: u16 = pixel & 0x03;
    return .{
        .r = @intCast((r3 * 255) / 7),
        .g = @intCast((g3 * 255) / 7),
        .b = @intCast((b2 * 255) / 3),
    };
}

/// Actor coordinate preview entry stored inside the save metadata header (P17-01).
pub const SaveActorPreview = struct {
    entity_id: u32 = 0,
    x: i32 = 0,
    y: i32 = 0,
    name: [24]u8 = @as([24]u8, @splat(0)),
    name_len: u8 = 0,

    pub fn get_name(self: *const SaveActorPreview) []const u8 {
        return self.name[0..self.name_len];
    }
};

/// Metadata header and frame snapshot summary for a save slot (P17-01, D-020).
pub const SaveMetadata = struct {
    version: u32 = SAVE_VERSION,
    slot_id: u8 = 0,
    current_tick: u64 = 0,
    playtime_secs: u64 = 0,
    timestamp: i64 = 0,
    fact_count: u32 = 0,
    entity_count: u32 = 0,
    scene_id: u32 = 0,
    scene_name: [32]u8 = @as([32]u8, @splat(0)),
    scene_name_len: u8 = 0,
    description: [64]u8 = @as([64]u8, @splat(0)),
    description_len: u8 = 0,
    actor_count: u8 = 0,
    actors: [8]SaveActorPreview = @as([8]SaveActorPreview, @splat(.{})),
    thumbnail: [THUMB_SIZE]u8 = @as([THUMB_SIZE]u8, @splat(0)),
    /// The program that wrote the save (version 3); unknown for older saves.
    program: ProgramIdentity = .{},
    /// Set by a load from another build with the same save version (D-162): facts were
    /// translated by name, no routine was restored, and the host must restart them
    /// (`host.restart_routines`). Never written to a file.
    routines_restarted: bool = false,

    pub fn get_scene_name(self: *const SaveMetadata) []const u8 {
        if (self.scene_name_len == 0) return "Default Stage";
        return self.scene_name[0..self.scene_name_len];
    }

    pub fn get_description(self: *const SaveMetadata) []const u8 {
        return self.description[0..self.description_len];
    }
};

pub const SaveOptions = struct {
    slot_id: u8 = 1,
    playtime_secs: u64 = 0,
    timestamp: ?i64 = null,
    description: []const u8 = "",
    scene_override: ?[]const u8 = null,
    thumbnail: ?*const ThumbnailPainter = null,
    /// The running program, recorded so a later load can tell whether it is the same build.
    program: ProgramIdentity = .{},
};

/// How a game colours its save thumbnails (P32-03d, D-041). Both callbacks return an RGB332
/// colour (`pack_rgb332`), or null for the engine's neutral default.
pub const ThumbnailPainter = struct {
    /// The backdrop pixel at (x, y) of a 16x12 thumbnail for a scene.
    backdrop: ?*const fn (scene_name: []const u8, x: usize, y: usize) ?u8 = null,
    /// The dot colour of an actor.
    actor: ?*const fn (name: []const u8) ?u8 = null,
};

/// Generates a 16x12 RGB332 miniature frame snapshot from active scene and spatial state (P17-01).
/// Without a painter the backdrop is a neutral two-tone stage and actors are gold dots.
pub fn generate_thumbnail(
    world: *const World,
    spatial: ?*const SpatialSystem,
    scene_name: []const u8,
    painter: ?*const ThumbnailPainter,
) [THUMB_SIZE]u8 {
    var thumb: [THUMB_SIZE]u8 = undefined;
    const backdrop = if (painter) |p| p.backdrop else null;
    const actor_colour = if (painter) |p| p.actor else null;

    var y: usize = 0;
    while (y < THUMB_HEIGHT) : (y += 1) {
        var x: usize = 0;
        while (x < THUMB_WIDTH) : (x += 1) {
            const custom = if (backdrop) |paint| paint(scene_name, x, y) else null;
            thumb[y * THUMB_WIDTH + x] = custom orelse if (y < 6) pack_rgb332(34, 38, 48) else pack_rgb332(52, 56, 66);
        }
    }

    // Plot spatial actors onto the thumbnail
    if (spatial) |sp| {
        var it = sp.agents.iterator();
        while (it.next()) |entry| {
            const agent = entry.value_ptr;
            // Map world x in [-10..50] to [2..13], world y in [-12..12] to [3..9]
            const clamped_x = std.math.clamp(agent.pos.x + 10, 0, 60);
            const clamped_y = std.math.clamp(agent.pos.y + 12, 0, 24);
            const tx: usize = @intCast(2 + @divTrunc(clamped_x * 11, 60));
            const ty: usize = @intCast(3 + @divTrunc(clamped_y * 6, 24));

            var actor_col = pack_rgb332(250, 204, 21); // Default gold dot
            if (actor_colour) |colour| {
                if (world.get_entity_name(agent.entity)) |ename| {
                    if (colour(ename)) |col| actor_col = col;
                }
            }

            if (ty < THUMB_HEIGHT and tx < THUMB_WIDTH) {
                thumb[ty * THUMB_WIDTH + tx] = actor_col;
            }
        }
    }

    return thumb;
}

fn write_fiber_state(writer: anytype, state: FiberState) !void {
    switch (state) {
        .ready => {
            try writer.writeByte(0);
            try writer.writeInt(u64, 0, .little);
        },
        .waiting_ticks => |target_tick| {
            try writer.writeByte(1);
            try writer.writeInt(u64, target_tick, .little);
        },
        .waiting_cond => |cond_pc| {
            try writer.writeByte(2);
            try writer.writeInt(u64, cond_pc, .little);
        },
        .waiting_motor => |entity| {
            try writer.writeByte(3);
            try writer.writeInt(u64, entity.to_int(), .little);
        },
        .halted => {
            try writer.writeByte(4);
            try writer.writeInt(u64, 0, .little);
        },
        .paused => {
            try writer.writeByte(5);
            try writer.writeInt(u64, 0, .little);
        },
        .waiting_dialogue => {
            // The open set itself is World facts (P32-30); the fiber only needs its tag back.
            // Loading calls `VM.sync_dialogue` to keep this wait only if those facts survive.
            try writer.writeByte(6);
            try writer.writeInt(u64, 0, .little);
        },
    }
}

fn read_fiber_state(reader: anytype) !FiberState {
    const tag = try reader.takeByte();
    const val = try reader.takeInt(u64, .little);
    return switch (tag) {
        0 => FiberState{ .ready = {} },
        1 => FiberState{ .waiting_ticks = val },
        2 => blk: {
            // The cap is the bytecode ceiling (D-355, amending D-189 point 3): a far program's
            // condition block may sit past 64 KiB. The PC is checked against the loaded chunk
            // in `read_vm_state`.
            if (val > MAX_BYTECODE_LEN) return SaveError.InvalidTemporalState;
            break :blk FiberState{ .waiting_cond = @intCast(val) };
        },
        3 => blk: {
            if (val > std.math.maxInt(u32)) return SaveError.InvalidTemporalState;
            break :blk FiberState{ .waiting_motor = EntityId.from_int(@intCast(val)) };
        },
        4 => FiberState{ .halted = {} },
        5 => FiberState{ .paused = {} },
        6 => FiberState{ .waiting_dialogue = {} },
        else => error.InvalidSaveMagic,
    };
}

fn serialize_metadata(writer: anytype, meta: *const SaveMetadata) !void {
    try writer.writeInt(u32, meta.version, .little);
    try writer.writeByte(meta.slot_id);
    try writer.writeInt(u64, meta.current_tick, .little);
    try writer.writeInt(u64, meta.playtime_secs, .little);
    try writer.writeInt(i64, meta.timestamp, .little);
    try writer.writeInt(u32, meta.fact_count, .little);
    try writer.writeInt(u32, meta.entity_count, .little);
    try writer.writeInt(u32, meta.scene_id, .little);
    try writer.writeByte(meta.scene_name_len);
    try writer.writeAll(&meta.scene_name);
    try writer.writeByte(meta.description_len);
    try writer.writeAll(&meta.description);
    try writer.writeByte(meta.actor_count);
    for (0..8) |i| {
        try writer.writeInt(u32, meta.actors[i].entity_id, .little);
        try writer.writeInt(i32, meta.actors[i].x, .little);
        try writer.writeInt(i32, meta.actors[i].y, .little);
        try writer.writeByte(meta.actors[i].name_len);
        try writer.writeAll(&meta.actors[i].name);
    }
    try writer.writeAll(&meta.thumbnail);
}

fn deserialize_metadata(reader: anytype) !SaveMetadata {
    var meta = SaveMetadata{};
    meta.version = try reader.takeInt(u32, .little);
    meta.slot_id = try reader.takeByte();
    meta.current_tick = try reader.takeInt(u64, .little);
    meta.playtime_secs = try reader.takeInt(u64, .little);
    meta.timestamp = try reader.takeInt(i64, .little);
    meta.fact_count = try reader.takeInt(u32, .little);
    meta.entity_count = try reader.takeInt(u32, .little);
    meta.scene_id = try reader.takeInt(u32, .little);
    meta.scene_name_len = @min(32, try reader.takeByte());
    try reader.readSliceAll(&meta.scene_name);
    meta.description_len = @min(64, try reader.takeByte());
    try reader.readSliceAll(&meta.description);
    meta.actor_count = @min(8, try reader.takeByte());
    for (0..8) |i| {
        meta.actors[i].entity_id = try reader.takeInt(u32, .little);
        meta.actors[i].x = try reader.takeInt(i32, .little);
        meta.actors[i].y = try reader.takeInt(i32, .little);
        meta.actors[i].name_len = @min(24, try reader.takeByte());
        try reader.readSliceAll(&meta.actors[i].name);
    }
    try reader.readSliceAll(&meta.thumbnail);
    return meta;
}

/// Builds a SaveMetadata struct from current simulation state (P17-01).
pub fn build_metadata(
    world: *const World,
    spatial: ?*const SpatialSystem,
    vm: ?*const VM,
    options: SaveOptions,
) SaveMetadata {
    var meta = SaveMetadata{
        .version = SAVE_VERSION,
        .slot_id = options.slot_id,
        .current_tick = world.current_tick,
        .playtime_secs = options.playtime_secs,
        // A save that reaches disk is stamped by `SaveManager`, which has an `Io` clock; an
        // in-memory checkpoint passes none and records 0 (P37-01).
        .timestamp = options.timestamp orelse 0,
        .fact_count = @intCast(world.fact_count()),
        .entity_count = @intCast(world.entity_names.items.len),
        .scene_id = 0,
    };

    var resolved_scene: []const u8 = "";
    if (options.scene_override) |so| {
        resolved_scene = so;
    } else if (vm) |v| {
        if (v.current_scene) |sc_id| {
            meta.scene_id = sc_id.to_int();
            if (world.get_entity_name(sc_id)) |sname| {
                resolved_scene = sname;
            }
        }
    }

    const slen: u8 = @intCast(@min(resolved_scene.len, meta.scene_name.len));
    @memcpy(meta.scene_name[0..slen], resolved_scene[0..slen]);
    meta.scene_name_len = slen;

    const dlen: u8 = @intCast(@min(options.description.len, meta.description.len));
    @memcpy(meta.description[0..dlen], options.description[0..dlen]);
    meta.description_len = dlen;

    if (spatial) |sp| {
        var a_count: u8 = 0;
        var it = sp.agents.iterator();
        while (it.next()) |entry| {
            if (a_count >= 8) break;
            const agent = entry.value_ptr;
            var preview = SaveActorPreview{
                .entity_id = agent.entity.to_int(),
                .x = agent.pos.x,
                .y = agent.pos.y,
            };
            if (world.get_entity_name(agent.entity)) |ename| {
                const nlen: u8 = @intCast(@min(ename.len, preview.name.len));
                @memcpy(preview.name[0..nlen], ename[0..nlen]);
                preview.name_len = nlen;
            }
            meta.actors[a_count] = preview;
            a_count += 1;
        }
        meta.actor_count = a_count;
    }

    meta.thumbnail = generate_thumbnail(world, spatial, meta.get_scene_name(), options.thumbnail);
    return meta;
}

/// Serializes a complete persistent save state (.sav) with metadata, CRC32 checksum, World, SpatialSystem, and VM (P17-01, D-020).
pub fn write_save_state(
    allocator: std.mem.Allocator,
    writer: anytype,
    world: *const World,
    spatial: ?*const SpatialSystem,
    vm: ?*const VM,
    options: SaveOptions,
) !SaveMetadata {
    return write_save_state_versioned(allocator, writer, world, spatial, vm, null, SAVE_VERSION, options);
}

/// Serializes a save that also carries the temporal hypervisor branch and countdown (P31-04, D-048).
pub fn write_save_state_with_temporal(
    allocator: std.mem.Allocator,
    writer: anytype,
    world: *const World,
    spatial: ?*const SpatialSystem,
    vm: ?*const VM,
    temporal: ?*const TemporalHypervisor,
    options: SaveOptions,
) !SaveMetadata {
    return write_save_state_versioned(allocator, writer, world, spatial, vm, temporal, SAVE_VERSION, options);
}

fn write_save_state_versioned(
    allocator: std.mem.Allocator,
    writer: anytype,
    world: *const World,
    spatial: ?*const SpatialSystem,
    vm: ?*const VM,
    temporal: ?*const TemporalHypervisor,
    version: u32,
    options: SaveOptions,
) !SaveMetadata {
    var meta = build_metadata(world, spatial, vm, options);
    meta.version = version;
    meta.program = options.program;

    var payload = std.array_list.Managed(u8).init(allocator);
    defer payload.deinit();
    var pw_list = ListWriter.init(&payload);
    const pw = &pw_list.writer;

    // 1. Metadata header block, then (version 3) the program identity, read before anything is
    // restored so a refused load changes nothing.
    try serialize_metadata(pw, &meta);
    {
        try pw.writeInt(u64, meta.program.fingerprint, .little);
        try pw.writeInt(u32, meta.program.save_version, .little);
    }

    // 2. Temporal hypervisor state (format version 2). It precedes the world so a reader can
    // decode and validate the branch before mutating the primary state.
    {
        if (temporal) |hypervisor| {
            var temporal_bytes = std.array_list.Managed(u8).init(allocator);
            defer temporal_bytes.deinit();
            var lw1 = ListWriter.init(&temporal_bytes);
            try temporal_mod.TemporalSnapshot.write(hypervisor, &lw1.writer);
            try pw.writeByte(1);
            try pw.writeInt(u32, @intCast(temporal_bytes.items.len), .little);
            try pw.writeAll(temporal_bytes.items);
        } else {
            try pw.writeByte(0);
        }
    }

    // 3. World relational arena snapshot
    try world.save_state(pw);

    // 4. Spatial motor agents, then 5. VM execution state
    try write_spatial_state(pw, spatial, version);
    try write_vm_state(pw, vm, version);

    // Compute CRC32 integrity checksum over the entire payload
    if (payload.items.len > MAX_SAVE_PAYLOAD_SIZE) return SaveError.SavePayloadTooLarge;
    const crc = std.hash.Crc32.hash(payload.items);
    const payload_len: u32 = @intCast(payload.items.len);

    // Write outer file envelope: magic (4B) + version (4B) + crc32 (4B) + payload_len (4B) + payload
    try writer.writeAll(&SAVE_MAGIC);
    try writer.writeInt(u32, version, .little);
    try writer.writeInt(u32, crc, .little);
    try writer.writeInt(u32, payload_len, .little);
    try writer.writeAll(payload.items);

    return meta;
}

/// The walking agents, as a save and a browser snapshot hold them: a presence byte, then each
/// agent's position, route, and progress. Version 3 adds each agent's spot (D-282): a presence
/// byte, then its world point. Version 4 adds the turns of a walk across the floor (D-285): a
/// count, the index of the next, then each world point. Version 5 adds the ticks waited
/// (D-291), and version 6 whether the walk brings the walker over to act (D-220).
pub fn write_spatial_state(pw: anytype, spatial: ?*const SpatialSystem, version: u32) !void {
    if (spatial) |sp| {
        try pw.writeByte(1);
        const agent_count: u32 = @intCast(sp.agents.count());
        try pw.writeInt(u32, agent_count, .little);

        var it = sp.agents.iterator();
        while (it.next()) |entry| {
            const agent = entry.value_ptr;
            try pw.writeInt(u32, agent.entity.to_int(), .little);
            try pw.writeInt(i32, agent.pos.x, .little);
            try pw.writeInt(i32, agent.pos.y, .little);
            try pw.writeInt(u16, agent.current_wp, .little);
            try pw.writeInt(u16, agent.target_wp orelse 0, .little);
            try pw.writeInt(u32, agent.speed, .little);
            try pw.writeByte(if (agent.is_moving) 1 else 0);
            try pw.writeByte(if (agent.arrived) 1 else 0);
            try pw.writeInt(u16, @intCast(agent.path_index), .little);
            if (agent.path) |p| {
                try pw.writeInt(u16, @intCast(p.len), .little);
                for (p) |wp_id| {
                    try pw.writeInt(u16, wp_id, .little);
                }
            } else {
                try pw.writeInt(u16, 0, .little);
            }
            if (version >= 3) {
                try pw.writeByte(if (agent.spot != null) 1 else 0);
                if (agent.spot) |spot| {
                    try pw.writeInt(i32, spot.x, .little);
                    try pw.writeInt(i32, spot.y, .little);
                }
            }
            if (version >= 4) {
                try pw.writeByte(agent.via_len);
                try pw.writeByte(agent.via_index);
                for (agent.via[0..agent.via_len]) |p| {
                    try pw.writeInt(i32, p.x, .little);
                    try pw.writeInt(i32, p.y, .little);
                }
            }
            if (version >= 5) try pw.writeByte(agent.waited);
            if (version >= 6) try pw.writeByte(@intFromBool(agent.to_act));
        }
    } else {
        try pw.writeByte(0);
    }

}

fn find_rule_index(rules: []const vm_mod.ReactiveRule, slot: u32) ?usize {
    const target_id = slot + 1;
    for (rules, 0..) |r, idx| {
        if (r.id == target_id) return idx;
    }
    return if (slot < rules.len) @intCast(slot) else null;
}

/// The VM's execution state, as a save and a browser snapshot hold it: the scene, every fiber
/// with its stack and interrupt frames, the rule edges, and the run's dice. Version 2 adds each
/// fiber's hyper-temporal flag and routine entry (D-236).
pub fn write_vm_state(pw: anytype, vm: ?*const VM, version: u32) !void {
    if (vm) |v| {
        // Queued weaves are not part of the save format. They exist only between `step_tick`
        // and the host's `dispatch_pending_weaves`; saving inside that window would drop them,
        // so refuse rather than lose a player action (D-029).
        if (v.pending_weaves.items.len > 0) return error.PendingWeavesNotDispatched;
        try pw.writeByte(1);
        const cur_scene_raw: u32 = if (v.current_scene) |sc| sc.to_int() else 0;
        try pw.writeInt(u32, cur_scene_raw, .little);
        try pw.writeInt(u32, v.next_fiber_id, .little);

        const fiber_count: u32 = @intCast(v.fibers.items.len);
        try pw.writeInt(u32, fiber_count, .little);
        for (v.fibers.items) |*f| {
            try pw.writeInt(u32, f.id, .little);
            try pw.writeInt(u32, f.owner.to_int(), .little);
            try pw.writeInt(u32, @intCast(f.pc), .little);
            try pw.writeInt(u16, @intCast(f.sp), .little);
            try pw.writeInt(u16, f.active_priority, .little);
            for (0..f.sp) |si| {
                try pw.writeInt(u32, f.stack[si], .little);
            }
            try write_fiber_state(pw, f.state);
            try pw.writeInt(u16, @intCast(f.local_base), .little);
            if (version >= 2) {
                // What makes `start` see the routine already running after a load (D-225, D-236).
                try pw.writeByte(@intFromBool(f.is_hyper_temporal));
                try pw.writeByte(@intFromBool(f.routine_entry != null));
                if (f.routine_entry) |entry| try pw.writeInt(u32, @intCast(entry), .little);
            }

            const int_depth: u16 = @intCast(f.interrupt_stack.items.len);
            try pw.writeInt(u16, int_depth, .little);
            for (f.interrupt_stack.items) |iframe| {
                try pw.writeInt(u32, @intCast(iframe.pc), .little);
                try pw.writeInt(u16, @intCast(iframe.sp), .little);
                try pw.writeInt(u16, iframe.priority, .little);
                try write_fiber_state(pw, iframe.state);
                try pw.writeInt(u16, @intCast(iframe.local_base), .little);
            }
        }

        const rule_count: u32 = @intCast(v.reactive_rules.items.len);
        try pw.writeInt(u32, rule_count, .little);
        // Write rule state in canonical registration order (`id` = 1..rule_count), because
        // `evaluate_reactive_rules` sorts `reactive_rules` in place by priority on tick 1.
        for (0..rule_count) |slot| {
            const idx = find_rule_index(v.reactive_rules.items, @intCast(slot)).?;
            try pw.writeByte(if (v.reactive_rules.items[idx].is_active) 1 else 0);
        }
        try v.dice.write(pw);
        {
            // Each rule's rows that hold now, so a load fires only rows that start after it.
            for (0..rule_count) |slot| {
                const idx = find_rule_index(v.reactive_rules.items, @intCast(slot)).?;
                const r = v.reactive_rules.items[idx];
                try pw.writeInt(u32, @intCast(r.rows.items.len), .little);
                for (r.rows.items) |row| {
                    var mask: u8 = 0;
                    for (row.values, 0..) |value, k| if (value != null) {
                        mask |= @as(u8, 1) << @intCast(k);
                    };
                    try pw.writeByte(mask);
                    for (row.values) |value| try pw.writeInt(u32, value orelse 0, .little);
                }
            }
        }
    } else {
        try pw.writeByte(0);
    }

}

/// Reads what `write_spatial_state` wrote for a save of `version` into `spatial`, or skips it
/// when there is none.
pub fn read_spatial_state(pr: anytype, spatial: ?*SpatialSystem, version: u32) !void {
    const has_spatial = try pr.takeByte();
    if (has_spatial != 0) {
        const agent_count = try pr.takeInt(u32, .little);
        if (agent_count > MAX_RESTORE_AGENTS) return SaveError.SavePayloadTooLarge;
        if (spatial) |sp| {
            var staged = std.array_list.Managed(MotorAgent).init(sp.allocator);
            defer {
                for (staged.items) |*ag| ag.deinit(sp.allocator);
                staged.deinit();
            }

            var ai: u32 = 0;
            while (ai < agent_count) : (ai += 1) {
                const ent_raw = try pr.takeInt(u32, .little);
                const px = try pr.takeInt(i32, .little);
                const py = try pr.takeInt(i32, .little);
                const cur_wp = try pr.takeInt(u16, .little);
                const target_wp_raw = try pr.takeInt(u16, .little);
                const speed = try pr.takeInt(u32, .little);
                const is_moving = (try pr.takeByte()) != 0;
                const arrived = (try pr.takeByte()) != 0;
                // `transition_actor` frees a route and leaves the index where the walk reached, so
                // an index past an empty route is a state the engine produces and is kept (D-236).
                const path_index = try pr.takeInt(u16, .little);
                const path_len = try pr.takeInt(u16, .little);

                const path_slice: ?[]WaypointId = if (path_len > 0) blk: {
                    const pbuf = try sp.allocator.alloc(WaypointId, path_len);
                    errdefer sp.allocator.free(pbuf);
                    for (0..path_len) |pi| {
                        pbuf[pi] = try pr.takeInt(u16, .little);
                    }
                    break :blk pbuf;
                } else null;
                errdefer if (path_slice) |pbuf| sp.allocator.free(pbuf);
                const spot = try read_spot(pr, version);
                const via = try read_via(pr, version);

                const ent = EntityId.from_int(ent_raw);
                try staged.append(.{
                    .entity = ent,
                    .pos = .{ .x = px, .y = py },
                    .current_wp = cur_wp,
                    .target_wp = if (target_wp_raw == 0) null else target_wp_raw,
                    .path = path_slice,
                    .path_index = path_index,
                    .speed = speed,
                    .is_moving = is_moving,
                    .arrived = arrived,
                    .spot = spot,
                    .via = via.points,
                    .via_len = via.len,
                    .via_index = via.index,
                    .waited = via.waited,
                    .to_act = via.to_act,
                });
            }

            if (sp.agents.capacity() < staged.items.len) {
                try sp.agents.ensureTotalCapacity(@intCast(@max(sp.agents.count(), staged.items.len)));
            }
            var old_it = sp.agents.valueIterator();
            while (old_it.next()) |ag| {
                ag.deinit(sp.allocator);
            }
            sp.agents.clearRetainingCapacity();
            for (staged.items) |ag| {
                const gop = sp.agents.getOrPutAssumeCapacity(ag.entity);
                if (gop.found_existing) {
                    var old = gop.value_ptr.*;
                    old.deinit(sp.allocator);
                }
                gop.value_ptr.* = ag;
            }
            staged.clearRetainingCapacity();
            // The restored walkers' routes were planned with the areas shut then; the next
            // reading of `AreaShut` learns the mask without replanning them (D-297).
            sp.forget_shut();
        } else {
            // Skip spatial section if caller did not pass a SpatialSystem
            var ai: u32 = 0;
            while (ai < agent_count) : (ai += 1) {
                _ = try pr.takeInt(u32, .little);
                _ = try pr.takeInt(i32, .little);
                _ = try pr.takeInt(i32, .little);
                _ = try pr.takeInt(u16, .little);
                _ = try pr.takeInt(u16, .little);
                _ = try pr.takeInt(u32, .little);
                _ = try pr.takeByte();
                _ = try pr.takeByte();
                _ = try pr.takeInt(u16, .little); // path index, which may pass a cleared route
                const path_len = try pr.takeInt(u16, .little);
                var pi: u16 = 0;
                while (pi < path_len) : (pi += 1) {
                    _ = try pr.takeInt(u16, .little);
                }
                _ = try read_spot(pr, version);
                _ = try read_via(pr, version);
            }
        }
    }
}

/// The turns of an agent's walk across the floor (D-285): absent before version 4; then a
/// count of at most `MotorAgent.MAX_VIA`, the index of the next turn, at most the count, and
/// each world point. From version 5, the ticks the walker has waited for someone in its way,
/// at most `MotorAgent.WAIT_TICKS` (D-291). From version 6, a byte 0 or 1: whether the walk
/// brings the walker over to act (D-220), so a restored one still ends without arriving.
const SavedVia = struct { points: [MotorAgent.MAX_VIA]spatial_mod.Point2D = @splat(.{ .x = 0, .y = 0 }), len: u8 = 0, index: u8 = 0, waited: u8 = 0, to_act: bool = false };

fn read_via(pr: anytype, version: u32) !SavedVia {
    var via: SavedVia = .{};
    if (version < 4) return via;
    via.len = try pr.takeByte();
    via.index = try pr.takeByte();
    if (via.len > MotorAgent.MAX_VIA or via.index > via.len) return SaveError.InvalidTemporalState;
    for (via.points[0..via.len]) |*p| p.* = .{ .x = try pr.takeInt(i32, .little), .y = try pr.takeInt(i32, .little) };
    if (version < 5) return via;
    via.waited = try pr.takeByte();
    if (via.waited > MotorAgent.WAIT_TICKS) return SaveError.InvalidTemporalState;
    if (version < 6) return via;
    via.to_act = switch (try pr.takeByte()) {
        0 => false,
        1 => true,
        else => return SaveError.InvalidTemporalState,
    };
    return via;
}

/// An agent's spot (D-282): absent before version 3; then a presence byte that is 0 or 1 and,
/// when 1, the point.
fn read_spot(pr: anytype, version: u32) !?spatial_mod.Point2D {
    if (version < 3) return null;
    return switch (try pr.takeByte()) {
        0 => null,
        1 => .{ .x = try pr.takeInt(i32, .little), .y = try pr.takeInt(i32, .little) },
        else => SaveError.InvalidTemporalState,
    };
}

/// Reads what `write_vm_state` wrote into `vm` for a save of `version`.
pub fn read_vm_state(pr: anytype, vm: ?*VM, version: u32) !void {
    const has_vm = try pr.takeByte();
    if (has_vm != 0) {
        const cur_scene_raw = try pr.takeInt(u32, .little);
        const next_fib_id = try pr.takeInt(u32, .little);
        const fiber_count = try pr.takeInt(u32, .little);
        if (fiber_count > MAX_RESTORE_FIBERS) return SaveError.SavePayloadTooLarge;

        if (vm) |v| {
            var staged_fibers = std.array_list.Managed(Fiber).init(v.allocator);
            defer {
                for (staged_fibers.items) |*f| f.deinit();
                staged_fibers.deinit();
            }

            var fi: u32 = 0;
            while (fi < fiber_count) : (fi += 1) {
                const fid = try pr.takeInt(u32, .little);
                const owner_raw = try pr.takeInt(u32, .little);
                const pc = try pr.takeInt(u32, .little);
                const code_len = v.chunk.code.items.len;
                if (code_len > 0 and pc > code_len) return SaveError.InvalidTemporalState;
                const sp_val = try pr.takeInt(u16, .little);
                if (sp_val > vm_mod.MAX_STACK) return SaveError.InvalidTemporalState;
                const active_prio = try pr.takeInt(u16, .little);

                var fib = Fiber.init(v.allocator, fid, EntityId.from_int(owner_raw), pc);
                errdefer fib.deinit();
                fib.sp = sp_val;
                fib.active_priority = active_prio;

                var si: u16 = 0;
                while (si < sp_val) : (si += 1) {
                    fib.stack[si] = try pr.takeInt(u32, .little);
                }
                fib.state = try read_fiber_state(pr);
                if (code_len > 0 and fib.state == .waiting_cond and fib.state.waiting_cond >= code_len) {
                    return SaveError.InvalidTemporalState;
                }
                fib.local_base = try pr.takeInt(u16, .little);
                if (fib.local_base > fib.sp) return SaveError.InvalidTemporalState;
                if (version >= 2) {
                    fib.is_hyper_temporal = (try pr.takeByte()) != 0;
                    if ((try pr.takeByte()) != 0) {
                        const entry = try pr.takeInt(u32, .little);
                        if (code_len > 0 and entry > code_len) return SaveError.InvalidTemporalState;
                        fib.routine_entry = entry;
                    }
                }

                const int_depth = try pr.takeInt(u16, .little);
                var ii: u16 = 0;
                while (ii < int_depth) : (ii += 1) {
                    const ipc = try pr.takeInt(u32, .little);
                    if (code_len > 0 and ipc > code_len) return SaveError.InvalidTemporalState;
                    const isp = try pr.takeInt(u16, .little);
                    if (isp > vm_mod.MAX_STACK) return SaveError.InvalidTemporalState;
                    const iprio = try pr.takeInt(u16, .little);
                    const istate = try read_fiber_state(pr);
                    if (code_len > 0 and istate == .waiting_cond and istate.waiting_cond >= code_len) {
                        return SaveError.InvalidTemporalState;
                    }
                    const ibase: u16 = try pr.takeInt(u16, .little);
                    if (ibase > isp) return SaveError.InvalidTemporalState;
                    try fib.interrupt_stack.append(InterruptFrame{
                        .pc = ipc,
                        .sp = isp,
                        .state = istate,
                        .priority = iprio,
                        .local_base = ibase,
                    });
                }

                try staged_fibers.append(fib);
            }

            const rule_count = try pr.takeInt(u32, .little);
            if (rule_count > MAX_RESTORE_RULES) return SaveError.SavePayloadTooLarge;
            var staged_active = std.array_list.Managed(bool).init(v.allocator);
            defer staged_active.deinit();
            var ri: u32 = 0;
            while (ri < rule_count) : (ri += 1) {
                try staged_active.append((try pr.takeByte()) != 0);
            }
            const staged_dice = try dice_mod.Dice.read(pr);

            const staged_per_rule = try v.allocator.alloc(std.ArrayListUnmanaged(world_mod.VariableBindings), v.reactive_rules.items.len);
            @memset(staged_per_rule, .empty);
            defer {
                for (staged_per_rule) |*list| list.deinit(v.allocator);
                v.allocator.free(staged_per_rule);
            }
            // Untrusted counts: one table per rule the save had, each bounded (D-186).
            var rj: u32 = 0;
            while (rj < rule_count) : (rj += 1) {
                const rows = try pr.takeInt(u32, .little);
                if (rows > vm_mod.MAX_EACH_ROWS) return SaveError.SavePayloadTooLarge;
                const target_idx = find_rule_index(v.reactive_rules.items, rj);
                for (0..rows) |_| {
                    const mask = try pr.takeByte();
                    var row = world_mod.VariableBindings{};
                    for (&row.values, 0..) |*value, k| {
                        const raw = try pr.takeInt(u32, .little);
                        value.* = if (mask & (@as(u8, 1) << @intCast(k)) != 0) raw else null;
                    }
                    if (target_idx) |idx| try staged_per_rule[idx].append(v.allocator, row);
                }
            }

            if (v.fibers.capacity < staged_fibers.items.len) {
                try v.fibers.ensureTotalCapacity(staged_fibers.items.len);
            }

            // All reads and validations succeeded; commit atomically.
            v.current_scene = if (cur_scene_raw == 0) null else EntityId.from_int(cur_scene_raw);
            v.next_fiber_id = next_fib_id;
            v.emitted_cues.clearRetainingCapacity();
            v.pending_weaves.clearRetainingCapacity();
            v.pending_echoes.clearRetainingCapacity();
            // A tick's queues belong to the state that built them (D-236): they would act on a
            // world and a scene that are no longer there, so a load drops them.
            v.pending_fires.clearRetainingCapacity();
            v.pending_runs.clearRetainingCapacity();
            // A loaded or rewound game starts settled (D-270).
            v.queued_handlers = 0;
            v.pending_branch = null;
            v.script_transition = null;
            v.script_transition_mark = null;
            v.scene_changed = false;

            for (v.fibers.items) |*f| f.deinit();
            v.fibers.clearRetainingCapacity();
            v.fibers.appendSliceAssumeCapacity(staged_fibers.items);
            staged_fibers.clearRetainingCapacity();

            for (staged_active.items, 0..) |is_act, idx_ri| {
                if (find_rule_index(v.reactive_rules.items, @intCast(idx_ri))) |idx| {
                    v.reactive_rules.items[idx].is_active = is_act;
                }
            }
            v.dice = staged_dice;
            for (v.reactive_rules.items, 0..) |*rule, idx| {
                std.mem.swap(std.ArrayListUnmanaged(world_mod.VariableBindings), &rule.rows, &staged_per_rule[idx]);
            }
        } else {
            // Validate and consume the VM section when caller did not pass a VM.
            var fi: u32 = 0;
            while (fi < fiber_count) : (fi += 1) {
                _ = try pr.takeInt(u32, .little);
                _ = try pr.takeInt(u32, .little);
                _ = try pr.takeInt(u32, .little);
                const sp_val = try pr.takeInt(u16, .little);
                if (sp_val > vm_mod.MAX_STACK) return SaveError.InvalidTemporalState;
                _ = try pr.takeInt(u16, .little);
                var si: u16 = 0;
                while (si < sp_val) : (si += 1) _ = try pr.takeInt(u32, .little);
                _ = try read_fiber_state(pr);
                const local_base = try pr.takeInt(u16, .little);
                if (local_base > sp_val) return SaveError.InvalidTemporalState;
                if (version >= 2) {
                    _ = try pr.takeByte();
                    if ((try pr.takeByte()) != 0) _ = try pr.takeInt(u32, .little);
                }
                const int_depth = try pr.takeInt(u16, .little);
                var ii: u16 = 0;
                while (ii < int_depth) : (ii += 1) {
                    _ = try pr.takeInt(u32, .little);
                    const isp = try pr.takeInt(u16, .little);
                    if (isp > vm_mod.MAX_STACK) return SaveError.InvalidTemporalState;
                    _ = try pr.takeInt(u16, .little);
                    _ = try read_fiber_state(pr);
                    const ibase = try pr.takeInt(u16, .little);
                    if (ibase > isp) return SaveError.InvalidTemporalState;
                }
            }
            const rule_count = try pr.takeInt(u32, .little);
            if (rule_count > MAX_RESTORE_RULES) return SaveError.SavePayloadTooLarge;
            var ri: u32 = 0;
            while (ri < rule_count) : (ri += 1) _ = try pr.takeByte();
            _ = try dice_mod.Dice.read(pr);
            var rj: u32 = 0;
            while (rj < rule_count) : (rj += 1) {
                const rows = try pr.takeInt(u32, .little);
                if (rows > vm_mod.MAX_EACH_ROWS) return SaveError.SavePayloadTooLarge;
                for (0..rows) |_| {
                    _ = try pr.takeByte();
                    for (0..8) |_| _ = try pr.takeInt(u32, .little);
                }
            }
        }
    }
}

const VerifiedPayload = struct {
    version: u32,
    bytes: []u8,
};

test "P39-02: save reader rejects an oversized payload before reading it" {
    var header: [16]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&header);
    try writer.writeAll(&SAVE_MAGIC);
    try writer.writeInt(u32, SAVE_VERSION, .little);
    try writer.writeInt(u32, 0, .little);
    try writer.writeInt(u32, MAX_SAVE_PAYLOAD_SIZE + 1, .little);
    var reader: std.Io.Reader = .fixed(writer.buffered());
    try std.testing.expectError(SaveError.SavePayloadTooLarge, inspect_save_stream(std.testing.allocator, &reader));
}

test "P39-02: an older save can restore more fibers than a new spawn permits" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    const owner = try world.intern_entity("Actor");
    var chunk = @import("bytecode.zig").BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    // Build a VM state that predates the spawn cap, then use the unchanged save format.
    for (0..vm_mod.MAX_FIBERS + 1) |i| {
        try vm.fibers.append(Fiber.init(testing.allocator, @intCast(i + 1), owner, 0));
    }
    vm.next_fiber_id = vm_mod.MAX_FIBERS + 2;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var list_writer = ListWriter.init(&bytes);
    _ = try write_save_state(testing.allocator, &list_writer.writer, &world, null, &vm, .{});

    var reader: std.Io.Reader = .fixed(bytes.items);
    _ = try read_save_state(testing.allocator, &reader, &world, null, &vm);
    try testing.expectEqual(vm_mod.MAX_FIBERS + 1, vm.fibers.items.len);
    try testing.expectError(error.FiberLimitExceeded, vm.spawn_routine(owner, 0));
}

const FIBER_SCRIPT =
    \\scene: Hall
    \\cast: Hero
    \\marks: Gate
    \\routine Pace(Hero):
    \\  wait 2 ticks
;

test "D-236: a version 2 save keeps a fiber's routine entry and hyper-temporal flag" {
    const testing = std.testing;
    const compiler = @import("compiler.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null, FIBER_SCRIPT);
    defer compiled.deinit();
    const hero = world.lookup_entity("Hero").?;
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    _ = try vm.spawn_routine(hero, 0);
    _ = try vm.spawn_hyper_temporal_routine(hero, 0);

    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw = ListWriter.init(&bytes);
    _ = try write_save_state(testing.allocator, &lw.writer, &world, null, &vm, .{});

    // A save names its layout (version 2 or later carries fibers' entries; the fixture
    // `format-2-fibers.sav` pins version 2 itself), and a fresh VM gets both fibers back.
    try testing.expectEqual(SAVE_VERSION, version_from_bytes(bytes.items).?);
    var world2 = try World.init(testing.allocator, 256 * 1024);
    defer world2.deinit();
    var vm2 = VM.init(testing.allocator, &world2, &compiled.chunk);
    defer vm2.deinit();
    var reader: std.Io.Reader = .fixed(bytes.items);
    _ = try read_save_state(testing.allocator, &reader, &world2, null, &vm2);
    try testing.expectEqual(@as(usize, 2), vm2.fibers.items.len);
    try testing.expectEqual(@as(?usize, 0), vm2.fibers.items[0].routine_entry);
    try testing.expect(!vm2.fibers.items[0].is_hyper_temporal);
    try testing.expect(vm2.fibers.items[1].routine_entry == null);
    try testing.expect(vm2.fibers.items[1].is_hyper_temporal);
}

test "D-236: a load drops the queues its replaced state was building" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    var chunk = @import("bytecode.zig").BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();

    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw = ListWriter.init(&bytes);
    _ = try write_save_state(testing.allocator, &lw.writer, &world, null, &vm, .{});

    // The live VM holds work for the world it is about to lose.
    try vm.pending_fires.append(testing.allocator, .{ .cue = hero, .args = .{ hero, .none, .none }, .count = 1 });
    try vm.pending_runs.append(testing.allocator, .{ .kind = .routine, .name = hero });
    vm.pending_branch = hero;
    vm.script_transition = hero;
    vm.script_transition_mark = hero;
    vm.scene_changed = true;

    var reader: std.Io.Reader = .fixed(bytes.items);
    _ = try read_save_state(testing.allocator, &reader, &world, null, &vm);
    try testing.expectEqual(@as(usize, 0), vm.pending_fires.items.len);
    try testing.expectEqual(@as(usize, 0), vm.pending_runs.items.len);
    try testing.expect(vm.pending_branch == null);
    try testing.expect(vm.script_transition == null);
    try testing.expect(vm.script_transition_mark == null);
    try testing.expect(!vm.scene_changed);
}

test "D-236: a save's fiber, rule, and agent counts are refused past their ceilings" {
    const testing = std.testing;
    var buf: [64]u8 = undefined;

    // A fiber count is refused before one Fiber (with its stack) is allocated.
    var fw: std.Io.Writer = .fixed(&buf);
    try fw.writeByte(1);
    try fw.writeInt(u32, 0, .little);
    try fw.writeInt(u32, 1, .little);
    try fw.writeInt(u32, MAX_RESTORE_FIBERS + 1, .little);
    var fr: std.Io.Reader = .fixed(fw.buffered());
    try testing.expectError(SaveError.SavePayloadTooLarge, read_vm_state(&fr, null, SAVE_VERSION));

    // A rule count is refused before the reader stages one table per rule.
    var rw: std.Io.Writer = .fixed(&buf);
    try rw.writeByte(1);
    try rw.writeInt(u32, 0, .little);
    try rw.writeInt(u32, 1, .little);
    try rw.writeInt(u32, 0, .little);
    try rw.writeInt(u32, MAX_RESTORE_RULES + 1, .little);
    var rr: std.Io.Reader = .fixed(rw.buffered());
    try testing.expectError(SaveError.SavePayloadTooLarge, read_vm_state(&rr, null, SAVE_VERSION));

    // An agent count is refused before any agent or path is allocated.
    var aw: std.Io.Writer = .fixed(&buf);
    try aw.writeByte(1);
    try aw.writeInt(u32, MAX_RESTORE_AGENTS + 1, .little);
    var ar: std.Io.Reader = .fixed(aw.buffered());
    try testing.expectError(SaveError.SavePayloadTooLarge, read_spatial_state(&ar, null, SAVE_VERSION));

    // A route that a scene transition cleared keeps the index the walk had reached, and that is
    // a state the engine produces, so it reads back rather than being refused (D-236).
    var pw: std.Io.Writer = .fixed(&buf);
    try pw.writeByte(1);
    try pw.writeInt(u32, 1, .little);
    try pw.writeInt(u32, 1, .little);
    try pw.writeInt(i32, 0, .little);
    try pw.writeInt(i32, 0, .little);
    try pw.writeInt(u16, 1, .little);
    try pw.writeInt(u16, 0, .little);
    try pw.writeInt(u32, 1, .little);
    try pw.writeByte(0);
    try pw.writeByte(1);
    try pw.writeInt(u16, 2, .little);
    try pw.writeInt(u16, 0, .little);
    try pw.writeByte(0); // no spot (version 3, D-282)
    try pw.writeByte(0); // no turns (version 4, D-285)
    try pw.writeByte(0);
    try pw.writeByte(0); // not waiting (version 5, D-291)
    try pw.writeByte(0); // not walking over to act (version 6, D-220)
    var pr: std.Io.Reader = .fixed(pw.buffered());
    try read_spatial_state(&pr, null, SAVE_VERSION);
}

test "P48-02: a cue handler saved while it waits still reads its arguments after a load" {
    const testing = std.testing;
    const compiler = @import("compiler.zig");
    const source =
        \\entity Hero, Bard
        \\on cue Calls(Hero, who):
        \\  wait 2 ticks
        \\  remember Answered(who)
    ;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null, source);
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    _ = (try vm.fire_cue(&compiled, "Calls", world.lookup_entity("Hero").?, world.lookup_entity("Bard").?, null)).?;
    _ = try vm.step_tick();
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var list_writer = ListWriter.init(&bytes);
    _ = try write_save_state(testing.allocator, &list_writer.writer, &world, null, &vm, .{});

    // The handler's arguments are stack entries, which the save already carries (D-161).
    var world2 = try World.init(testing.allocator, 256 * 1024);
    defer world2.deinit();
    var compiled2 = try compiler.compile_source(testing.allocator, &world2, null, source);
    defer compiled2.deinit();
    var vm2 = VM.init(testing.allocator, &world2, &compiled2.chunk);
    defer vm2.deinit();
    var reader: std.Io.Reader = .fixed(bytes.items);
    _ = try read_save_state(testing.allocator, &reader, &world2, null, &vm2);
    for (0..3) |_| _ = try vm2.step_tick();
    const answered = world2.lookup_relation("Answered").?;
    try testing.expect(world2.has_fact(world2.lookup_entity("Bard").?, answered, null));
}

test "P48-08: a save names its build, and a load refuses another build's save untouched" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const ready = try world.intern_relation("Ready", .set);
    _ = try world.remember(hero, ready, 0, 0);
    const this_build = ProgramIdentity{ .fingerprint = 0x1234_5678_9abc_def0, .save_version = 2 };
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw = ListWriter.init(&bytes);
    const meta = try write_save_state(testing.allocator, &lw.writer, &world, null, null, .{ .program = this_build });
    try testing.expectEqual(this_build, meta.program);

    var inspect: std.Io.Reader = .fixed(bytes.items);
    try testing.expectEqual(this_build, (try inspect_save_stream(testing.allocator, &inspect)).program);

    // The same build loads, and so does a reader that names no program.
    var same: std.Io.Reader = .fixed(bytes.items);
    _ = try read_save_state_for(testing.allocator, &same, &world, null, null, this_build);
    var unchecked: std.Io.Reader = .fixed(bytes.items);
    _ = try read_save_state(testing.allocator, &unchecked, &world, null, null);

    // Another build with another save version is refused before anything changes.
    var other_world = try World.init(testing.allocator, 256 * 1024);
    defer other_world.deinit();
    _ = try other_world.intern_entity("Somebody");
    var other: std.Io.Reader = .fixed(bytes.items);
    try testing.expectError(SaveError.SaveFromOtherBuild, read_save_state_for(testing.allocator, &other, &other_world, null, null, .{ .fingerprint = 0x0fed_cba9_8765_4321, .save_version = 3 }));
    try testing.expect(other_world.lookup_entity("Hero") == null);
    try testing.expect(other_world.lookup_entity("Somebody") != null);

    var buf: [192]u8 = undefined;
    try testing.expectEqualStrings(
        "this save is from save version 2 of the game (build 12345678); this build is save version 3 (build 0fedcba9) and cannot load it",
        format_build_mismatch(&buf, this_build, .{ .fingerprint = 0x0fed_cba9_8765_4321, .save_version = 3 }),
    );
}

test "P48-08: a slot from another build is refused, not recovered from its backup" {
    const testing = std.testing;
    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();
    const base_path = try tmp_dir.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(base_path);
    var sm = try SaveManager.init(testing.allocator, testing.io, base_path);
    defer sm.deinit();

    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    _ = try world.intern_entity("Hero");
    sm.program = .{ .fingerprint = 11, .save_version = 1 };
    _ = try sm.save_slot(1, &world, null, null, "first");
    _ = try sm.save_slot(1, &world, null, null, "second"); // the first becomes the backup
    try testing.expectEqual(@as(u64, 11), sm.get_slot_info(1).?.metadata.program.fingerprint);

    sm.program = .{ .fingerprint = 12, .save_version = 2 };
    try testing.expectError(SaveError.SaveFromOtherBuild, sm.load_slot(1, &world, null, null));
    sm.program = .{ .fingerprint = 11, .save_version = 1 };
    _ = try sm.load_slot(1, &world, null, null);
}

test "P74-09: RESTORE and a load from another build keep the live kept facts" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const unlocked = try world.intern_relation_kind("Unlocked", .set, .entity);
    const gold = try world.intern_relation_kind("Gold", .property, .number);
    const ng = try world.intern_entity("NewGamePlus");
    try world.keep_relation(unlocked);
    try world.remember(hero, gold, 5, 0);
    const build = ProgramIdentity{ .fingerprint = 101, .save_version = 4 };
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw = ListWriter.init(&bytes);
    _ = try write_save_state(testing.allocator, &lw.writer, &world, null, null, .{ .program = build });

    // Unlocked after the save, and Gold spent: RESTORE brings the Gold back, not the lock.
    try world.remember(hero, unlocked, ng.to_int(), 0);
    try world.remember(hero, gold, 1, 0);
    var same: std.Io.Reader = .fixed(bytes.items);
    _ = try read_save_state_for(testing.allocator, &same, &world, null, null, build);
    const h = world.lookup_entity("Hero").?;
    try testing.expectEqual(@as(?u32, 5), world.get_property(h, world.lookup_relation("Gold").?));
    try testing.expect(world.has_fact(h, world.lookup_relation("Unlocked").?, world.lookup_entity("NewGamePlus").?.to_int()));

    // Another build with the same save version loads by name and keeps the live kept facts too.
    try world.remember(h, world.lookup_relation("Gold").?, 2, 0);
    var other: std.Io.Reader = .fixed(bytes.items);
    const meta = try read_save_state_for(testing.allocator, &other, &world, null, null, .{ .fingerprint = 202, .save_version = 4 });
    try testing.expect(meta.routines_restarted);
    const h2 = world.lookup_entity("Hero").?;
    try testing.expectEqual(@as(?u32, 5), world.get_property(h2, world.lookup_relation("Gold").?));
    try testing.expect(world.has_fact(h2, world.lookup_relation("Unlocked").?, world.lookup_entity("NewGamePlus").?.to_int()));
}

test "P48-08: a build with the same save version loads another build's facts by name" {
    const testing = std.testing;
    // The old build numbers Hero, Lamp, Coin; the new one meets Coin first and adds Wren.
    var old = try World.init(testing.allocator, 256 * 1024);
    defer old.deinit();
    const hero = try old.intern_entity("Hero");
    _ = try old.intern_entity("Lamp");
    const coin = try old.intern_entity("Coin");
    const holds = try old.intern_relation_kind("Holds", .set, .entity);
    const count = try old.intern_relation_kind("Count", .property, .number);
    const prompt = try old.intern_relation_kind("#DialoguePrompt", .property, .transient);
    const lit = try old.intern_relation("Lit", .set);
    _ = try old.remember(hero, holds, coin.to_int(), 0);
    _ = try old.remember(hero, count, 7, 0);
    _ = try old.remember(hero, prompt, 42, 0);
    _ = try old.remember(hero, lit, 0, 0);
    old.current_tick = 30;
    _ = try old.remember(coin, lit, 0, 5); // expires at tick 35
    const old_build = ProgramIdentity{ .fingerprint = 101, .save_version = 4 };
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw = ListWriter.init(&bytes);
    _ = try write_save_state(testing.allocator, &lw.writer, &old, null, null, .{ .program = old_build });

    var new = try World.init(testing.allocator, 256 * 1024);
    defer new.deinit();
    const new_coin = try new.intern_entity("Coin");
    _ = try new.intern_entity("Wren");
    const new_hero = try new.intern_entity("Hero");
    _ = try new.intern_relation_kind("Holds", .set, .entity);
    var stream: std.Io.Reader = .fixed(bytes.items);
    const meta = try read_save_state_for(testing.allocator, &stream, &new, null, null, .{ .fingerprint = 202, .save_version = 4 });
    try testing.expect(meta.routines_restarted);

    try testing.expect(new.has_fact(new_hero, new.lookup_relation("Holds").?, new_coin.to_int()));
    try testing.expectEqual(@as(?u32, 7), new.get_property(new_hero, new.lookup_relation("Count").?));
    try testing.expect(new.lookup_relation("#DialoguePrompt") == null or !new.has_fact(new_hero, new.lookup_relation("#DialoguePrompt").?, null));
    try testing.expect(new.has_fact(new_hero, new.lookup_relation("Lit").?, null));
    try testing.expectEqual(@as(u64, 30), new.current_tick);
    // A timed fact keeps the time it had left.
    const slice = new.facts.slice();
    var expiry: u64 = 0;
    for (0..new.facts.len) |i| {
        if (slice.items(.subject)[i] == new_coin) expiry = slice.items(.expires_at_tick)[i];
    }
    try testing.expectEqual(@as(u64, 35), expiry);
}

test "P48-08: a save whose facts cannot be placed is refused and changes nothing" {
    const testing = std.testing;
    var old = try World.init(testing.allocator, 256 * 1024);
    defer old.deinit();
    const hero = try old.intern_entity("Hero");
    _ = try old.remember(hero, try old.intern_relation("Mystery", .set), 9, 0); // no kind, an object
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw = ListWriter.init(&bytes);
    _ = try write_save_state(testing.allocator, &lw.writer, &old, null, null, .{ .program = .{ .fingerprint = 1, .save_version = 1 } });

    var new = try World.init(testing.allocator, 256 * 1024);
    defer new.deinit();
    const keep = try new.intern_relation("Kept", .set);
    _ = try new.remember(try new.intern_entity("Wren"), keep, 0, 0);
    var stream: std.Io.Reader = .fixed(bytes.items);
    try testing.expectError(SaveError.SaveNotTranslatable, read_save_state_for(testing.allocator, &stream, &new, null, null, .{ .fingerprint = 2, .save_version = 1 }));
    try testing.expectEqual(@as(usize, 1), new.fact_count());

    // A relation that changed kind between the builds is refused too.
    var old2 = try World.init(testing.allocator, 256 * 1024);
    defer old2.deinit();
    _ = try old2.remember(try old2.intern_entity("Hero"), try old2.intern_relation_kind("Gold", .property, .number), 3, 0);
    var bytes2 = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes2.deinit();
    var lw2 = ListWriter.init(&bytes2);
    _ = try write_save_state(testing.allocator, &lw2.writer, &old2, null, null, .{ .program = .{ .fingerprint = 1, .save_version = 1 } });
    _ = try new.intern_relation_kind("Gold", .property, .entity);
    var stream2: std.Io.Reader = .fixed(bytes2.items);
    try testing.expectError(SaveError.SaveNotTranslatable, read_save_state_for(testing.allocator, &stream2, &new, null, null, .{ .fingerprint = 2, .save_version = 1 }));
    try testing.expectEqual(@as(usize, 1), new.fact_count());
}

test "P48-23: reactive_rules is_active and when-each rows restore by rule id across priority sorting" {
    const testing = std.testing;
    const compiler = @import("compiler.zig");
    const source =
        \\entity Hero, Guard, Lamp
        \\relation Holds(who, thing)
        \\relation Theft(who)
        \\relation Seen(who)
        \\relation Alarm(who)
        \\when each Holds(who, Lamp):
        \\  remember Seen(who)
        \\when Theft(Guard):
        \\  remember Alarm(Guard)
        \\
    ;

    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, null, source);
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    try vm.load_compiled_rules(&compiled);

    // Pre-tick snapshot 0 (before `evaluate_reactive_rules` sorts priority 100 before 50).
    var snap0 = std.array_list.Managed(u8).init(testing.allocator);
    defer snap0.deinit();
    var lw0 = ListWriter.init(&snap0);
    _ = try write_save_state(testing.allocator, &lw0.writer, &world, null, &vm, .{});

    const hero = world.lookup_entity("Hero").?;
    const guard = world.lookup_entity("Guard").?;
    const lamp = world.lookup_entity("Lamp").?;
    const holds = world.lookup_relation("Holds").?;
    const theft = world.lookup_relation("Theft").?;
    const seen = world.lookup_relation("Seen").?;
    const alarm = world.lookup_relation("Alarm").?;

    try world.remember(hero, holds, lamp.to_int(), 0);
    try world.remember(guard, theft, 0, 0);
    try vm.step_tick();
    try vm.step_tick();
    try testing.expect(world.has_fact(hero, seen, null));
    try testing.expect(world.has_fact(guard, alarm, null));
    // Priority sort placed rule 2 (Theft, priority 100) at index 0.
    try testing.expectEqual(@as(u32, 2), vm.reactive_rules.items[0].id);

    // Save after sorting, then load into a fresh VM whose reactive_rules are still unsorted.
    var saved = std.array_list.Managed(u8).init(testing.allocator);
    defer saved.deinit();
    var lw1 = ListWriter.init(&saved);
    _ = try write_save_state(testing.allocator, &lw1.writer, &world, null, &vm, .{});

    var world2 = try World.init(testing.allocator, 256 * 1024);
    defer world2.deinit();
    var compiled2 = try compiler.compile_source(testing.allocator, &world2, null, source);
    defer compiled2.deinit();
    var vm2 = VM.init(testing.allocator, &world2, &compiled2.chunk);
    defer vm2.deinit();
    try vm2.load_compiled_rules(&compiled2);

    var s1: std.Io.Reader = .fixed(saved.items);
    _ = try read_save_state(testing.allocator, &s1, &world2, null, &vm2);
    // Forget Seen and Alarm; neither rule should re-fire on the next tick.
    _ = world2.forget(world2.lookup_entity("Hero").?, world2.lookup_relation("Seen").?, null);
    _ = world2.forget(world2.lookup_entity("Guard").?, world2.lookup_relation("Alarm").?, null);
    try vm2.step_tick();
    try vm2.step_tick();
    try testing.expect(!world2.has_fact(world2.lookup_entity("Hero").?, world2.lookup_relation("Seen").?, null));
    try testing.expect(!world2.has_fact(world2.lookup_entity("Guard").?, world2.lookup_relation("Alarm").?, null));

    // Scrubbing back to pre-tick snapshot 0 on the sorted VM also clears both rules cleanly.
    var s0: std.Io.Reader = .fixed(snap0.items);
    _ = try read_save_state(testing.allocator, &s0, &world, null, &vm);
    for (vm.reactive_rules.items) |r| {
        try testing.expect(!r.is_active);
        try testing.expectEqual(@as(usize, 0), r.rows.items.len);
    }
}

/// Validates a save stream's outer header and CRC32 checksum, returning the verified payload slice.
fn read_verified_payload(allocator: std.mem.Allocator, reader: anytype) !VerifiedPayload {
    var magic: [4]u8 = undefined;
    const m_read = try reader.readSliceShort(&magic);
    if (m_read < 4) return error.EndOfStream;
    if (std.mem.eql(u8, &magic, &PRE_1_0_SAVE_MAGIC)) return SaveError.SaveFromBeforeOne;
    if (!std.mem.eql(u8, &magic, &SAVE_MAGIC)) return SaveError.InvalidSaveMagic;

    const version = try reader.takeInt(u32, .little);
    if (version < MIN_SAVE_VERSION or version > SAVE_VERSION) return SaveError.UnsupportedSaveVersion;

    const expected_crc = try reader.takeInt(u32, .little);
    const payload_len = try reader.takeInt(u32, .little);
    if (payload_len == 0 or payload_len > MAX_SAVE_PAYLOAD_SIZE) {
        return SaveError.SavePayloadTooLarge;
    }

    const payload = try allocator.alloc(u8, payload_len);
    errdefer allocator.free(payload);
    try reader.readSliceAll(payload);

    const actual_crc = std.hash.Crc32.hash(payload);
    if (actual_crc != expected_crc) {
        return SaveError.ChecksumMismatch;
    }

    return .{ .version = version, .bytes = payload };
}

/// Inspects and verifies a save stream's integrity and returns its SaveMetadata without mutating world state (P17-01).
pub fn inspect_save_stream(allocator: std.mem.Allocator, reader: anytype) !SaveMetadata {
    const verified = try read_verified_payload(allocator, reader);
    defer allocator.free(verified.bytes);

    var fbs: std.Io.Reader = .fixed(verified.bytes);
    var meta = try deserialize_metadata(&fbs);
    {
        meta.program = .{
            .fingerprint = try fbs.takeInt(u64, .little),
            .save_version = try fbs.takeInt(u32, .little),
        };
    }
    return meta;
}

/// Restores a complete persistent save state (.sav) into World, SpatialSystem, and VM after verifying CRC32 integrity (P17-01, D-020).
pub fn read_save_state(
    allocator: std.mem.Allocator,
    reader: anytype,
    world: *World,
    spatial: ?*SpatialSystem,
    vm: ?*VM,
) !SaveMetadata {
    return read_save_state_versioned(allocator, reader, world, spatial, vm, null, false, .{});
}

/// `read_save_state` for a known program (P48-08, D-162): a save written by a different build
/// is refused with `SaveFromOtherBuild` before anything is restored.
pub fn read_save_state_for(
    allocator: std.mem.Allocator,
    reader: anytype,
    world: *World,
    spatial: ?*SpatialSystem,
    vm: ?*VM,
    program: ProgramIdentity,
) !SaveMetadata {
    return read_save_state_versioned(allocator, reader, world, spatial, vm, null, false, program);
}

/// Restores a temporal save, requiring the matching hypervisor envelope (P31-04, D-048).
pub fn read_save_state_with_temporal(
    allocator: std.mem.Allocator,
    reader: anytype,
    world: *World,
    spatial: ?*SpatialSystem,
    vm: ?*VM,
    temporal: *TemporalHypervisor,
) !SaveMetadata {
    return read_save_state_versioned(allocator, reader, world, spatial, vm, temporal, true, .{});
}

/// `read_save_state_with_temporal` for a known program (P48-08, D-162).
pub fn read_save_state_with_temporal_for(
    allocator: std.mem.Allocator,
    reader: anytype,
    world: *World,
    spatial: ?*SpatialSystem,
    vm: ?*VM,
    temporal: *TemporalHypervisor,
    program: ProgramIdentity,
) !SaveMetadata {
    return read_save_state_versioned(allocator, reader, world, spatial, vm, temporal, true, program);
}

fn read_save_state_versioned(
    allocator: std.mem.Allocator,
    reader: anytype,
    world: *World,
    spatial: ?*SpatialSystem,
    vm: ?*VM,
    temporal: ?*TemporalHypervisor,
    require_temporal: bool,
    expected: ProgramIdentity,
) !SaveMetadata {
    const verified = try read_verified_payload(allocator, reader);
    defer allocator.free(verified.bytes);

    var fbs: std.Io.Reader = .fixed(verified.bytes);
    const pr = &fbs;

    // 1. Metadata, then the program identity (version 3). A save from another build is decided
    // here, before any state is touched (D-162): refused unless both builds declare the same
    // save version, in which case its facts are translated and its routines restart.
    var meta = try deserialize_metadata(pr);
    if (meta.version != verified.version) return SaveError.InvalidTemporalState;
    {
        meta.program = .{
            .fingerprint = try pr.takeInt(u64, .little),
            .save_version = try pr.takeInt(u32, .little),
        };
    }
    if (expected.known() and meta.program.known() and meta.program.fingerprint != expected.fingerprint) {
        if (meta.program.save_version != expected.save_version) return SaveError.SaveFromOtherBuild;
        // A branch world belongs to the build that forked it and never crosses (D-162).
        if (require_temporal or (try pr.takeByte()) != 0) return SaveError.SaveFromOtherBuild;
        try load_from_other_build(allocator, verified, world, spatial, vm);
        meta.routines_restarted = true;
        return meta;
    }

    var pending_temporal: ?temporal_mod.TemporalSnapshot = null;
    defer if (pending_temporal) |*snapshot| snapshot.deinit();

    {
        const has_temporal = try pr.takeByte();
        switch (has_temporal) {
            0 => if (require_temporal) return SaveError.MissingTemporalState,
            1 => {
                const temporal_len = try pr.takeInt(u32, .little);
                if (temporal_len == 0 or temporal_len > MAX_SAVE_PAYLOAD_SIZE) {
                    return SaveError.SavePayloadTooLarge;
                }
                const temporal_bytes = try allocator.alloc(u8, temporal_len);
                defer allocator.free(temporal_bytes);
                try pr.readSliceAll(temporal_bytes);
                if (temporal != null or require_temporal) {
                    var temporal_stream: std.Io.Reader = .fixed(temporal_bytes);
                    pending_temporal = try temporal_mod.TemporalSnapshot.read(allocator, world, &temporal_stream);
                }
            },
            else => return SaveError.InvalidTemporalState,
        }
    }

    // Snapshot `world`, `spatial`, and `vm` before restoring so any error in temporal validation,
    // spatial/VM decode, or trailing-byte check rolls all live state back atomically.
    var world_rollback = std.array_list.Managed(u8).init(allocator);
    defer world_rollback.deinit();
    {
        var lw = ListWriter.init(&world_rollback);
        try world.save_state(&lw.writer);
    }
    var spatial_rollback = std.array_list.Managed(u8).init(allocator);
    defer spatial_rollback.deinit();
    if (spatial != null) {
        var slw = ListWriter.init(&spatial_rollback);
        try write_spatial_state(&slw.writer, spatial, SAVE_VERSION);
    }
    var vm_rollback = std.array_list.Managed(u8).init(allocator);
    defer vm_rollback.deinit();
    if (vm) |v| {
        const saved_weaves = v.pending_weaves;
        v.pending_weaves = .init(v.allocator);
        var vlw = ListWriter.init(&vm_rollback);
        write_vm_state(&vlw.writer, v, SAVE_VERSION) catch |err| {
            v.pending_weaves = saved_weaves;
            return err;
        };
        v.pending_weaves = saved_weaves;
    }
    const saved_expired = world.recently_expired_count;
    errdefer {
        world.recently_expired_count = saved_expired;
        var rb: std.Io.Reader = .fixed(world_rollback.items);
        world.restore_state(&rb) catch {};
        if (spatial != null) {
            var srb: std.Io.Reader = .fixed(spatial_rollback.items);
            read_spatial_state(&srb, spatial, SAVE_VERSION) catch {};
        }
        if (vm != null) {
            var vrb: std.Io.Reader = .fixed(vm_rollback.items);
            read_vm_state(&vrb, vm, SAVE_VERSION) catch {};
        }
    }

    // 2. World relational state
    try world.restore_state(pr);
    world.recently_expired_count = 0;
    if (pending_temporal) |*snapshot| try snapshot.validate(world);

    // 3. Spatial motor agents, then 4. VM execution state
    try read_spatial_state(pr, spatial, verified.version);
    try read_vm_state(pr, vm, verified.version);
    if (pr.seek != pr.end) return SaveError.InvalidTemporalState;

    if (pending_temporal) |*snapshot| {
        if (temporal) |hypervisor| try snapshot.apply(hypervisor);
    }

    return meta;
}

/// Loads a save written by another build that declares the same save version (P48-08, D-162,
/// D-178). The payload is read whole into a throwaway world and VM, so nothing live changes
/// until every fact is known to translate: entity objects are matched by name, numbers are
/// copied, and transient state (open dialogue, which belongs to a running routine) is dropped.
/// A fact whose relation has no known kind but holds an object, or whose relation changed type
/// or kind between the builds, refuses the load. Motor agents stay where the running session
/// has them; the VM keeps its scene by name, loses every fiber, and marks each `when` rule
fn find_wp_for_room(sp: *const SpatialSystem, room: EntityId, preferred_pos: ?spatial_mod.Point2D) ?spatial_mod.Waypoint {
    if (preferred_pos) |pos| {
        for (sp.graph.waypoints.items) |wp| {
            if (wp.room == room and wp.pos.x == pos.x and wp.pos.y == pos.y) return wp;
        }
    }
    for (sp.graph.waypoints.items) |wp| {
        if (wp.room == room) return wp;
    }
    return null;
}

/// that already holds as fired, so a satisfied ending does not fire again.
fn load_from_other_build(
    allocator: std.mem.Allocator,
    verified: VerifiedPayload,
    world: *World,
    spatial: ?*SpatialSystem,
    vm: ?*VM,
) anyerror!void {
    var saved = try World.init(allocator, world.arena_buffer.len);
    defer saved.deinit();
    var saved_spatial = SpatialSystem.init(allocator);
    defer saved_spatial.deinit();
    var empty_code = @import("bytecode.zig").BytecodeChunk.init(allocator);
    defer empty_code.deinit();
    var saved_vm = VM.init(allocator, &saved, &empty_code);
    defer saved_vm.deinit();
    {
        // Re-wrap the verified payload so the ordinary reader parses it, unchecked.
        var envelope = std.array_list.Managed(u8).init(allocator);
        defer envelope.deinit();
        var ew = ListWriter.init(&envelope);
        try ew.writer.writeAll(&SAVE_MAGIC);
        try ew.writer.writeInt(u32, verified.version, .little);
        try ew.writer.writeInt(u32, std.hash.Crc32.hash(verified.bytes), .little);
        try ew.writer.writeInt(u32, @intCast(verified.bytes.len), .little);
        try ew.writer.writeAll(verified.bytes);
        var stream: std.Io.Reader = .fixed(envelope.items);
        _ = try read_save_state_versioned(allocator, &stream, &saved, &saved_spatial, &saved_vm, null, false, .{});
    }

    const facts = saved.facts.slice();
    // Check every fact before changing anything.
    for (0..saved.facts.len) |i| {
        const meta = saved.get_relation_meta(facts.items(.relation)[i]) orelse return SaveError.SaveNotTranslatable;
        if (meta.object_kind == .transient) continue;
        if (meta.object_kind == .unknown and facts.items(.object_or_value)[i] != 0) return SaveError.SaveNotTranslatable;
        if (world.lookup_relation(meta.name)) |live| {
            const now = world.get_relation_meta(live).?;
            if (now.rel_type != meta.rel_type) return SaveError.SaveNotTranslatable;
            if (now.object_kind != .unknown and meta.object_kind != .unknown and now.object_kind != meta.object_kind) return SaveError.SaveNotTranslatable;
        }
        if (meta.object_kind == .entity and saved.get_entity_name(EntityId.from_int(facts.items(.object_or_value)[i])) == null) return SaveError.SaveNotTranslatable;
    }

    // Kept facts never roll back (P74-09, D-360): the live ones stay, by name, and the save's
    // own are skipped, as `World.restore_state` does for a same-build load.
    var kept = try world.capture_kept(allocator);
    defer kept.deinit(allocator);
    world.facts.shrinkRetainingCapacity(0);
    world.recently_expired_count = 0;
    world.current_tick = saved.current_tick;
    for (0..saved.facts.len) |i| {
        const meta = saved.get_relation_meta(facts.items(.relation)[i]).?;
        if (meta.object_kind == .transient) continue;
        if (world.is_kept_name(meta.name)) continue;
        const subject = try world.intern_entity(saved.get_entity_name(facts.items(.subject)[i]) orelse continue);
        const relation = try world.intern_relation_kind(meta.name, meta.rel_type, meta.object_kind);
        const raw = facts.items(.object_or_value)[i];
        const object: u32 = if (meta.object_kind == .entity)
            (try world.intern_entity(saved.get_entity_name(EntityId.from_int(raw)).?)).to_int()
        else
            raw;
        const expires = facts.items(.expires_at_tick)[i];
        if (expires != 0 and expires <= saved.current_tick) continue;
        try world.remember(subject, relation, object, if (expires == 0) 0 else expires - saved.current_tick);
    }
    if (world.kept_relations.items.len > 0) try world.reapply_kept(kept.items);

    if (vm) |v| {
        for (v.fibers.items) |*f| f.deinit();
        v.fibers.clearRetainingCapacity();
        v.emitted_cues.clearRetainingCapacity();
        v.pending_weaves.clearRetainingCapacity();
        v.pending_echoes.clearRetainingCapacity();
        v.current_scene = if (saved_vm.current_scene) |scene|
            (if (saved.get_entity_name(scene)) |name| try world.intern_entity(name) else null)
        else
            null;
        for (v.reactive_rules.items) |*rule| {
            rule.is_active = world.has_multi_match(rule.clauses);
            // A `when each` rule holds every row that matches now, so none fires again (D-186).
            rule.rows.clearRetainingCapacity();
            if (rule.each) {
                const rows = try world.find_all_matches_capped(allocator, rule.clauses, vm_mod.MAX_EACH_ROWS * 16);
                defer allocator.free(rows);
                var seen: std.AutoHashMapUnmanaged(VM.RowKey, void) = .empty;
                defer seen.deinit(allocator);
                for (rows) |row| {
                    const key = VM.RowKey.from(row);
                    if ((try seen.getOrPut(allocator, key)).found_existing) continue;
                    if (rule.rows.items.len >= vm_mod.MAX_EACH_ROWS) break;
                    try rule.rows.append(v.allocator, row);
                }
            }
        }
        // The run goes on: the dice continue from where the save left them (D-168).
        v.dice = saved_vm.dice;
    }

    if (spatial) |sp| {
        var live_it = sp.agents.valueIterator();
        while (live_it.next()) |ag| {
            if (ag.path) |p| {
                sp.allocator.free(p);
                ag.path = null;
            }
            ag.target_wp = null;
            ag.is_moving = false;
            ag.arrived = false;
        }
        const target_scene = if (vm) |v| v.current_scene else null;
        const in_room_rel = world.lookup_relation("InRoom");
        if (saved_spatial.agents.count() > 0) {
            var saved_it = saved_spatial.agents.valueIterator();
            while (saved_it.next()) |saved_ag| {
                const ent_name = saved.get_entity_name(saved_ag.entity) orelse continue;
                const live_ent = world.lookup_entity(ent_name) orelse continue;
                var dest_wp: ?spatial_mod.Waypoint = null;
                if (in_room_rel) |rel| {
                    if (world.get_property(live_ent, rel)) |room_raw| {
                        dest_wp = find_wp_for_room(sp, EntityId.from_int(room_raw), saved_ag.pos);
                    }
                }
                if (dest_wp == null) {
                    for (sp.graph.waypoints.items) |wp| {
                        if (wp.pos.x == saved_ag.pos.x and wp.pos.y == saved_ag.pos.y) {
                            if (target_scene == null or wp.room == target_scene.?) {
                                dest_wp = wp;
                                break;
                            } else if (dest_wp == null) {
                                dest_wp = wp;
                            }
                        }
                    }
                }
                if (dest_wp == null) {
                    if (sp.graph.get_waypoint(saved_ag.current_wp)) |wp| {
                        if (target_scene == null or wp.room == target_scene.?) dest_wp = wp;
                    }
                }
                if (dest_wp == null) {
                    if (target_scene) |scene| dest_wp = find_wp_for_room(sp, scene, null);
                }
                if (dest_wp) |wp| {
                    if (sp.agents.getPtr(live_ent)) |ag| {
                        ag.current_wp = wp.id;
                        ag.pos = wp.pos;
                        ag.speed = saved_ag.speed;
                    } else {
                        try sp.register_entity(live_ent, wp.id, saved_ag.speed);
                    }
                }
            }
        } else {
            var snap_it = sp.agents.valueIterator();
            while (snap_it.next()) |ag| {
                var dest_wp: ?spatial_mod.Waypoint = null;
                if (in_room_rel) |rel| {
                    if (world.get_property(ag.entity, rel)) |room_raw| {
                        const room = EntityId.from_int(room_raw);
                        const cur_room = if (sp.graph.get_waypoint(ag.current_wp)) |cur| cur.room else null;
                        if (cur_room == null or cur_room.? != room) {
                            dest_wp = find_wp_for_room(sp, room, ag.pos);
                        }
                    }
                }
                if (dest_wp == null) {
                    if (target_scene) |scene| {
                        const cur_room = if (sp.graph.get_waypoint(ag.current_wp)) |cur| cur.room else null;
                        if (cur_room == null or cur_room.? != scene) {
                            dest_wp = find_wp_for_room(sp, scene, null);
                        }
                    }
                }
                if (dest_wp) |wp| {
                    ag.current_wp = wp.id;
                    ag.pos = wp.pos;
                }
            }
        }
    }
}

/// Slot status and metadata tracked by SaveManager (P17-02, D-020).
pub const SaveSlotInfo = struct {
    slot_id: u8 = 0,
    occupied: bool = false,
    corrupted: bool = false,
    has_backup: bool = false,
    recovered_from_backup: bool = false,
    metadata: SaveMetadata = .{},
};

pub const LoadResult = struct {
    metadata: SaveMetadata,
    recovered_from_backup: bool,
};

/// Persistent Save/Load Slot Manager supporting numbered slots (1..8), Quick-Save (slot 0), and .bak recovery (P17-02, D-020).
/// Monotonic milliseconds for playtime: the awake clock, which wall-clock changes cannot move.
fn now_ms(io: std.Io) i64 {
    return std.Io.Timestamp.now(io, .awake).toMilliseconds();
}

pub const SaveManager = struct {
    /// Thumbnail colours for every save this manager writes; set from a display theme.
    thumbnails: ?*const ThumbnailPainter = null,
    /// The running program (P48-08, D-162). Every save records it, and a load refuses a save
    /// from another build. Hosts set it when they load a program; unknown loads unchecked.
    program: ProgramIdentity = .{},
    /// True after a load from another build: the host must restart routines (D-162).
    last_load_restarted_routines: bool = false,
    /// True only when the most recent load call succeeded.
    last_load_succeeded: bool = false,
    allocator: std.mem.Allocator,
    save_dir: []const u8,
    slots: [MAX_SLOTS + 1]SaveSlotInfo,
    session_start_ms: i64,
    accumulated_playtime_secs: u64,
    /// The host's I/O (Zig 0.16+): slot files, the save directory, and the playtime clock.
    io: std.Io,

    pub fn init(allocator: std.mem.Allocator, io: std.Io, save_dir: []const u8) !SaveManager {
        const owned_dir = try allocator.dupe(u8, save_dir);
        var sm = SaveManager{
            .allocator = allocator,
            .io = io,
            .save_dir = owned_dir,
            .slots = undefined,
            .session_start_ms = now_ms(io),
            .accumulated_playtime_secs = 0,
        };
        for (0..MAX_SLOTS + 1) |i| {
            sm.slots[i] = SaveSlotInfo{ .slot_id = @intCast(i) };
        }
        sm.refresh_slots();
        return sm;
    }

    pub fn deinit(self: *SaveManager) void {
        self.allocator.free(self.save_dir);
        self.* = undefined;
    }

    /// Computes total playtime in seconds (accumulated prior save time + current session elapsed seconds).
    pub fn current_playtime_secs(self: *const SaveManager) u64 {
        const now = now_ms(self.io);
        const elapsed_ms = @max(0, now - self.session_start_ms);
        return self.accumulated_playtime_secs + @as(u64, @intCast(@divTrunc(elapsed_ms, 1000)));
    }

    /// Formats the file path for a slot (`quicksave.sav` for slot 0, `slot_N.sav` for 1..8).
    pub fn format_slot_path(self: *const SaveManager, slot_id: u8, buf: []u8) ![]const u8 {
        if (slot_id > MAX_SLOTS) return SaveError.InvalidSlotId;
        if (slot_id == QUICKSAVE_SLOT) {
            return std.fmt.bufPrint(buf, "{s}/quicksave.sav", .{self.save_dir});
        } else {
            return std.fmt.bufPrint(buf, "{s}/slot_{d}.sav", .{ self.save_dir, slot_id });
        }
    }

    /// Formats the backup file path (`.sav.bak`) for a slot (P17-02).
    pub fn format_backup_path(self: *const SaveManager, slot_id: u8, buf: []u8) ![]const u8 {
        if (slot_id > MAX_SLOTS) return SaveError.InvalidSlotId;
        if (slot_id == QUICKSAVE_SLOT) {
            return std.fmt.bufPrint(buf, "{s}/quicksave.sav.bak", .{self.save_dir});
        } else {
            return std.fmt.bufPrint(buf, "{s}/slot_{d}.sav.bak", .{ self.save_dir, slot_id });
        }
    }

    fn format_temp_path(self: *const SaveManager, slot_id: u8, buf: []u8) ![]const u8 {
        if (slot_id > MAX_SLOTS) return SaveError.InvalidSlotId;
        if (slot_id == QUICKSAVE_SLOT) {
            return std.fmt.bufPrint(buf, "{s}/quicksave.sav.tmp", .{self.save_dir});
        } else {
            return std.fmt.bufPrint(buf, "{s}/slot_{d}.sav.tmp", .{ self.save_dir, slot_id });
        }
    }

    /// Inspects a single save file on disk and returns its SaveMetadata if valid.
    fn inspect_file(self: *const SaveManager, path: []const u8) !SaveMetadata {
        const file = try std.Io.Dir.cwd().openFile(self.io, path, .{});
        defer file.close(self.io);
        var buf: [4096]u8 = undefined;
        var reader = file.reader(self.io, &buf);
        return try inspect_save_stream(self.allocator, &reader.interface);
    }

    /// Scans the save directory and refreshes slot occupancy, metadata, and corruption/backup flags (P17-02).
    pub fn refresh_slots(self: *SaveManager) void {
        var slot_id: u8 = 0;
        while (slot_id <= MAX_SLOTS) : (slot_id += 1) {
            var info = SaveSlotInfo{ .slot_id = slot_id };
            var path_buf: [std.fs.max_path_bytes]u8 = undefined;
            var bak_buf: [std.fs.max_path_bytes]u8 = undefined;

            const slot_path = self.format_slot_path(slot_id, &path_buf) catch continue;
            const bak_path = self.format_backup_path(slot_id, &bak_buf) catch continue;

            // Check if backup exists and is valid
            const bak_meta: ?SaveMetadata = self.inspect_file(bak_path) catch null;
            info.has_backup = (bak_meta != null);

            if (self.inspect_file(slot_path)) |meta| {
                info.occupied = true;
                info.corrupted = false;
                info.metadata = meta;
            } else |err| {
                if (err == error.FileNotFound) {
                    if (bak_meta) |bm| {
                        // Primary file missing, but valid backup exists
                        info.occupied = true;
                        info.corrupted = true;
                        info.metadata = bm;
                    }
                } else {
                    // Primary file exists on disk but failed integrity check
                    info.occupied = true;
                    info.corrupted = true;
                    if (bak_meta) |bm| {
                        info.metadata = bm;
                    }
                }
            }

            self.slots[slot_id] = info;
        }
    }

    /// Returns metadata and status for a slot (0..8).
    pub fn get_slot_info(self: *const SaveManager, slot_id: u8) ?SaveSlotInfo {
        if (slot_id > MAX_SLOTS) return null;
        return self.slots[slot_id];
    }

    /// Saves simulation state to the specified slot (0..8), preserving any existing valid save as `.sav.bak` (P17-02).
    pub fn save_slot(
        self: *SaveManager,
        slot_id: u8,
        world: *const World,
        spatial: ?*const SpatialSystem,
        vm: ?*const VM,
        description: []const u8,
    ) !SaveMetadata {
        return self.save_slot_versioned(slot_id, world, spatial, vm, null, description);
    }

    /// Saves a slot with the temporal hypervisor envelope (P31-04, D-048).
    pub fn save_slot_with_temporal(
        self: *SaveManager,
        slot_id: u8,
        world: *const World,
        spatial: ?*const SpatialSystem,
        vm: ?*const VM,
        temporal: *const TemporalHypervisor,
        description: []const u8,
    ) !SaveMetadata {
        return self.save_slot_versioned(slot_id, world, spatial, vm, temporal, description);
    }

    fn save_slot_versioned(
        self: *SaveManager,
        slot_id: u8,
        world: *const World,
        spatial: ?*const SpatialSystem,
        vm: ?*const VM,
        temporal: ?*const TemporalHypervisor,
        description: []const u8,
    ) !SaveMetadata {
        if (slot_id > MAX_SLOTS) return SaveError.InvalidSlotId;

        try std.Io.Dir.cwd().createDirPath(self.io, self.save_dir);

        var path_buf: [std.fs.max_path_bytes]u8 = undefined;
        var bak_buf: [std.fs.max_path_bytes]u8 = undefined;
        var tmp_buf: [std.fs.max_path_bytes]u8 = undefined;
        const slot_path = try self.format_slot_path(slot_id, &path_buf);
        const bak_path = try self.format_backup_path(slot_id, &bak_buf);
        const tmp_path = try self.format_temp_path(slot_id, &tmp_buf);

        const options = SaveOptions{
            .thumbnail = self.thumbnails,
            .slot_id = slot_id,
            .playtime_secs = self.current_playtime_secs(),
            .description = description,
            .timestamp = std.Io.Timestamp.now(self.io, .real).toSeconds(),
            .program = self.program,
        };

        var keep_tmp = false;
        errdefer if (!keep_tmp) std.Io.Dir.cwd().deleteFile(self.io, tmp_path) catch {};

        const meta = blk: {
            const tmp_file = try std.Io.Dir.cwd().createFile(self.io, tmp_path, .{ .truncate = true });
            defer tmp_file.close(self.io);
            var buf: [4096]u8 = undefined;
            var file_writer = tmp_file.writer(self.io, &buf);
            const m = if (temporal) |hypervisor|
                try write_save_state_with_temporal(self.allocator, &file_writer.interface, world, spatial, vm, hypervisor, options)
            else
                try write_save_state(self.allocator, &file_writer.interface, world, spatial, vm, options);
            try file_writer.interface.flush();
            break :blk m;
        };

        // If an existing valid save is present at slot_path, preserve it as slot_path.bak before replacing
        var backed_up = false;
        if (self.inspect_file(slot_path)) |_| {
            if (std.Io.Dir.cwd().copyFile(slot_path, std.Io.Dir.cwd(), bak_path, self.io, .{})) |_| {
                backed_up = true;
            } else |_| {}
        } else |_| {}

        try std.Io.Dir.cwd().rename(tmp_path, std.Io.Dir.cwd(), slot_path, self.io);
        keep_tmp = true;

        const has_bak = backed_up or (self.inspect_file(bak_path) catch null) != null;
        self.slots[slot_id] = SaveSlotInfo{
            .slot_id = slot_id,
            .occupied = true,
            .corrupted = false,
            .has_backup = has_bak,
            .recovered_from_backup = false,
            .metadata = meta,
        };

        return meta;
    }

    /// Loads simulation state from the specified slot (0..8).
    /// Automatically recovers from `.sav.bak` if the primary save file is corrupted or truncated (P17-02, D-020).
    pub fn load_slot(
        self: *SaveManager,
        slot_id: u8,
        world: *World,
        spatial: ?*SpatialSystem,
        vm: ?*VM,
    ) !LoadResult {
        return self.load_slot_versioned(slot_id, world, spatial, vm, null);
    }

    /// Loads a slot with the temporal hypervisor envelope (P31-04, D-048).
    pub fn load_slot_with_temporal(
        self: *SaveManager,
        slot_id: u8,
        world: *World,
        spatial: ?*SpatialSystem,
        vm: ?*VM,
        temporal: *TemporalHypervisor,
    ) !LoadResult {
        return self.load_slot_versioned(slot_id, world, spatial, vm, temporal);
    }

    fn load_slot_versioned(
        self: *SaveManager,
        slot_id: u8,
        world: *World,
        spatial: ?*SpatialSystem,
        vm: ?*VM,
        temporal: ?*TemporalHypervisor,
    ) !LoadResult {
        self.last_load_succeeded = false;
        self.last_load_restarted_routines = false;
        if (slot_id > MAX_SLOTS) return SaveError.InvalidSlotId;

        var path_buf: [std.fs.max_path_bytes]u8 = undefined;
        var bak_buf: [std.fs.max_path_bytes]u8 = undefined;
        const slot_path = try self.format_slot_path(slot_id, &path_buf);
        const bak_path = try self.format_backup_path(slot_id, &bak_buf);

        // 1. Attempt primary save file
        if (std.Io.Dir.cwd().openFile(self.io, slot_path, .{})) |file| {
            defer file.close(self.io);
            var buf: [4096]u8 = undefined;
            var file_reader = file.reader(self.io, &buf);
            const loaded = if (temporal) |hypervisor|
                read_save_state_with_temporal_for(self.allocator, &file_reader.interface, world, spatial, vm, hypervisor, self.program)
            else
                read_save_state_for(self.allocator, &file_reader.interface, world, spatial, vm, self.program);
            if (loaded) |meta| {
                self.last_load_succeeded = true;
                self.last_load_restarted_routines = meta.routines_restarted;
                self.accumulated_playtime_secs = meta.playtime_secs;
                self.session_start_ms = now_ms(self.io);
                self.slots[slot_id].occupied = true;
                self.slots[slot_id].corrupted = false;
                self.slots[slot_id].recovered_from_backup = false;
                self.slots[slot_id].metadata = meta;
                return LoadResult{
                    .metadata = meta,
                    .recovered_from_backup = false,
                };
            } else |err| {
                // A save from another build is intact, so its backup is no better: refuse it
                // rather than quietly load an older save (D-162).
                if (err == SaveError.SaveFromOtherBuild or err == SaveError.SaveNotTranslatable) return err;
                // Primary file failed checksum/magic/version/EOF -> fall through to backup recovery
                self.slots[slot_id].corrupted = true;
            }
        } else |err| {
            if (err != error.FileNotFound) return err;
        }

        // 2. Corrupted or missing primary file: attempt recovery from .sav.bak (P17-02)
        const bak_file = std.Io.Dir.cwd().openFile(self.io, bak_path, .{}) catch |err| {
            if (err == error.FileNotFound) {
                if (self.slots[slot_id].corrupted) return SaveError.CorruptedSaveUnrecoverable;
                return SaveError.EmptySlot;
            }
            return err;
        };
        defer bak_file.close(self.io);
        var bak_buf_io: [4096]u8 = undefined;
        var bak_reader = bak_file.reader(self.io, &bak_buf_io);

        const recovered_meta = if (temporal) |hypervisor|
            read_save_state_with_temporal_for(self.allocator, &bak_reader.interface, world, spatial, vm, hypervisor, self.program) catch {
                return SaveError.CorruptedSaveUnrecoverable;
            }
        else
            read_save_state_for(self.allocator, &bak_reader.interface, world, spatial, vm, self.program) catch {
                return SaveError.CorruptedSaveUnrecoverable;
            };

        self.last_load_succeeded = true;
        self.last_load_restarted_routines = recovered_meta.routines_restarted;
        // Self-heal primary slot file from the verified backup
        std.Io.Dir.cwd().copyFile(bak_path, std.Io.Dir.cwd(), slot_path, self.io, .{}) catch {};

        self.accumulated_playtime_secs = recovered_meta.playtime_secs;
        self.session_start_ms = now_ms(self.io);
        self.slots[slot_id] = SaveSlotInfo{
            .slot_id = slot_id,
            .occupied = true,
            .corrupted = false,
            .has_backup = true,
            .recovered_from_backup = true,
            .metadata = recovered_meta,
        };

        return LoadResult{
            .metadata = recovered_meta,
            .recovered_from_backup = true,
        };
    }

    /// Saves state to dedicated Quick-Save slot 0 (`quicksave.sav`, P17-02).
    pub fn quick_save(
        self: *SaveManager,
        world: *const World,
        spatial: ?*const SpatialSystem,
        vm: ?*const VM,
    ) !SaveMetadata {
        return self.save_slot(QUICKSAVE_SLOT, world, spatial, vm, "Quick Save");
    }

    pub fn quick_save_with_temporal(
        self: *SaveManager,
        world: *const World,
        spatial: ?*const SpatialSystem,
        vm: ?*const VM,
        temporal: *const TemporalHypervisor,
    ) !SaveMetadata {
        return self.save_slot_with_temporal(QUICKSAVE_SLOT, world, spatial, vm, temporal, "Quick Save");
    }

    /// Restores state from dedicated Quick-Save slot 0 (`quicksave.sav`, P17-02).
    pub fn quick_load(
        self: *SaveManager,
        world: *World,
        spatial: ?*SpatialSystem,
        vm: ?*VM,
    ) !LoadResult {
        return self.load_slot(QUICKSAVE_SLOT, world, spatial, vm);
    }

    pub fn quick_load_with_temporal(
        self: *SaveManager,
        world: *World,
        spatial: ?*SpatialSystem,
        vm: ?*VM,
        temporal: *TemporalHypervisor,
    ) !LoadResult {
        return self.load_slot_with_temporal(QUICKSAVE_SLOT, world, spatial, vm, temporal);
    }

    /// Deletes a save slot and its backup file from disk.
    pub fn delete_slot(self: *SaveManager, slot_id: u8) !void {
        if (slot_id > MAX_SLOTS) return SaveError.InvalidSlotId;

        var path_buf: [std.fs.max_path_bytes]u8 = undefined;
        var bak_buf: [std.fs.max_path_bytes]u8 = undefined;
        const slot_path = try self.format_slot_path(slot_id, &path_buf);
        const bak_path = try self.format_backup_path(slot_id, &bak_buf);

        std.Io.Dir.cwd().deleteFile(self.io, slot_path) catch {};
        std.Io.Dir.cwd().deleteFile(self.io, bak_path) catch {};
        self.slots[slot_id] = SaveSlotInfo{ .slot_id = slot_id };
    }
};

// ============================================================================
// Unit Tests (P17-01, P17-02)
// ============================================================================

test "P17-01: RGB332 thumbnail pixel packing and generation" {
    const testing = std.testing;

    const packed_gold = pack_rgb332(250, 204, 21);
    const unpacked = unpack_rgb332(packed_gold);
    try testing.expect(unpacked.r >= 200);
    try testing.expect(unpacked.g >= 170);
    try testing.expect(unpacked.b <= 85);

    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const tavern = try world.intern_entity("Tavern");
    const cat = try world.intern_entity("Cat");
    const wp = try spatial.graph.add_waypoint(tavern, 10, 0, "Bar");
    try spatial.register_entity(cat, wp, 4);

    const thumb = generate_thumbnail(&world, &spatial, "Stage", null);
    try testing.expectEqual(@as(usize, THUMB_SIZE), thumb.len);

    // Ensure non-zero pixels and hearth/actor variation
    var non_zero: usize = 0;
    for (thumb) |px| {
        if (px != 0) non_zero += 1;
    }
    try testing.expect(non_zero == THUMB_SIZE);
}

test "P17-01: .sav stream serialization, metadata headers, and World/Spatial/VM restoration" {
    const testing = std.testing;
    const bytecode_mod = @import("bytecode.zig");

    var world = try World.init(testing.allocator, 512 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();

    const tavern = try world.intern_entity("Tavern");
    const cellar = try world.intern_entity("CellarRoom");
    const guard = try world.intern_entity("Guard");
    const cheese = try world.intern_entity("Cheese");
    const carries = try world.intern_relation("Carries", .set);

    const wp1 = try spatial.graph.add_waypoint(tavern, 0, 0, "Hearth");
    const wp2 = try spatial.graph.add_waypoint(cellar, 30, 0, "Cellar");
    try spatial.graph.connect(wp1, wp2, null);
    try spatial.register_entity(guard, wp1, 5);
    _ = try spatial.walk_to(guard, wp2);

    try world.remember(guard, carries, cheese.to_int(), 25);
    _ = world.step_tick();
    _ = world.step_tick();
    _ = spatial.step_tick();

    var chunk = bytecode_mod.BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    _ = try chunk.emit_op(.halt);

    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();
    vm.current_scene = cellar;
    const fid = try vm.spawn_routine(guard, 0);
    try vm.fibers.items[0].push(99);
    vm.fibers.items[0].state = .{ .waiting_ticks = 12 };
    _ = fid;

    // Serialize to memory buffer
    var save_buf = std.array_list.Managed(u8).init(testing.allocator);
    defer save_buf.deinit();
    var save_lw = ListWriter.init(&save_buf);

    const written_meta = try write_save_state(
        testing.allocator,
        &save_lw.writer,
        &world,
        &spatial,
        &vm,
        .{
            .slot_id = 3,
            .playtime_secs = 142,
            .timestamp = 1700000000,
            .description = "Cellar Patrol Mid-Walk",
        },
    );

    try testing.expectEqual(@as(u8, 3), written_meta.slot_id);
    try testing.expectEqual(@as(u64, 2), written_meta.current_tick);
    try testing.expectEqual(@as(u64, 142), written_meta.playtime_secs);
    try testing.expectEqualStrings("CellarRoom", written_meta.get_scene_name());
    try testing.expectEqualStrings("Cellar Patrol Mid-Walk", written_meta.get_description());
    try testing.expectEqual(@as(u8, 1), written_meta.actor_count);

    // Inspect stream without mutating world
    var inspect_stream: std.Io.Reader = .fixed(save_buf.items);
    const inspected = try inspect_save_stream(testing.allocator, &inspect_stream);
    try testing.expectEqual(@as(u64, 2), inspected.current_tick);
    try testing.expectEqualStrings("CellarRoom", inspected.get_scene_name());

    // Mutate live world, spatial, and VM forward
    _ = world.forget(guard, carries, cheese.to_int());
    _ = world.step_tick();
    _ = world.step_tick();
    vm.current_scene = tavern;
    vm.fibers.items[0].state = .{ .halted = {} };
    spatial.agents.getPtr(guard).?.pos = .{ .x = 999, .y = 999 };

    // Restore from .sav buffer
    var restore_stream: std.Io.Reader = .fixed(save_buf.items);
    const restored_meta = try read_save_state(
        testing.allocator,
        &restore_stream,
        &world,
        &spatial,
        &vm,
    );

    try testing.expectEqual(@as(u64, 2), restored_meta.current_tick);
    try testing.expectEqual(@as(u64, 2), world.current_tick);
    try testing.expect(world.has_fact(guard, carries, cheese.to_int()));
    try testing.expectEqual(cellar, vm.current_scene.?);
    try testing.expectEqual(@as(usize, 1), vm.fibers.items.len);
    try testing.expectEqual(@as(u32, 99), try vm.fibers.items[0].peek());
    try testing.expectEqual(FiberStateTag.waiting_ticks, std.meta.activeTag(vm.fibers.items[0].state));
    try testing.expectEqual(@as(i32, 5), spatial.agents.get(guard).?.pos.x);
    try testing.expect(spatial.agents.get(guard).?.is_moving);
}

test "P17-01: .sav rejects corrupted CRC32, invalid magic, and unsupported versions" {
    const testing = std.testing;

    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();

    var save_buf = std.array_list.Managed(u8).init(testing.allocator);
    defer save_buf.deinit();
    var lw2 = ListWriter.init(&save_buf);
    _ = try write_save_state(testing.allocator, &lw2.writer, &world, null, null, .{});

    // 1. Corrupt payload byte -> ChecksumMismatch
    var corrupted = try testing.allocator.dupe(u8, save_buf.items);
    defer testing.allocator.free(corrupted);
    corrupted[corrupted.len - 1] ^= 0xFF;

    var s1: std.Io.Reader = .fixed(corrupted);
    try testing.expectError(SaveError.ChecksumMismatch, read_save_state(testing.allocator, &s1, &world, null, null));

    // 2. Corrupt magic header -> InvalidSaveMagic
    var bad_magic = try testing.allocator.dupe(u8, save_buf.items);
    defer testing.allocator.free(bad_magic);
    bad_magic[0] = 'X';

    var s2: std.Io.Reader = .fixed(bad_magic);
    try testing.expectError(SaveError.InvalidSaveMagic, read_save_state(testing.allocator, &s2, &world, null, null));
    // A save written before 1.0 is named as such (D-174).
    const old_save = try testing.allocator.dupe(u8, save_buf.items);
    defer testing.allocator.free(old_save);
    @memcpy(old_save[0..4], &PRE_1_0_SAVE_MAGIC);
    var s_old: std.Io.Reader = .fixed(old_save);
    try testing.expectError(SaveError.SaveFromBeforeOne, read_save_state(testing.allocator, &s_old, &world, null, null));

    // 3. Unsupported version -> UnsupportedSaveVersion
    var bad_ver = try testing.allocator.dupe(u8, save_buf.items);
    defer testing.allocator.free(bad_ver);
    bad_ver[4] = 99;

    var s3: std.Io.Reader = .fixed(bad_ver);
    try testing.expectError(SaveError.UnsupportedSaveVersion, read_save_state(testing.allocator, &s3, &world, null, null));

    var message_buf: [128]u8 = undefined;
    try testing.expectEqualStrings(
        "unsupported .sav format version 99; this engine supports versions 1 through 6",
        format_unsupported_version(&message_buf, version_from_bytes(bad_ver).?),
    );
}

test "P17-02: SaveManager numbered slots, quick-save/load, and corrupted save .bak recovery" {
    const testing = std.testing;

    var tmp_dir = testing.tmpDir(.{});
    defer tmp_dir.cleanup();

    const base_path = try tmp_dir.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(base_path);

    var sm = try SaveManager.init(testing.allocator, testing.io, base_path);
    defer sm.deinit();

    var world = try World.init(testing.allocator, 512 * 1024);
    defer world.deinit();

    const cat = try world.intern_entity("Cat");
    const cheese = try world.intern_entity("Cheese");
    const carries = try world.intern_relation("Carries", .set);

    // 1. Quick-Save at Tick 5
    for (0..5) |_| _ = world.step_tick();
    try world.remember(cat, carries, cheese.to_int(), 0);
    _ = try sm.quick_save(&world, null, null);
    try testing.expect(sm.get_slot_info(QUICKSAVE_SLOT).?.occupied);

    // Advance and clear fact, then Quick-Load
    _ = world.forget(cat, carries, cheese.to_int());
    _ = world.step_tick();
    try testing.expectEqual(@as(u64, 6), world.current_tick);

    const ql_res = try sm.quick_load(&world, null, null);
    try testing.expect(!ql_res.recovered_from_backup);
    try testing.expectEqual(@as(u64, 5), world.current_tick);
    try testing.expect(world.has_fact(cat, carries, cheese.to_int()));

    // 2. Save Slot 1 at Tick 5 (creates initial slot_1.sav)
    _ = try sm.save_slot(1, &world, null, null, "First Save at Tick 5");

    // Advance to Tick 10 and save Slot 1 again (preserves Tick 5 in slot_1.sav.bak)
    for (0..5) |_| _ = world.step_tick();
    _ = try sm.save_slot(1, &world, null, null, "Second Save at Tick 10");
    try testing.expect(sm.get_slot_info(1).?.has_backup);

    // Corrupt primary slot_1.sav on disk!
    var slot1_path_buf: [256]u8 = undefined;
    const slot1_path = try sm.format_slot_path(1, &slot1_path_buf);
    {
        const f = try std.Io.Dir.cwd().openFile(testing.io, slot1_path, .{ .mode = .read_write });
        defer f.close(testing.io);
        try f.writePositionalAll(testing.io, "CORRUPTED_BYTES!", 20);
    }

    sm.refresh_slots();
    try testing.expect(sm.get_slot_info(1).?.corrupted);
    try testing.expect(sm.get_slot_info(1).?.has_backup);

    // Load Slot 1: should automatically recover Tick 5 state from slot_1.sav.bak and repair slot_1.sav!
    const recovered = try sm.load_slot(1, &world, null, null);
    try testing.expect(recovered.recovered_from_backup);
    try testing.expectEqual(@as(u64, 5), world.current_tick);
    try testing.expect(!sm.get_slot_info(1).?.corrupted);

    // Delete Slot 1
    try sm.delete_slot(1);
    try testing.expect(!sm.get_slot_info(1).?.occupied);
}

const TestPainter = struct {
    fn backdrop(scene: []const u8, x: usize, y: usize) ?u8 {
        if (!std.mem.eql(u8, scene, "Marsh")) return null;
        return if (x == 0 and y == 0) pack_rgb332(0, 255, 0) else null;
    }
    fn actor(name: []const u8) ?u8 {
        return if (std.mem.eql(u8, name, "Heron")) pack_rgb332(255, 0, 0) else null;
    }
};

test "P32-03d: thumbnails are neutral by default and take a painter's colours" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const marsh = try world.intern_entity("Marsh");
    const heron = try world.intern_entity("Heron");
    const frog = try world.intern_entity("Frog");
    const wp = try spatial.graph.add_waypoint(marsh, 10, 0, "Reeds");
    const wp2 = try spatial.graph.add_waypoint(marsh, 40, 0, "Pool");
    try spatial.register_entity(heron, wp, 4);
    try spatial.register_entity(frog, wp2, 4);

    const plain = generate_thumbnail(&world, &spatial, "Marsh", null);
    // Neutral stage: one colour above row 6, another below, gold actor dots.
    try testing.expectEqual(pack_rgb332(34, 38, 48), plain[0]);
    try testing.expectEqual(pack_rgb332(52, 56, 66), plain[11 * THUMB_WIDTH]);

    const painter = ThumbnailPainter{ .backdrop = TestPainter.backdrop, .actor = TestPainter.actor };
    const painted = generate_thumbnail(&world, &spatial, "Marsh", &painter);
    try testing.expectEqual(pack_rgb332(0, 255, 0), painted[0]);
    // Pixels the painter declines keep the default.
    try testing.expectEqual(plain[1], painted[1]);

    var red: usize = 0;
    var gold: usize = 0;
    for (painted) |px| {
        if (px == pack_rgb332(255, 0, 0)) red += 1;
        if (px == pack_rgb332(250, 204, 21)) gold += 1;
    }
    try testing.expectEqual(@as(usize, 1), red); // the heron
    try testing.expectEqual(@as(usize, 1), gold); // the frog, which the painter declines

    // Another scene is untouched by this painter's backdrop.
    const other = generate_thumbnail(&world, &spatial, "Moor", &painter);
    try testing.expectEqual(plain[0], other[0]);
}

test "P31-04: a save restores the hypervisor envelope; one without it stays readable" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const engine = try world.intern_entity("Engine");
    const room = try world.intern_entity("Room");
    const in_room = try world.intern_relation("InRoom", .property);
    _ = try world.remember(hero, in_room, room.to_int(), 0);

    var hypervisor = TemporalHypervisor.init(testing.allocator, &world);
    defer hypervisor.deinit();
    _ = try hypervisor.fork_branch(10, hero, engine);
    _ = try hypervisor.step_tick(null);

    var buffer = std.array_list.Managed(u8).init(testing.allocator);
    defer buffer.deinit();
    var buffer_lw = ListWriter.init(&buffer);
    const meta = try write_save_state_with_temporal(
        testing.allocator,
        &buffer_lw.writer,
        &world,
        null,
        null,
        &hypervisor,
        .{},
    );
    try testing.expectEqual(SAVE_VERSION, meta.version);

    // Move both the primary world and the branch past the saved state.
    _ = try world.remember(hero, in_room, engine.to_int(), 0);
    _ = try hypervisor.step_tick(null);

    var loaded_world = try World.init(testing.allocator, 1024 * 1024);
    defer loaded_world.deinit();
    var loaded_hypervisor = TemporalHypervisor.init(testing.allocator, &loaded_world);
    defer loaded_hypervisor.deinit();
    var stream: std.Io.Reader = .fixed(buffer.items);
    const loaded_meta = try read_save_state_with_temporal(
        testing.allocator,
        &stream,
        &loaded_world,
        null,
        null,
        &loaded_hypervisor,
    );
    try testing.expectEqual(SAVE_VERSION, loaded_meta.version);
    try testing.expect(loaded_world.has_fact(hero, in_room, room.to_int()));
    try testing.expectEqual(@as(u64, 1), loaded_hypervisor.ticks_elapsed);
    try testing.expect(loaded_hypervisor.branch_world.?.has_fact(hero, in_room, room.to_int()));
    try testing.expectEqual(@as(u64, 1), loaded_hypervisor.branch_world.?.current_tick);

    // A non-temporal reader skips the envelope and still restores the primary world.
    var plain_world = try World.init(testing.allocator, 1024 * 1024);
    defer plain_world.deinit();
    var plain_stream: std.Io.Reader = .fixed(buffer.items);
    const plain_meta = try read_save_state(testing.allocator, &plain_stream, &plain_world, null, null);
    try testing.expectEqual(SAVE_VERSION, plain_meta.version);
    try testing.expect(plain_world.has_fact(hero, in_room, room.to_int()));

    // A save written without the hypervisor remains readable, but cannot satisfy a temporal
    // restore: its temporal flag is 0.
    var legacy = std.array_list.Managed(u8).init(testing.allocator);
    defer legacy.deinit();
    var lw3 = ListWriter.init(&legacy);
    const legacy_meta = try write_save_state(testing.allocator, &lw3.writer, &world, null, null, .{});
    try testing.expectEqual(SAVE_VERSION, legacy_meta.version);
    var legacy_world = try World.init(testing.allocator, 1024 * 1024);
    defer legacy_world.deinit();
    var legacy_stream: std.Io.Reader = .fixed(legacy.items);
    _ = try read_save_state(testing.allocator, &legacy_stream, &legacy_world, null, null);

    var legacy_temporal_world = try World.init(testing.allocator, 1024 * 1024);
    defer legacy_temporal_world.deinit();
    var legacy_temporal = TemporalHypervisor.init(testing.allocator, &legacy_temporal_world);
    defer legacy_temporal.deinit();
    var legacy_temporal_stream: std.Io.Reader = .fixed(legacy.items);
    try testing.expectError(
        SaveError.MissingTemporalState,
        read_save_state_with_temporal(
            testing.allocator,
            &legacy_temporal_stream,
            &legacy_temporal_world,
            null,
            null,
            &legacy_temporal,
        ),
    );
}

test "P48-24: save loader rejects bad stack depths, bad motor ids, trailing bytes, and rolls back atomically" {
    const testing = std.testing;
    const bc = @import("bytecode.zig");
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const tavern = try world.intern_entity("Tavern");
    const loc = try world.intern_relation("At", .property);
    try world.remember(hero, loc, tavern.to_int(), 0);

    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const wp = try spatial.graph.add_waypoint(tavern, 0, 0, "Door");
    try spatial.register_entity(hero, wp, 2);

    var chunk = bc.BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    _ = try chunk.emit_op(.halt);
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();
    const fid = try vm.spawn_routine(hero, 0);
    vm.fibers.items[0].stack[0] = 42;
    vm.fibers.items[0].sp = 1;
    vm.fibers.items[0].local_base = 0;
    try vm.fibers.items[0].interrupt_stack.append(.{
        .pc = 0,
        .sp = 1,
        .state = .{ .ready = {} },
        .priority = 1,
        .local_base = 0,
    });
    _ = fid;

    var buf = std.array_list.Managed(u8).init(testing.allocator);
    defer buf.deinit();
    var lw = ListWriter.init(&buf);
    _ = try write_save_state(testing.allocator, &lw.writer, &world, &spatial, &vm, .{});

    // Helper to wrap a modified payload in a valid BSV1 envelope.
    const reseal = struct {
        fn build(alloc: std.mem.Allocator, payload: []const u8) ![]u8 {
            var out = try alloc.alloc(u8, 16 + payload.len);
            @memcpy(out[0..4], &SAVE_MAGIC);
            std.mem.writeInt(u32, out[4..8], SAVE_VERSION, .little);
            std.mem.writeInt(u32, out[8..12], std.hash.Crc32.hash(payload), .little);
            std.mem.writeInt(u32, out[12..16], @intCast(payload.len), .little);
            @memcpy(out[16..], payload);
            return out;
        }
    }.build;

    const orig_payload = buf.items[16..];

    // 1. Trailing byte after a valid payload is refused and rolls back World, Spatial, and VM.
    var trailing = try testing.allocator.alloc(u8, orig_payload.len + 1);
    defer testing.allocator.free(trailing);
    @memcpy(trailing[0..orig_payload.len], orig_payload);
    trailing[orig_payload.len] = 0xAA;
    const trailing_save = try reseal(testing.allocator, trailing);
    defer testing.allocator.free(trailing_save);

    world.current_tick = 99;
    try world.remember(hero, loc, hero.to_int(), 0);
    spatial.agents.getPtr(hero).?.pos.x = 777;
    vm.fibers.items[0].stack[0] = 888;
    var s_trail: std.Io.Reader = .fixed(trailing_save);
    try testing.expectError(SaveError.InvalidTemporalState, read_save_state(testing.allocator, &s_trail, &world, &spatial, &vm));
    try testing.expectEqual(@as(u64, 99), world.current_tick);
    try testing.expectEqual(@as(?u32, hero.to_int()), world.get_property(hero, loc));
    try testing.expectEqual(@as(i32, 777), spatial.agents.get(hero).?.pos.x);
    try testing.expectEqual(@as(u32, 888), vm.fibers.items[0].stack[0]);

    // 2. Fiber state waiting_motor > maxInt(u32) fails read_fiber_state with InvalidTemporalState.
    var bad_motor: [9]u8 = undefined;
    bad_motor[0] = 3;
    std.mem.writeInt(u64, bad_motor[1..9], @as(u64, std.math.maxInt(u32)) + 1, .little);
    var m_reader: std.Io.Reader = .fixed(&bad_motor);
    try testing.expectError(SaveError.InvalidTemporalState, read_fiber_state(&m_reader));

    // 3. VM sp > MAX_STACK and isp > MAX_STACK both fail read_vm_state (and when vm == null).
    var vm_buf = std.array_list.Managed(u8).init(testing.allocator);
    defer vm_buf.deinit();
    var vw = ListWriter.init(&vm_buf);
    try write_vm_state(&vw.writer, &vm, SAVE_VERSION);
    // Offset in write_vm_state: has_vm(1) + cur_scene(4) + next_fib_id(4) + fiber_count(4) + fid(4) + owner(4) + pc(4) = 25 -> sp_val(u16).
    const bad_sp = try testing.allocator.dupe(u8, vm_buf.items);
    defer testing.allocator.free(bad_sp);
    std.mem.writeInt(u16, bad_sp[25..27], vm_mod.MAX_STACK + 1, .little);
    var sp_reader: std.Io.Reader = .fixed(bad_sp);
    try testing.expectError(SaveError.InvalidTemporalState, read_vm_state(&sp_reader, &vm, SAVE_VERSION));
    sp_reader = .fixed(bad_sp);
    try testing.expectError(SaveError.InvalidTemporalState, read_vm_state(&sp_reader, null, SAVE_VERSION));
    try testing.expectEqual(@as(u32, 888), vm.fibers.items[0].stack[0]);

    // Offset to interrupt[0].isp: sp_val=1 -> sp_val_end(27) + active_prio(2) + stack(4) + fiber_state(9) + local_base(2) + int_depth(2) + ipc(4) = 50.
    const bad_isp = try testing.allocator.dupe(u8, vm_buf.items);
    defer testing.allocator.free(bad_isp);
    std.mem.writeInt(u16, bad_isp[50..52], vm_mod.MAX_STACK + 1, .little);
    var isp_reader: std.Io.Reader = .fixed(bad_isp);
    try testing.expectError(SaveError.InvalidTemporalState, read_vm_state(&isp_reader, &vm, SAVE_VERSION));
    isp_reader = .fixed(bad_isp);
    try testing.expectError(SaveError.InvalidTemporalState, read_vm_state(&isp_reader, null, SAVE_VERSION));
}

test "P48-25: load_from_other_build syncs spatial room/position and deduplicates when-each rows" {
    const testing = std.testing;
    const compiler = @import("compiler.zig");
    const v1 =
        \\save version 3
        \\scene: Quay
        \\cast: Hero
        \\marks: Dock
        \\scene: Hold
        \\marks: Hatch
        \\when each Holds(who, _):
        \\  remember Saw(who)
    ;
    const v2 =
        \\save version 3
        \\entity Extra
        \\scene: Quay
        \\cast: Hero
        \\marks: Dock
        \\scene: Hold
        \\marks: Hatch
        \\when each Holds(who, _):
        \\  remember Saw(who)
    ;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    {
        var world = try World.init(testing.allocator, 256 * 1024);
        defer world.deinit();
        var spatial = SpatialSystem.init(testing.allocator);
        defer spatial.deinit();
        var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, v1);
        defer compiled.deinit();
        var vm = VM.init(testing.allocator, &world, &compiled.chunk);
        defer vm.deinit();
        vm.spatial = &spatial;
        try vm.load_compiled_rules(&compiled);
        const hero = world.lookup_entity("Hero").?;
        const hold = world.lookup_entity("Hold").?;
        const hatch = spatial.graph.find_waypoint_in_room(hold, "Hatch").?;
        try spatial.register_entity(hero, hatch, 2);
        try vm.transition_to_scene(hold);
        const holds = try world.intern_relation_kind("Holds", .set, .entity);
        const oar = try world.intern_entity("Oar");
        const bell = try world.intern_entity("Bell");
        // Two facts matching `when each Holds(who, _)` with wildcard `_` yield duplicate `who` rows.
        try world.remember(hero, holds, oar.to_int(), 0);
        try world.remember(hero, holds, bell.to_int(), 0);
        var lw = ListWriter.init(&bytes);
        _ = try write_save_state(testing.allocator, &lw.writer, &world, &spatial, &vm, .{ .program = compiled.identity() });
    }

    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compiler.compile_source(testing.allocator, &world, &spatial, v2);
    defer compiled.deinit();
    var vm = VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try vm.load_compiled_rules(&compiled);

    const hero = world.lookup_entity("Hero").?;
    const quay = world.lookup_entity("Quay").?;
    const hold = world.lookup_entity("Hold").?;
    const dock = spatial.graph.find_waypoint_in_room(quay, "Dock").?;
    const hatch = spatial.graph.find_waypoint_in_room(hold, "Hatch").?;
    // Place hero mid-walk in Quay in the new session before loading the Hold save.
    try spatial.register_entity(hero, dock, 2);
    if (spatial.agents.getPtr(hero)) |ag| {
        ag.is_moving = true;
        ag.target_wp = hatch;
    }

    var stream: std.Io.Reader = .fixed(bytes.items);
    const meta = try read_save_state_for(testing.allocator, &stream, &world, &spatial, &vm, compiled.identity());
    try testing.expect(meta.routines_restarted);
    try testing.expectEqual(@as(?EntityId, hold), vm.current_scene);
    const ag = spatial.agents.get(hero).?;
    try testing.expectEqual(hatch, ag.current_wp);
    try testing.expect(!ag.is_moving);
    try testing.expect(ag.target_wp == null);
    // Duplicate matching rows for `who = Hero` were deduplicated to 1 entry.
    try testing.expectEqual(@as(usize, 1), vm.reactive_rules.items[0].rows.items.len);
}

test "read_fiber_state caps waiting_cond at the bytecode ceiling and read_vm_state rejects out-of-range PCs" {
    const testing = std.testing;

    // 1. waiting_cond past the 1 MiB ceiling fails read_fiber_state with InvalidTemporalState;
    // past 64 KiB it is a far program's condition (D-355) and reads.
    var bad_cond: [9]u8 = undefined;
    bad_cond[0] = 2;
    std.mem.writeInt(u64, bad_cond[1..9], @as(u64, MAX_BYTECODE_LEN) + 1, .little);
    var c_reader: std.Io.Reader = .fixed(&bad_cond);
    try testing.expectError(SaveError.InvalidTemporalState, read_fiber_state(&c_reader));
    std.mem.writeInt(u64, bad_cond[1..9], @as(u64, std.math.maxInt(u16)) + 1, .little);
    var far_reader: std.Io.Reader = .fixed(&bad_cond);
    try testing.expectEqual(@as(u32, std.math.maxInt(u16) + 1), (try read_fiber_state(&far_reader)).waiting_cond);

    // 2. Fiber pc > code.len and interrupt ipc > code.len fail against a non-empty chunk.
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var chunk = @import("bytecode.zig").BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    _ = try chunk.emit_op(.halt);
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();
    _ = try vm.spawn_routine(.none, 0);
    vm.fibers.items[0].state = .{ .waiting_cond = 0 };
    try vm.fibers.items[0].interrupt_stack.append(.{
        .pc = 0,
        .sp = 0,
        .state = .{ .ready = {} },
        .priority = 0,
        .local_base = 0,
    });

    var vm_buf = std.array_list.Managed(u8).init(testing.allocator);
    defer vm_buf.deinit();
    var vw = ListWriter.init(&vm_buf);
    try write_vm_state(&vw.writer, &vm, SAVE_VERSION);

    // Offset to fiber[0].pc: has_vm(1) + cur_scene(4) + next_fib_id(4) + fiber_count(4) + fid(4) + owner(4) = 21.
    const bad_pc = try testing.allocator.dupe(u8, vm_buf.items);
    defer testing.allocator.free(bad_pc);
    std.mem.writeInt(u32, bad_pc[21..25], 2, .little);
    var r_pc: std.Io.Reader = .fixed(bad_pc);
    try testing.expectError(SaveError.InvalidTemporalState, read_vm_state(&r_pc, &vm, SAVE_VERSION));

    // Offset to fiber[0].state waiting_cond value: 21 + pc(4) + sp(2) + prio(2) + tag(1) = 30.
    const bad_wcond = try testing.allocator.dupe(u8, vm_buf.items);
    defer testing.allocator.free(bad_wcond);
    std.mem.writeInt(u64, bad_wcond[30..38], 1, .little);
    var r_wc: std.Io.Reader = .fixed(bad_wcond);
    try testing.expectError(SaveError.InvalidTemporalState, read_vm_state(&r_wc, &vm, SAVE_VERSION));

    // Offset to interrupt[0].ipc: 38 + local_base(2) + int_depth(2) = 42.
    const bad_ipc = try testing.allocator.dupe(u8, vm_buf.items);
    defer testing.allocator.free(bad_ipc);
    std.mem.writeInt(u32, bad_ipc[42..46], 2, .little);
    var r_ipc: std.Io.Reader = .fixed(bad_ipc);
    try testing.expectError(SaveError.InvalidTemporalState, read_vm_state(&r_ipc, &vm, SAVE_VERSION));
}

test "SaveManager preserves existing slot on failed write and handles paths longer than 256 bytes" {
    const testing = std.testing;
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();

    const sub_dir = try std.fs.path.join(testing.allocator, &.{
        ".zig-cache", "tmp", &tmp.sub_path,
        "segment_01_aaaaaaaaaa", "segment_02_bbbbbbbbbb", "segment_03_cccccccccc",
        "segment_04_dddddddddd", "segment_05_eeeeeeeeee", "segment_06_ffffffffff",
        "segment_07_gggggggggg", "segment_08_hhhhhhhhhh", "segment_09_iiiiiiiiii",
        "segment_10_jjjjjjjjjj", "segment_11_kkkkkkkkkk", "segment_12_llllllllll",
    });
    defer testing.allocator.free(sub_dir);
    try testing.expect(sub_dir.len > 260);

    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var chunk = @import("bytecode.zig").BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();
    const hero = try world.intern_entity("Hero");
    const gold = try world.intern_relation("Gold", .property);
    try world.remember(hero, gold, 42, 0);

    var sm = try SaveManager.init(testing.allocator, testing.io, sub_dir);
    defer sm.deinit();
    _ = try sm.save_slot(1, &world, null, &vm, "Initial");

    // A failing write (PendingWeavesNotDispatched) must leave slot 1 intact and clean up .tmp.
    try world.remember(hero, gold, 99, 0);
    try vm.pending_weaves.append(.{ .caster = hero, .draft = hero, .target = hero });
    try testing.expectError(error.PendingWeavesNotDispatched, sm.save_slot(1, &world, null, &vm, "Broken"));
    vm.pending_weaves.clearRetainingCapacity();

    var tmp_buf: [std.fs.max_path_bytes]u8 = undefined;
    const tmp_path = try sm.format_temp_path(1, &tmp_buf);
    try testing.expectError(error.FileNotFound, std.Io.Dir.cwd().openFile(testing.io, tmp_path, .{}));

    sm.refresh_slots();
    try testing.expect(sm.get_slot_info(1).?.occupied);
    try testing.expect(!sm.get_slot_info(1).?.corrupted);

    const loaded = try sm.load_slot(1, &world, null, &vm);
    try testing.expect(!loaded.recovered_from_backup);
    try testing.expectEqual(@as(?u32, 42), world.get_property(hero, gold));
}

test "D-236: the checked-in version 2 save restores its fibers' bookkeeping" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-2-fibers.sav", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expectEqual(@as(u32, 2), version_from_bytes(fixture).?);

    // The fixture was written from FIBER_SCRIPT with a plain and a hyper-temporal fiber; it is
    // read into an empty chunk, so its recorded entry points are not validated against this
    // build's code (a later compiler may lay the same script out differently).
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var chunk = @import("bytecode.zig").BytecodeChunk.init(testing.allocator);
    defer chunk.deinit();
    var vm = VM.init(testing.allocator, &world, &chunk);
    defer vm.deinit();
    var reader: std.Io.Reader = .fixed(fixture);
    const meta = try read_save_state(testing.allocator, &reader, &world, null, &vm);
    try testing.expectEqualStrings("D-236 compatibility fixture", meta.get_description());
    try testing.expectEqual(@as(usize, 2), vm.fibers.items.len);
    try testing.expectEqual(@as(?usize, 0), vm.fibers.items[0].routine_entry);
    try testing.expect(!vm.fibers.items[0].is_hyper_temporal);
    try testing.expect(vm.fibers.items[1].routine_entry == null);
    try testing.expect(vm.fibers.items[1].is_hyper_temporal);
}

test "D-282: a version 3 save keeps a walk's spot past its mark; a version 2 one reads with none" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    const gate = try spatial.graph.add_waypoint(yard, 0, 0, "Gate");
    const well = try spatial.graph.add_waypoint(yard, 20, 0, "Well");
    try spatial.graph.connect(gate, well, null);
    const hero = EntityId.from_int(7);
    try spatial.register_entity(hero, gate, 10);
    try testing.expect(try spatial.walk_to_spot(null, hero, well, .{ .x = 20, .y = -8 }, false));
    spatial.step_tick();

    for ([_]u32{ 2, SAVE_VERSION }) |version| {
        var bytes = std.array_list.Managed(u8).init(testing.allocator);
        defer bytes.deinit();
        var lw = ListWriter.init(&bytes);
        try write_spatial_state(&lw.writer, &spatial, version);
        var restored = SpatialSystem.init(testing.allocator);
        defer restored.deinit();
        var r: std.Io.Reader = .fixed(bytes.items);
        try read_spatial_state(&r, &restored, version);
        try testing.expectEqual(r.end, r.seek);
        const agent = restored.agents.get(hero).?;
        try testing.expectEqual(if (version >= 3) @as(?spatial_mod.Point2D, .{ .x = 20, .y = -8 }) else null, agent.spot);
    }

    // A spot byte other than 0 or 1 is refused.
    var buf: [64]u8 = undefined;
    var w: std.Io.Writer = .fixed(&buf);
    try w.writeByte(1);
    try w.writeInt(u32, 1, .little);
    try w.writeInt(u32, 7, .little);
    for ([_]i32{ 0, 0 }) |v| try w.writeInt(i32, v, .little);
    for ([_]u16{ 0, 0 }) |v| try w.writeInt(u16, v, .little);
    try w.writeInt(u32, 10, .little);
    try w.writeByte(0);
    try w.writeByte(1);
    for ([_]u16{ 0, 0 }) |v| try w.writeInt(u16, v, .little);
    try w.writeByte(2);
    var bad: std.Io.Reader = .fixed(w.buffered());
    try testing.expectError(SaveError.InvalidTemporalState, read_spatial_state(&bad, null, SAVE_VERSION));
}

test "D-285: the checked-in version 4 save restores a floor walk's turns" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-4-via.sav", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expectEqual(@as(u32, 4), version_from_bytes(fixture).?);
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var reader: std.Io.Reader = .fixed(fixture);
    const meta = try read_save_state(testing.allocator, &reader, &world, &spatial, null);
    try testing.expectEqualStrings("D-285 compatibility fixture", meta.get_description());
    const hero = world.lookup_entity("Hero").?;
    const agent = spatial.agents.get(hero).?;
    // Saved two ticks into a floor walk from Gate (0, 0) by (0, 10) and (20, 10) to (24, 6).
    try testing.expectEqual(spatial_mod.Point2D{ .x = 10, .y = 10 }, agent.pos);
    try testing.expectEqualSlices(spatial_mod.Point2D, &.{.{ .x = 20, .y = 10 }}, agent.via_left());
    try testing.expectEqual(@as(?spatial_mod.Point2D, .{ .x = 24, .y = 6 }), agent.spot);
    try testing.expect(agent.is_moving);
}

test "D-291: a version 5 save keeps how long a walker has waited; a version 4 one reads with no wait" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    const gate = try spatial.graph.add_waypoint(yard, 0, 0, "Gate");
    const well = try spatial.graph.add_waypoint(yard, 20, 0, "Well");
    try spatial.graph.connect(gate, well, null);
    const hero = EntityId.from_int(7);
    try spatial.register_entity(hero, gate, 4);
    try testing.expect(try spatial.walk_to(hero, well));
    spatial.agents.getPtr(hero).?.waited = 2;
    for ([_]u32{ 4, SAVE_VERSION }) |version| {
        var bytes = std.array_list.Managed(u8).init(testing.allocator);
        defer bytes.deinit();
        var lw = ListWriter.init(&bytes);
        try write_spatial_state(&lw.writer, &spatial, version);
        var restored = SpatialSystem.init(testing.allocator);
        defer restored.deinit();
        var r: std.Io.Reader = .fixed(bytes.items);
        try read_spatial_state(&r, &restored, version);
        try testing.expectEqual(r.end, r.seek);
        try testing.expectEqual(@as(u8, if (version >= 5) 2 else 0), restored.agents.get(hero).?.waited);
    }
    // A wait past `WAIT_TICKS` is refused.
    spatial.agents.getPtr(hero).?.waited = MotorAgent.WAIT_TICKS + 1;
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw = ListWriter.init(&bytes);
    try write_spatial_state(&lw.writer, &spatial, SAVE_VERSION);
    var bad: std.Io.Reader = .fixed(bytes.items);
    try testing.expectError(SaveError.InvalidTemporalState, read_spatial_state(&bad, null, SAVE_VERSION));
}

test "D-291: the checked-in version 5 save restores a walker's wait" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-5-wait.sav", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expectEqual(@as(u32, 5), version_from_bytes(fixture).?);
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var reader: std.Io.Reader = .fixed(fixture);
    const meta = try read_save_state(testing.allocator, &reader, &world, &spatial, null);
    try testing.expectEqualStrings("D-291 compatibility fixture", meta.get_description());
    const agent = spatial.agents.get(world.lookup_entity("Hero").?).?;
    // Saved one tick into a walk from Gate (0, 0) to Well (20, 0), having waited one tick.
    try testing.expectEqual(spatial_mod.Point2D{ .x = 5, .y = 0 }, agent.pos);
    try testing.expectEqual(@as(u8, 1), agent.waited);
    try testing.expect(agent.is_moving);
}

test "D-285: a version 4 save keeps a floor walk's turns; a version 3 one reads with none" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    const gate = try spatial.graph.add_waypoint(yard, 0, 0, "Gate");
    const well = try spatial.graph.add_waypoint(yard, 20, 0, "Well");
    try spatial.graph.connect(gate, well, null);
    const hero = EntityId.from_int(7);
    try spatial.register_entity(hero, gate, 4);
    const turns = [_]spatial_mod.Point2D{ .{ .x = 0, .y = 10 }, .{ .x = 20, .y = 10 } };
    try testing.expect(try spatial.walk_floor(null, hero, well, &turns, .{ .x = 24, .y = 6 }, false));
    spatial.step_tick();
    spatial.step_tick();
    spatial.step_tick();

    for ([_]u32{ 3, SAVE_VERSION }) |version| {
        var bytes = std.array_list.Managed(u8).init(testing.allocator);
        defer bytes.deinit();
        var lw = ListWriter.init(&bytes);
        try write_spatial_state(&lw.writer, &spatial, version);
        var restored = SpatialSystem.init(testing.allocator);
        defer restored.deinit();
        var r: std.Io.Reader = .fixed(bytes.items);
        try read_spatial_state(&r, &restored, version);
        try testing.expectEqual(r.end, r.seek);
        const agent = restored.agents.get(hero).?;
        if (version >= 4) {
            try testing.expectEqual(@as(u8, 2), agent.via_len);
            try testing.expectEqual(@as(u8, 1), agent.via_index);
            try testing.expectEqualSlices(spatial_mod.Point2D, turns[1..], agent.via_left());
        } else try testing.expectEqual(@as(u8, 0), agent.via_len);
    }

    // A count past the most turns, or a next turn past the count, is refused.
    for ([_][2]u8{ .{ 17, 0 }, .{ 1, 2 } }) |bad_via| {
        var buf: [64]u8 = undefined;
        var w: std.Io.Writer = .fixed(&buf);
        try w.writeByte(1);
        try w.writeInt(u32, 1, .little);
        try w.writeInt(u32, 7, .little);
        for ([_]i32{ 0, 0 }) |v| try w.writeInt(i32, v, .little);
        for ([_]u16{ 0, 0 }) |v| try w.writeInt(u16, v, .little);
        try w.writeInt(u32, 10, .little);
        try w.writeByte(0);
        try w.writeByte(1);
        for ([_]u16{ 0, 0 }) |v| try w.writeInt(u16, v, .little);
        try w.writeByte(0);
        try w.writeByte(bad_via[0]);
        try w.writeByte(bad_via[1]);
        var bad: std.Io.Reader = .fixed(w.buffered());
        try testing.expectError(SaveError.InvalidTemporalState, read_spatial_state(&bad, null, SAVE_VERSION));
    }
}

test "D-282: the checked-in version 3 save restores a walk's spot past its mark" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-3-spot.sav", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expectEqual(@as(u32, 3), version_from_bytes(fixture).?);
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var reader: std.Io.Reader = .fixed(fixture);
    const meta = try read_save_state(testing.allocator, &reader, &world, &spatial, null);
    try testing.expectEqualStrings("D-282 compatibility fixture", meta.get_description());
    const hero = world.lookup_entity("Hero").?;
    const agent = spatial.agents.get(hero).?;
    // Saved one tick into a walk from Gate (0, 0) to Well (20, 0) and on to (20, -8).
    try testing.expectEqual(spatial_mod.Point2D{ .x = 10, .y = 0 }, agent.pos);
    try testing.expectEqual(@as(?spatial_mod.Point2D, .{ .x = 20, .y = -8 }), agent.spot);
    try testing.expect(agent.is_moving);
}

test "D-220: a version 6 save keeps a walk over to act; a version 5 one reads as a plain walk" {
    const testing = std.testing;
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    const yard = EntityId.from_int(1);
    const gate = try spatial.graph.add_waypoint(yard, 0, 0, "Gate");
    const well = try spatial.graph.add_waypoint(yard, 20, 0, "Well");
    try spatial.graph.connect(gate, well, null);
    const hero = EntityId.from_int(7);
    try spatial.register_entity(hero, gate, 4);
    try testing.expect(try spatial.walk_to_act(null, hero, well));
    try testing.expect(spatial.agents.get(hero).?.to_act);
    for ([_]u32{ 5, SAVE_VERSION }) |version| {
        var bytes = std.array_list.Managed(u8).init(testing.allocator);
        defer bytes.deinit();
        var lw = ListWriter.init(&bytes);
        try write_spatial_state(&lw.writer, &spatial, version);
        var restored = SpatialSystem.init(testing.allocator);
        defer restored.deinit();
        var r: std.Io.Reader = .fixed(bytes.items);
        try read_spatial_state(&r, &restored, version);
        try testing.expectEqual(r.end, r.seek);
        try testing.expectEqual(version >= 6, restored.agents.get(hero).?.to_act);
    }
    // A flag byte other than 0 or 1 is refused.
    var bytes = std.array_list.Managed(u8).init(testing.allocator);
    defer bytes.deinit();
    var lw = ListWriter.init(&bytes);
    try write_spatial_state(&lw.writer, &spatial, SAVE_VERSION);
    bytes.items[bytes.items.len - 1] = 2;
    var bad: std.Io.Reader = .fixed(bytes.items);
    try testing.expectError(SaveError.InvalidTemporalState, read_spatial_state(&bad, null, SAVE_VERSION));
}

test "D-220: the checked-in version 6 save restores a walk over to act" {
    const testing = std.testing;
    const fixture = try std.Io.Dir.cwd().readFileAlloc(testing.io, "tests/fixtures/compat/format-6-act.sav", testing.allocator, .limited(1024 * 1024));
    defer testing.allocator.free(fixture);
    try testing.expectEqual(@as(u32, 6), version_from_bytes(fixture).?);
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var reader: std.Io.Reader = .fixed(fixture);
    const meta = try read_save_state(testing.allocator, &reader, &world, &spatial, null);
    try testing.expectEqualStrings("D-220 compatibility fixture", meta.get_description());
    const agent = spatial.agents.get(world.lookup_entity("Hero").?).?;
    // Saved one tick into a walk over to act from Gate (0, 0) to Well (20, 0).
    try testing.expectEqual(spatial_mod.Point2D{ .x = 4, .y = 0 }, agent.pos);
    try testing.expect(agent.is_moving and agent.to_act);
}
