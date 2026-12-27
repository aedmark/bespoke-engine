const std = @import("std");
const bytecode_mod = @import("bytecode.zig");
pub const lexer = @import("compiler/lexer.zig");
pub const parser = @import("compiler/parser.zig");
pub const codegen = @import("compiler/codegen.zig");

pub const Lexer = lexer.Lexer;
pub const Parser = parser.Parser;
pub const Codegen = codegen.Codegen;
pub const CompiledProgram = codegen.CompiledProgram;
pub const AST = parser.AST;

const world_mod = @import("world.zig");
const reserved_mod = @import("reserved.zig");
const image_mod = @import("image.zig");
const spatial_mod = @import("spatial.zig");
const dilemma_mod = @import("dilemma.zig");
const mml_mod = @import("mml.zig");
const command_mod = @import("command.zig");
const World = world_mod.World;
const SpatialSystem = spatial_mod.SpatialSystem;

pub const MAX_SOURCE_SIZE: usize = 16 * 1024 * 1024;

/// High-level compiler entry point: lowers BeSpoke DSL source text directly to VM bytecode (P4-01, P4-02, P4-03).
pub fn compile_source(
    allocator: std.mem.Allocator,
    world: *World,
    spatial: ?*SpatialSystem,
    source: []const u8,
) !CompiledProgram {
    return compile_source_with(allocator, world, spatial, source, null);
}

/// Reads the files a script names, such as `image X from "lamp.png"` (P46-04).
pub const FileSource = parser.FileSource;
pub const includes = @import("compiler/includes.zig");

/// `compile_source` with the files a script may name; the command line passes one that reads
/// beside the script, and every other caller passes null (P46-04, D-156).
pub fn compile_source_with(
    allocator: std.mem.Allocator,
    world: *World,
    spatial: ?*SpatialSystem,
    source: []const u8,
    files: ?FileSource,
) !CompiledProgram {
    return compile_reading(allocator, world, spatial, source, files, .current);
}

/// Which spellings a compile reads. `.old` also reads the ones 2.0 removed, as 1.x did; only
/// `upgrade` asks for it, to rewrite them (P76-08, D-392).
pub const Spellings = enum { current, old };

pub fn compile_reading(
    allocator: std.mem.Allocator,
    world: *World,
    spatial: ?*SpatialSystem,
    source: []const u8,
    files: ?FileSource,
    spellings: Spellings,
) !CompiledProgram {
    if (source.len > MAX_SOURCE_SIZE) return error.ScriptTooLarge;
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Includes expand first, so the program reads as one text in source order (D-169).
    var failure = includes.Failure{};
    const expanded = try includes.expand(alloc, source, files, &failure);

    var lex = Lexer.init(alloc, expanded.text);
    defer lex.deinit();

    var parse = try Parser.init(alloc, &lex);
    parse.files = files;
    parse.upgrading = spellings == .old;
    const ast = try parse.parse_program();

    const entry = Footprint.of(world, spatial);
    var cg = Codegen.init(allocator, world, spatial);
    cg.far = force_far;
    defer {
        for (cg.warnings.items) |w| allocator.free(w.message);
        cg.warnings.deinit(allocator);
    }
    return cg.compile(&ast) catch |err| {
        if (cg.far or !overflows(err)) return err;
        // A near program that overflows compiles again, whole, in far mode (D-355). The first
        // pass interned its names and placed its marks, so the second starts from an empty
        // World and SpatialSystem, which is lossless only if the caller passed empty ones.
        try restart_empty(world, spatial, entry);
        var far_cg = Codegen.init(allocator, world, spatial);
        far_cg.far = true;
        defer {
            for (far_cg.warnings.items) |w| allocator.free(w.message);
            far_cg.warnings.deinit(allocator);
        }
        return far_cg.compile(&ast);
    };
}

/// Tests set this to compile every program in far mode (P74-04, D-355), so the proof goldens
/// can show a far program runs as its near twin does.
pub var force_far: bool = false;

/// Whether a near compile failed only because the program outgrew the near forms (D-355).
fn overflows(err: anyerror) bool {
    return err == error.BytecodeTooLarge or err == error.JumpOffsetTooLarge;
}

/// What a World and SpatialSystem hold, compared with empty ones before a far rerun.
const Footprint = struct {
    entities: usize,
    relations: usize,
    facts: usize,
    tick: u64,
    names: usize,
    bounds: usize,
    places: usize,

    fn of(world: *const World, spatial: ?*const SpatialSystem) Footprint {
        return .{
            .entities = world.entity_names.items.len,
            .relations = world.relation_meta.items.len,
            .facts = world.fact_count(),
            .tick = world.current_tick,
            .names = world.display_names.count() + world.phrase_overrides.count(),
            .bounds = world.value_bounds.items.len + world.kept_relations.items.len,
            .places = if (spatial) |sp| sp.graph.waypoints.items.len + sp.hotspots.items.len + sp.portals.items.len +
                sp.grids.items.len + sp.floors.items.len + sp.agents.count() else 0,
        };
    }
};

/// Replaces `world` and `spatial` with empty ones of the same size for the far rerun, after
/// checking they were empty when the compile began: a caller's own names or marks would be
/// lost, so that case is refused rather than dropped silently (D-355).
fn restart_empty(world: *World, spatial: ?*SpatialSystem, entry: Footprint) !void {
    var fresh = try world.init_like();
    errdefer fresh.deinit();
    var fresh_spatial: ?SpatialSystem = if (spatial) |sp| SpatialSystem.init(sp.allocator) else null;
    defer if (fresh_spatial) |*sp| sp.deinit();
    const empty = Footprint.of(&fresh, if (fresh_spatial) |*sp| sp else null);
    if (!std.meta.eql(entry, empty)) return error.FarProgramNeedsEmptyWorld;
    world.deinit();
    world.* = fresh;
    if (spatial) |sp| {
        sp.deinit();
        sp.* = fresh_spatial.?;
        fresh_spatial = null;
    }
}

pub const Diagnostic = parser.Diagnostic;
const Suggestions = @import("compiler/diagnostic.zig").Suggestions;

/// Bytes a `CheckResult` keeps for its diagnostic message; matches `Parser.diag_buf`, so a
/// parser message is never cut.
pub const check_message_capacity = 256;

/// Outcome of `check_source`. It owns its diagnostic text: the parser's message lives in a
/// stack-local `Parser.diag_buf` or the check arena, both gone once `check_source` returns,
/// so the message is copied into `message_buf` before they are freed.
/// One warning `check_source` reports (P48-10, D-180), owning its text.
pub const CheckWarning = struct {
    line: u32,
    column: u32,
    /// The included file the warning is in; empty for the main script.
    file_buf: [128]u8 = undefined,
    file_len: usize = 0,
    text: [check_message_capacity]u8 = undefined,
    len: usize = 0,

    pub fn message(self: *const CheckWarning) []const u8 {
        return self.text[0..self.len];
    }

    pub fn file(self: *const CheckWarning) []const u8 {
        return self.file_buf[0..self.file_len];
    }
};

/// How many warnings one check keeps (D-383); 32 is about 13 KB, held by value.
pub const max_check_warnings = 32;

pub const CheckResult = struct {
    is_valid: bool,
    line: u32 = 0,
    column: u32 = 0,
    /// The included file the diagnostic is in, as its include line wrote it; empty for the
    /// main script (P48-15, D-185).
    file_buf: [128]u8 = undefined,
    file_len: usize = 0,
    message_buf: [check_message_capacity]u8 = undefined,
    message_len: usize = 0,
    hint_buf: [Suggestions.max_len]u8 = undefined,
    hint_len: usize = 0,
    /// The error's name, such as `UnboundVariable` (D-173): with the line and column, the part
    /// of a diagnostic 1.0 promises. The message wording may improve in 1.x.
    kind_name: []const u8 = "",
    /// Warnings from a script that compiles (P48-10, D-180), each owning its text.
    warnings: [max_check_warnings]CheckWarning = undefined,
    warning_count: usize = 0,
    /// Warnings past the ones kept, so a report can say it is not the whole list.
    warnings_dropped: usize = 0,
    entity_count: usize = 0,
    routine_count: usize = 0,
    rule_count: usize = 0,
    scene_count: usize = 0,
    bytecode_len: usize = 0,

    fn failure(line: u32, column: u32, text: []const u8) CheckResult {
        var res = CheckResult{ .is_valid = false, .line = line, .column = column };
        res.message_len = @min(text.len, res.message_buf.len);
        @memcpy(res.message_buf[0..res.message_len], text[0..res.message_len]);
        return res;
    }

    /// Copies one warning in, or counts it once the list is full. `line` is in the expanded text.
    fn add_warning(self: *CheckResult, expanded: includes.Expanded, line: u32, column: u32, text: []const u8) void {
        if (self.warning_count == self.warnings.len) {
            self.warnings_dropped += 1;
            return;
        }
        const at = expanded.locate(line);
        const w = &self.warnings[self.warning_count];
        w.* = .{ .line = at.line, .column = column };
        w.file_len = @min(at.file.len, w.file_buf.len);
        @memcpy(w.file_buf[0..w.file_len], at.file[0..w.file_len]);
        w.len = @min(text.len, w.text.len);
        @memcpy(w.text[0..w.len], text[0..w.len]);
        self.warning_count += 1;
    }

    fn with_kind(self: CheckResult, err: anyerror) CheckResult {
        var res = self;
        res.kind_name = @errorName(err);
        return res;
    }

    /// The file the diagnostic is in: empty for the main script, else an included file's path
    /// from the main script's folder.
    pub fn file(self: *const CheckResult) []const u8 {
        return self.file_buf[0..self.file_len];
    }

    fn in_file(self: CheckResult, path: []const u8) CheckResult {
        var res = self;
        res.file_len = @min(path.len, res.file_buf.len);
        @memcpy(res.file_buf[0..res.file_len], path[0..res.file_len]);
        return res;
    }

    /// The diagnostic's error kind; empty when the source is valid.
    pub fn kind(self: *const CheckResult) []const u8 {
        return self.kind_name;
    }

    fn with_hint(self: CheckResult, hint: ?[]const u8) CheckResult {
        var res = self;
        if (hint) |name| {
            const len = @min(name.len, res.hint_buf.len);
            res.hint_len = len;
            @memcpy(res.hint_buf[0..len], name[0..len]);
        }
        return res;
    }

    pub fn suggestion(self: *const CheckResult) ?[]const u8 {
        return if (self.hint_len == 0) null else self.hint_buf[0..self.hint_len];
    }

    /// The diagnostic text; empty when the source is valid. Borrows from `self`.
    pub fn message(self: *const CheckResult) []const u8 {
        return self.message_buf[0..self.message_len];
    }

    /// The diagnostic, or null when the source is valid. Its message borrows from `self`, so
    /// read it while `self` lives (copying the result moves the bytes, not the slice).
    pub fn diagnostic(self: *const CheckResult) ?Diagnostic {
        if (self.is_valid) return null;
        return .{ .line = self.line, .column = self.column, .message = self.message() };
    }
};

/// Validates syntax and semantic compilation of BeSpoke DSL source without permanent side effects (P15-03, D-018).
/// A script's palette: its colours and the codes its `palette:` block declares, which
/// `bespoke import` extends (P46-04). Everything is allocated in `arena`.
pub const ScriptPalette = struct { colours: []const image_mod.Colour, codes: []const []const u8 };

/// Parses `source` far enough to read its palette; a script that does not parse returns the
/// parse error, which `check_source` describes.
pub fn script_palette(arena: std.mem.Allocator, source: []const u8, files: ?FileSource) !ScriptPalette {
    var failure = includes.Failure{};
    const expanded = try includes.expand(arena, source, files, &failure);
    var lex = Lexer.init(arena, expanded.text);
    var parse = try Parser.init(arena, &lex);
    parse.files = files;
    const ast = try parse.parse_program();
    return .{ .colours = ast.art.palette, .codes = ast.art.palette_codes };
}

/// One image a script declares (P47-02, D-196): its name, the PNG it reads (`file`, empty for
/// inline rows) as the `from` line wrote it, the script file and line that declare it, and its
/// size and frames.
pub const ArtImage = struct {
    name: []const u8,
    file: []const u8,
    script: []const u8,
    line: u32,
    width: u16,
    height: u16,
    frame_width: u16,
    frame_height: u16,
};

/// One animation of a `sprite` or `look` block: the frames its owner shows for `anim`.
pub const ArtAnimation = struct {
    owner: []const u8,
    look: bool,
    image: u16,
    anim: image_mod.Anim,
    steps: []const image_mod.Step,
    /// A `mirror` loop, drawn flipped left to right (D-281).
    mirror: bool = false,
};

/// What a tool needs to edit a script's art: its images, their animations, the colours a
/// declared `palette:` allows (empty when the script declares none, so any colour is allowed),
/// and any declared `shade` and `palette` effects (`D-299`).
pub const ArtSources = struct {
    images: []const ArtImage,
    animations: []const ArtAnimation,
    palette: []const image_mod.Colour,
    shades: []const parser.ShadeBinding = &.{},
    palettes: []const parser.PaletteBinding = &.{},
};

/// Parses `source` far enough to list its art, as `script_palette` does: everything lives in
/// `arena`. A script that does not parse returns the parse error, which `check_source_with`
/// describes. Used by the Studio's pixel editor to find the PNG behind each image (D-196).
pub fn art_sources(arena: std.mem.Allocator, source: []const u8, files: ?FileSource) !ArtSources {
    var failure = includes.Failure{};
    const expanded = try includes.expand(arena, source, files, &failure);
    var lex = Lexer.init(arena, expanded.text);
    var parse = try Parser.init(arena, &lex);
    parse.files = files;
    const ast = try parse.parse_program();
    const images = try arena.alloc(ArtImage, ast.art.images.len);
    // The parser resolves images in declaration order, one per source, so index i of both
    // lists is the same image.
    for (images, ast.art.images, parse.image_srcs.items) |*out, img, src| {
        const at = expanded.locate(@intCast(src.at.line));
        out.* = .{
            .name = img.name,
            .file = if (src.file) |f| f.slice else "",
            .script = at.file,
            .line = at.line,
            .width = img.width,
            .height = img.height,
            .frame_width = img.frame_width,
            .frame_height = img.frame_height,
        };
    }
    var anims: std.ArrayList(ArtAnimation) = .empty;
    for (ast.art.sprites) |sp| for (sp.animations, 0..) |steps, a| if (steps.len > 0)
        try anims.append(arena, .{ .owner = sp.target, .look = false, .image = sp.image, .anim = @enumFromInt(a), .steps = steps, .mirror = sp.mirror & image_mod.bit(@enumFromInt(a)) != 0 });
    for (ast.art.looks) |lk| for (lk.animations, 0..) |steps, a| if (steps.len > 0)
        try anims.append(arena, .{ .owner = lk.name, .look = true, .image = lk.image, .anim = @enumFromInt(a), .steps = steps, .mirror = lk.mirror & image_mod.bit(@enumFromInt(a)) != 0 });
    // The declared colours follow the transparent first code; a script with no `palette:`
    // block declares none and allows every colour (D-166).
    const declared = ast.art.palette_codes.len;
    return .{
        .images = images,
        .animations = anims.items,
        .palette = if (declared > 1) ast.art.palette[1..declared] else &.{},
        .shades = ast.art.shades,
        .palettes = ast.art.palettes,
    };
}

/// Where something in a scene stands, for a room editor (P47-03, D-200): the art pixel a
/// room block gives (`placed`), or, for one it does not place, the art pixel nearest its
/// default spot. `drawn_x`/`drawn_y` is the art pixel where the engine draws it, after the
/// snap (`spatial.art_to_world`).
pub const RoomPlace = struct {
    name: []const u8,
    prop: bool,
    x: u32,
    y: u32,
    drawn_x: u32,
    drawn_y: u32,
    placed: bool,
    /// A grid's `place` line positions this mark (D-201); the room block leaves it out.
    by_grid: bool = false,
};

pub const RoomArea = struct { prop: []const u8, x: u16, y: u16, w: u16, h: u16, in_block: bool };
pub const RoomWalkway = struct { a: []const u8, b: []const u8 };
pub const RoomExit = struct { mark: []const u8, to_scene: []const u8, to_mark: []const u8 };
/// A room block's `start <Actor> at <Mark>` line (D-215).
pub const RoomStart = struct { actor: []const u8, mark: []const u8 };
/// A room block's layer colour line (P60-02, D-279), kept as written so the room editor writes
/// it back unchanged.
/// A room block's `scale` line (P60-03, D-280), kept as written for the room editor.
pub const RoomScale = struct { far_y: u16, far_pct: u16, near_y: u16, near_pct: u16 };
/// A `walk to` line (P62-02, D-295): the prop, its point in art pixels, and its facing's name,
/// empty when the line names none.
pub const RoomWalkTo = struct { prop: []const u8, x: u16, y: u16, facing: []const u8 = "" };
/// A walk area's name, facing, and scale (P62-03, D-297); empty strings and null for none.
pub const RoomWalkRule = struct { name: []const u8 = "", facing: []const u8 = "", scale: ?RoomScale = null, height: i16 = 0 };
pub const RoomLayer = struct { kind: image_mod.LayerKind, r: u8, g: u8, b: u8, y: u16 = 0, prop: []const u8 = "" };
pub const RoomGridRect = struct { attribute: []const u8, x: u32, y: u32, width: u32, height: u32 };
pub const RoomGridPlace = struct { mark: []const u8, x: u32, y: u32 };
pub const RoomGrid = struct {
    name: []const u8,
    width: u32,
    height: u32,
    cell: u32,
    origin_x: i32,
    origin_y: i32,
    burn: u32,
    spread: u32,
    dissipate: u32,
    flow: u32,
    rects: []const RoomGridRect,
    places: []const RoomGridPlace,
    /// Where the `grid` block is written, for the grid editor to rewrite it (D-201).
    block: ScriptLines,
};
/// A range of lines in one script file: `script` as an include line wrote it (empty for the
/// main script) and lines `line` to `end_line`, counted in that file.
pub const ScriptLines = struct { script: []const u8, line: u32, end_line: u32 };

/// One scene as a room editor sees it: where it is declared, its backdrop's image name, its
/// marks then props, the walkways (or `chained` for the default chain), exits, areas for its
/// props, grids, and its room block, if any.
pub const SceneRoom = struct {
    name: []const u8,
    declared: ScriptLines,
    backdrop: []const u8,
    places: []const RoomPlace,
    chained: bool,
    walkways: []const RoomWalkway,
    exits: []const RoomExit,
    starts: []const RoomStart = &.{},
    layers: []const RoomLayer = &.{},
    scale: ?RoomScale = null,
    /// The `walk area` lines (P60-05, D-282), each a polygon's corners in art pixels, kept as
    /// written for the room editor.
    walk_areas: []const []const image_mod.ArtPoint = &.{},
    /// The `walk to` lines (D-295), kept as written for the room editor.
    walk_tos: []const RoomWalkTo = &.{},
    /// Each walk area's name, facing, and scale (D-297), in `walk_areas`' order, kept as
    /// written for the room editor.
    walk_rules: []const RoomWalkRule = &.{},
    areas: []const RoomArea,
    grids: []const RoomGrid,
    block: ?ScriptLines,
};

/// Parses `source` far enough to list its scenes and room blocks, as `art_sources` does:
/// everything lives in `arena`, and a script that does not parse returns the parse error.
/// Only scenes declared with `scene <Name>:` are listed, since only they take room blocks.
pub fn room_sources(arena: std.mem.Allocator, source: []const u8, files: ?FileSource) ![]const SceneRoom {
    var failure = includes.Failure{};
    const expanded = try includes.expand(arena, source, files, &failure);
    var lex = Lexer.init(arena, expanded.text);
    var parse = try Parser.init(arena, &lex);
    parse.files = files;
    const ast = try parse.parse_program();
    const out = try arena.alloc(SceneRoom, ast.scene_defs.items.len);
    for (ast.scene_defs.items, out) |sd, *room_out| {
        const room: ?parser.RoomDecl = for (ast.rooms) |r| {
            if (std.mem.eql(u8, r.scene, sd.name)) break r;
        } else null;
        var places: std.ArrayList(RoomPlace) = .empty;
        for ([_]bool{ false, true }) |prop| {
            const names = if (prop) sd.props.items else sd.marks.items;
            for (names, 0..) |name, idx| {
                var item = RoomPlace{ .name = name, .prop = prop, .x = 0, .y = 0, .drawn_x = 0, .drawn_y = 0, .placed = false };
                if (room) |r| for (r.places) |p| if (p.prop == prop and std.mem.eql(u8, p.name, name)) {
                    item.x = p.x;
                    item.y = p.y;
                    item.placed = true;
                };
                // A grid's `place` puts a mark at its cell's centre (D-054, D-201).
                var by_grid: ?spatial_mod.Point2D = null;
                if (!prop) for (ast.grids.items) |g| if (std.mem.eql(u8, g.room, sd.name)) for (g.places) |gp| if (std.mem.eql(u8, gp.mark, name)) {
                    const half: i32 = @intCast(g.cell_size / 2);
                    const size: i32 = @intCast(g.cell_size);
                    by_grid = .{ .x = g.origin_x + @as(i32, @intCast(gp.x)) * size + half, .y = g.origin_y + @as(i32, @intCast(gp.y)) * size + half };
                };
                item.by_grid = by_grid != null;
                const world: spatial_mod.Point2D = if (by_grid) |w| w else if (item.placed) spatial_mod.art_to_world(item.x, item.y) else if (prop)
                    .{ .x = 10 + codegen.stage_x(idx, names.len), .y = -6 }
                else
                    .{ .x = codegen.stage_x(idx, names.len), .y = 0 };
                const drawn = spatial_mod.world_to_art(world);
                if (!item.placed or item.by_grid) {
                    item.x = drawn.x;
                    item.y = drawn.y;
                }
                item.drawn_x = drawn.x;
                item.drawn_y = drawn.y;
                try places.append(arena, item);
            }
        }
        var walkways: std.ArrayList(RoomWalkway) = .empty;
        var exits: std.ArrayList(RoomExit) = .empty;
        var starts: std.ArrayList(RoomStart) = .empty;
        var layers: std.ArrayList(RoomLayer) = .empty;
        if (room) |r| {
            for (r.starts) |st| try starts.append(arena, .{ .actor = st.actor, .mark = st.mark });
            for (r.layer_rules) |lr| try layers.append(arena, .{ .kind = lr.kind, .r = lr.colour.r, .g = lr.colour.g, .b = lr.colour.b, .y = lr.y, .prop = lr.prop });
            for (r.walkways) |w| try walkways.append(arena, .{ .a = w.a, .b = w.b });
            for (r.exits) |e| try exits.append(arena, .{ .mark = e.mark, .to_scene = e.to_scene, .to_mark = e.to_mark });
        }
        var areas: std.ArrayList(RoomArea) = .empty;
        for (ast.art.areas) |a| for (sd.props.items) |p| if (std.mem.eql(u8, p, a.target)) {
            const line: u32 = @intCast(a.at.line);
            const in_block = if (room) |r| line >= r.at.line and line <= r.end_line else false;
            try areas.append(arena, .{ .prop = a.target, .x = a.x, .y = a.y, .w = a.w, .h = a.h, .in_block = in_block });
        };
        var grids: std.ArrayList(RoomGrid) = .empty;
        for (ast.grids.items) |g| if (std.mem.eql(u8, g.room, sd.name)) {
            const rects = try arena.alloc(RoomGridRect, g.rects.len);
            for (g.rects, rects) |src, *dst| dst.* = .{ .attribute = src.attribute, .x = src.x, .y = src.y, .width = src.width, .height = src.height };
            const gplaces = try arena.alloc(RoomGridPlace, g.places.len);
            for (g.places, gplaces) |src, *dst| dst.* = .{ .mark = src.mark, .x = src.x, .y = src.y };
            const from = expanded.locate(g.line);
            const to = expanded.locate(g.end_line);
            try grids.append(arena, .{
                .name = g.name,
                .width = g.width,
                .height = g.height,
                .cell = g.cell_size,
                .origin_x = g.origin_x,
                .origin_y = g.origin_y,
                .burn = g.burn_ticks,
                .spread = g.spread_ticks,
                .dissipate = g.dissipate_ticks,
                .flow = g.flow_ticks,
                .rects = rects,
                .places = gplaces,
                .block = .{ .script = from.file, .line = from.line, .end_line = to.line },
            });
        };
        const declared_at = expanded.locate(sd.line);
        const declared_end = expanded.locate(sd.end_line);
        room_out.* = .{
            .name = sd.name,
            .declared = .{ .script = declared_at.file, .line = declared_at.line, .end_line = declared_end.line },
            .backdrop = if (sd.backdrop) |b| b.slice else "",
            .places = places.items,
            .chained = if (room) |r| r.walkways.len == 0 else true,
            .walkways = walkways.items,
            .exits = exits.items,
            .starts = starts.items,
            .layers = layers.items,
            .scale = if (room) |r| (if (r.scale) |sc| RoomScale{ .far_y = sc.far_y, .far_pct = sc.far_pct, .near_y = sc.near_y, .near_pct = sc.near_pct } else null) else null,
            .walk_areas = if (room) |r| blk: {
                const polys = try arena.alloc([]const image_mod.ArtPoint, r.walk_areas.len);
                for (r.walk_areas, polys) |wa, *poly| poly.* = wa.points;
                break :blk polys;
            } else &.{},
            .walk_rules = if (room) |r| blk: {
                const rules = try arena.alloc(RoomWalkRule, r.walk_areas.len);
                for (r.walk_areas, rules) |wa, *o| o.* = .{
                    .name = wa.name,
                    .facing = if (wa.facing) |d| d.entity_name() else "",
                    .scale = if (wa.scale) |sc| RoomScale{ .far_y = sc.far_y, .far_pct = sc.far_pct, .near_y = sc.near_y, .near_pct = sc.near_pct } else null,
                    .height = wa.height,
                };
                break :blk rules;
            } else &.{},
            .walk_tos = if (room) |r| blk: {
                const lines = try arena.alloc(RoomWalkTo, r.walk_tos.len);
                for (r.walk_tos, lines) |w, *o| o.* = .{ .prop = w.prop, .x = w.point.x, .y = w.point.y, .facing = if (w.facing) |d| d.entity_name() else "" };
                break :blk lines;
            } else &.{},
            .areas = areas.items,
            .grids = grids.items,
            .block = if (room) |r| blk: {
                const from = expanded.locate(@intCast(r.at.line));
                const to = expanded.locate(r.end_line);
                break :blk .{ .script = from.file, .line = from.line, .end_line = to.line };
            } else null,
        };
    }
    return out;
}

/// A scene as the cast editor sees it (P47-05, D-202): its lists, where it is declared, and
/// whether it has a room block, which a new mark or prop must then be placed in.
pub const CastScene = struct {
    name: []const u8,
    declared: ScriptLines,
    cast: []const []const u8,
    props: []const []const u8,
    marks: []const []const u8,
    room_block: ?ScriptLines,
};
/// `in_header` marks a scene's name given in its `scene` header (D-216), which an editor
/// rewrites inside that line rather than replacing it.
pub const CastName = struct { entity: []const u8, text: []const u8, at: ScriptLines, in_header: bool = false };
pub const CastAxis = struct { name: []const u8, low: []const u8, high: []const u8, at: ScriptLines };
/// A top-level `remember <Axis>(<Character>, N)`: a starting value.
pub const CastValue = struct { axis: []const u8, character: []const u8, value: i32, at: ScriptLines };
/// A routine (`name` its routine name, `actor` its entity) or a cue handler (`name` its cue,
/// `actor` its first parameter).
pub const CastCode = struct { handler: bool, name: []const u8, actor: []const u8, at: ScriptLines };
pub const CastSources = struct {
    scenes: []const CastScene,
    names: []const CastName,
    axes: []const CastAxis,
    values: []const CastValue,
    code: []const CastCode,
    party: []const []const u8 = &.{},
    verbsets: []const command_mod.VerbSetDecl = &.{},
};

/// Parses `source` far enough to list what the cast editor edits (P47-05, D-202), as
/// `room_sources` does: everything lives in `arena`, and a script that does not parse returns
/// the parse error. Each line is given in the file that holds it.
pub fn cast_sources(arena: std.mem.Allocator, source: []const u8, files: ?FileSource) !CastSources {
    var failure = includes.Failure{};
    const expanded = try includes.expand(arena, source, files, &failure);
    var lex = Lexer.init(arena, expanded.text);
    var parse = try Parser.init(arena, &lex);
    parse.files = files;
    const ast = try parse.parse_program();
    const lines = struct {
        fn of(e: includes.Expanded, from: u32, to: u32) ScriptLines {
            const a = e.locate(from);
            const b = e.locate(to);
            return .{ .script = a.file, .line = a.line, .end_line = b.line };
        }
    }.of;
    const scenes = try arena.alloc(CastScene, ast.scene_defs.items.len);
    for (ast.scene_defs.items, scenes) |sd, *out| {
        const room: ?parser.RoomDecl = for (ast.rooms) |r| {
            if (std.mem.eql(u8, r.scene, sd.name)) break r;
        } else null;
        out.* = .{
            .name = sd.name,
            .declared = lines(expanded, sd.line, sd.end_line),
            .cast = sd.cast.items,
            .props = sd.props.items,
            .marks = sd.marks.items,
            .room_block = if (room) |r| lines(expanded, @intCast(r.at.line), r.end_line) else null,
        };
    }
    const names = try arena.alloc(CastName, ast.display_names.items.len);
    for (ast.display_names.items, names) |n, *out| out.* = .{ .entity = n.entity, .text = n.text, .at = lines(expanded, n.line, n.line), .in_header = n.header };
    const axes = try arena.alloc(CastAxis, ast.axes.items.len);
    for (ast.axes.items, axes) |a, *out| out.* = .{ .name = a.name, .low = a.poles[0], .high = a.poles[1], .at = lines(expanded, a.line, a.end_line) };
    var values: std.ArrayList(CastValue) = .empty;
    for (parse.initial_fact_lines.items) |f| {
        if (f.args.len != 2) continue;
        for (ast.axes.items) |a| if (std.mem.eql(u8, a.name, f.relation)) {
            const v = std.fmt.parseInt(i32, f.args[1], 10) catch break;
            try values.append(arena, .{ .axis = a.name, .character = f.args[0], .value = v, .at = lines(expanded, f.line, f.line) });
            break;
        };
    }
    var code: std.ArrayList(CastCode) = .empty;
    for (ast.routines.items) |r| try code.append(arena, .{ .handler = false, .name = r.name, .actor = r.entity, .at = lines(expanded, r.line, r.line) });
    for (ast.cue_handlers.items) |h| try code.append(arena, .{ .handler = true, .name = h.cue_name, .actor = if (h.params.len > 0) h.params[0] else "", .at = lines(expanded, h.line, h.line) });
    return .{
        .scenes = scenes,
        .names = names,
        .axes = axes,
        .values = values.items,
        .code = code.items,
        .party = ast.party.items,
        .verbsets = ast.verbsets.items,
    };
}

/// One `leans` line as the dilemma editor's preview needs it (P47-13, D-203).
pub const DilemmaLean = struct { points: u32, toward: []const u8, unless: bool };
pub const DilemmaTierLine = struct { text: []const u8, action: []const u8 };
/// A dilemma with what its tier preview needs and where its block is written.
pub const DilemmaInfo = struct {
    name: []const u8,
    actor: []const u8,
    axis: []const u8,
    counter: []const u8,
    strong: u8,
    moderate: u8,
    leans: []const DilemmaLean,
    /// Indexed by `dilemma.Tier`: strong and moderate toward `axis`, neutral, moderate and
    /// strong toward `counter`.
    tiers: [dilemma_mod.TIER_COUNT]DilemmaTierLine,
    block: ScriptLines,
};
pub const DecisionInfo = struct { name: []const u8, actor: []const u8, options: []const []const u8, block: ScriptLines };
pub const RedLineInfo = struct { actor: []const u8, options: []const []const u8, at: ScriptLines };
pub const DilemmaSources = struct {
    dilemmas: []const DilemmaInfo,
    decisions: []const DecisionInfo,
    red_lines: []const RedLineInfo,
};

/// Parses `source` far enough to list its dilemmas, decisions, and red lines for the Studio's
/// dilemma editor (P47-13, D-203), as `cast_sources` does: everything lives in `arena`, and a
/// script that does not parse returns the parse error.
pub fn dilemma_sources(arena: std.mem.Allocator, source: []const u8, files: ?FileSource) !DilemmaSources {
    var failure = includes.Failure{};
    const expanded = try includes.expand(arena, source, files, &failure);
    var lex = Lexer.init(arena, expanded.text);
    var parse = try Parser.init(arena, &lex);
    parse.files = files;
    const ast = try parse.parse_program();
    const lines = struct {
        fn of(e: includes.Expanded, from: u32, to: u32) ScriptLines {
            const a = e.locate(from);
            const b = e.locate(to);
            return .{ .script = a.file, .line = a.line, .end_line = b.line };
        }
    }.of;
    const dilemmas = try arena.alloc(DilemmaInfo, ast.dilemmas.items.len);
    for (ast.dilemmas.items, dilemmas) |d, *out| {
        const leans = try arena.alloc(DilemmaLean, d.leans.len);
        for (d.leans, leans) |l, *o| o.* = .{ .points = l.points, .toward = l.toward, .unless = l.negated };
        var tiers: [dilemma_mod.TIER_COUNT]DilemmaTierLine = undefined;
        for (d.responses, &tiers) |r, *t| t.* = .{ .text = r.line, .action = r.action };
        const bounds = d.tiers orelse .{ dilemma_mod.DEFAULT_STRONG_AT, dilemma_mod.DEFAULT_MODERATE_AT };
        out.* = .{
            .name = d.name,
            .actor = d.actor,
            .axis = d.axis,
            .counter = d.counter,
            .strong = bounds[0],
            .moderate = bounds[1],
            .leans = leans,
            .tiers = tiers,
            .block = lines(expanded, d.line, d.end_line),
        };
    }
    const decisions = try arena.alloc(DecisionInfo, ast.decisions.items.len);
    for (ast.decisions.items, decisions) |d, *out| {
        const options = try arena.alloc([]const u8, d.options.len);
        for (d.options, options) |o, *n| n.* = o.name;
        out.* = .{ .name = d.name, .actor = d.actor, .options = options, .block = lines(expanded, d.line, d.end_line) };
    }
    const red = try arena.alloc(RedLineInfo, ast.red_lines.items.len);
    for (ast.red_lines.items, red) |r, *out| out.* = .{ .actor = r.actor, .options = r.options, .at = lines(expanded, r.line, r.line) };
    return .{ .dilemmas = dilemmas, .decisions = decisions, .red_lines = red };
}

pub const ScoreInfo = struct {
    name: []const u8,
    scenes: []const []const u8,
    parts: [mml_mod.PART_COUNT][]const u8,
    jumps: []const mml_mod.JumpDecl = &.{},
    layers: [mml_mod.PART_COUNT]?mml_mod.LayerDecl = @splat(null),
    fades: []const mml_mod.FadeLineDecl = &.{},
    leave_at_mark: bool = false,
    block: ScriptLines,
};

/// Parses `source` far enough to list its `score` declarations with their source line ranges
/// for the Studio's music tracker (P55-01, P70-02).
pub fn score_sources(arena: std.mem.Allocator, source: []const u8, files: ?FileSource) ![]const ScoreInfo {
    var failure = includes.Failure{};
    const expanded = try includes.expand(arena, source, files, &failure);
    var lex = Lexer.init(arena, expanded.text);
    var parse = try Parser.init(arena, &lex);
    parse.files = files;
    const ast = try parse.parse_program();
    const out = try arena.alloc(ScoreInfo, ast.scores.items.len);
    for (ast.scores.items, out) |sc, *info| {
        const a = expanded.locate(sc.line);
        const b = expanded.locate(sc.end_line);
        info.* = .{
            .name = sc.name,
            .scenes = sc.scenes,
            .parts = sc.parts,
            .jumps = sc.jumps,
            .layers = sc.layers,
            .fades = sc.fades,
            .leave_at_mark = sc.leave_at_mark != null,
            .block = .{ .script = a.file, .line = a.line, .end_line = b.line },
        };
    }
    return out;
}

pub const InstrumentKind = enum { fm, sid };

pub const InstrumentInfo = struct {
    name: []const u8,
    kind: InstrumentKind,
    fm: ?mml_mod.FmPatch = null,
    sid: ?mml_mod.SidPatch = null,
    block: ScriptLines,
};

/// Parses `source` far enough to list declared custom `instrument` FM and SID blocks with their
/// source line ranges for the Studio's music tracker (P55-05, D-259).
pub fn instrument_sources(arena: std.mem.Allocator, source: []const u8, files: ?FileSource) ![]const InstrumentInfo {
    var failure = includes.Failure{};
    const expanded = try includes.expand(arena, source, files, &failure);
    var lex = Lexer.init(arena, expanded.text);
    var parse = try Parser.init(arena, &lex);
    parse.files = files;
    const ast = try parse.parse_program();
    const total = ast.fm_patches.items.len + ast.sid_patches.items.len;
    const out = try arena.alloc(InstrumentInfo, total);
    var idx: usize = 0;
    for (ast.fm_patches.items) |fp| {
        const a = expanded.locate(fp.line);
        const b = expanded.locate(fp.end_line);
        out[idx] = .{
            .name = fp.name,
            .kind = .fm,
            .fm = fp.patch,
            .block = .{ .script = a.file, .line = a.line, .end_line = b.line },
        };
        idx += 1;
    }
    for (ast.sid_patches.items) |sp| {
        const a = expanded.locate(sp.line);
        const b = expanded.locate(sp.end_line);
        out[idx] = .{
            .name = sp.name,
            .kind = .sid,
            .sid = sp.patch,
            .block = .{ .script = a.file, .line = a.line, .end_line = b.line },
        };
        idx += 1;
    }
    return out;
}

/// One line of a conversation for the dialogue map (P47-04, D-204, P70-04): a `say` (`choice`
/// false, `speaker` set), a mid-dialogue staging line (`stage` true: `wait`, `animate`, `act`,
/// `fire`, `shake screen`), or a `choice` (`choice` true, with its guard and whether it can hold).
/// `depth` is how many choices it sits under; a node's children follow it at `depth + 1`.
pub const DialogueNode = struct {
    choice: bool,
    stage: bool = false,
    depth: u16,
    speaker: []const u8 = "",
    text: []const u8,
    guard: []const u8 = "",
    /// 0 when the guard can hold (or there is none), 1 when it never holds, 2 when it always
    /// holds because it is `not` a relation nothing writes.
    never: u8 = 0,
    line: u32,
};
/// A body that holds choices: a routine, a cue handler, a `when` rule, or the top level.
pub const Conversation = struct {
    title: []const u8,
    at: ScriptLines,
    nodes: []const DialogueNode,
    /// For a `dialogue` block (D-206), its name and the lines it spans, which the dialogue
    /// editor rewrites (P47-14); empty and null for a handler, routine, or the top level.
    dialogue: []const u8 = "",
    /// A parameterised dialogue's parameters (D-344), so an edit keeps its `(who)` header.
    params: []const []const u8 = &.{},
    block: ?ScriptLines = null,
};

/// Parses `source` far enough to list every conversation with choices (P47-04, D-204), as
/// `cast_sources` does. A guard's relation the script declares and nothing writes is marked,
/// by the same rule as the compiler's warning (`codegen.written_relations`).
pub fn dialogue_sources(arena: std.mem.Allocator, source: []const u8, files: ?FileSource) ![]const Conversation {
    var failure = includes.Failure{};
    const expanded = try includes.expand(arena, source, files, &failure);
    var lex = Lexer.init(arena, expanded.text);
    var parse = try Parser.init(arena, &lex);
    parse.files = files;
    const ast = try parse.parse_program();
    const written = try codegen.written_relations(arena, &ast);
    var declared = std.StringHashMap(void).init(arena);
    for (ast.relations.items) |r| try declared.put(r.name, {});
    const Build = struct {
        e: includes.Expanded,
        a: std.mem.Allocator,
        written: ?std.StringHashMap(void),
        declared: *const std.StringHashMap(void),
        nodes: std.ArrayList(DialogueNode) = .empty,
        any: bool = false,

        fn pattern(b: *@This(), out: *std.ArrayList(u8), p: parser.FactPattern) !void {
            try out.appendSlice(b.a, p.relation);
            try out.append(b.a, '(');
            for (p.args, 0..) |arg, i| {
                if (i > 0) try out.appendSlice(b.a, ", ");
                try out.appendSlice(b.a, arg);
            }
            try out.append(b.a, ')');
        }

        fn append_expr(b: *@This(), out: *std.ArrayList(u8), g: parser.Expr) !void {
            switch (g) {
                .has_fact => |p| try b.pattern(out, p),
                .not_fact => |p| {
                    try out.appendSlice(b.a, "not ");
                    try b.pattern(out, p);
                },
                .count_at_least => |x| {
                    try out.print(b.a, "{d} of ", .{x.threshold});
                    try b.pattern(out, x.pattern);
                },
                .points_at_least => |x| {
                    try out.print(b.a, "{d} points of ", .{x.threshold});
                    try b.pattern(out, x.pattern);
                },
                .compare => |x| {
                    try b.pattern(out, x.pattern);
                    try out.print(b.a, " {s} {s}", .{ switch (x.op) {
                        .gte => ">=",
                        .gt => ">",
                        .lte => "<=",
                        .lt => "<",
                    }, x.value });
                },
                .roll_gte => |r| try out.print(b.a, "roll {d}d{d} at least {d}", .{ r.count, r.sides, r.threshold }),
                .near => |n| try out.print(b.a, "{s} is {s}near {s}", .{ n.a, if (n.negated) "not " else "", n.b }),
                .all_of, .any_of => |parts| for (parts, 0..) |part, i| {
                    if (i > 0) try out.appendSlice(b.a, if (g == .all_of) " and " else " or ");
                    try b.append_part(out, part);
                },
                .not_group => |inner| {
                    try out.appendSlice(b.a, "not (");
                    try b.append_expr(out, inner.*);
                    try out.append(b.a, ')');
                },
            }
        }

        /// A part of a compound condition, parenthesised when it is compound itself, as the
        /// script must write it (D-335).
        fn append_part(b: *@This(), out: *std.ArrayList(u8), g: parser.Expr) error{OutOfMemory}!void {
            const group = g == .all_of or g == .any_of;
            if (group) try out.append(b.a, '(');
            try b.append_expr(out, g);
            if (group) try out.append(b.a, ')');
        }

        fn guard_text(b: *@This(), c: parser.DialogueChoice) ![]const u8 {
            var out: std.ArrayList(u8) = .empty;
            if (c.guard) |g| try b.append_expr(&out, g);
            for (c.where_patterns, 0..) |p, i| {
                try out.appendSlice(b.a, if (i == 0) (if (out.items.len > 0) " where " else "where ") else " and ");
                try b.pattern(&out, p);
            }
            return out.items;
        }

        fn call_text(b: *@This(), verb: []const u8, name: []const u8, args: []const []const u8) ![]const u8 {
            var out: std.ArrayList(u8) = .empty;
            try out.print(b.a, "{s} {s}(", .{ verb, name });
            for (args, 0..) |arg, i| {
                if (i > 0) try out.appendSlice(b.a, ", ");
                try out.appendSlice(b.a, arg);
            }
            try out.append(b.a, ')');
            return out.items;
        }

        fn stage_node(b: *@This(), depth: u16, text: []const u8, raw_line: u32, fallback_line: u32) !void {
            const line = b.e.locate(if (raw_line > 0) raw_line else fallback_line).line;
            try b.nodes.append(b.a, .{ .choice = false, .stage = true, .depth = depth, .text = text, .line = line });
        }

        fn walk(b: *@This(), stmts: []const parser.Stmt, depth: u16, fallback_line: u32) !void {
            for (stmts) |st| switch (st) {
                .say => |x| try b.nodes.append(b.a, .{ .choice = false, .depth = depth, .speaker = x.speaker, .text = x.text, .line = b.e.locate(x.line).line }),
                .wait_ticks => |w| try b.stage_node(depth, try std.fmt.allocPrint(b.a, "wait {d} ticks", .{w.ticks}), w.line, fallback_line),
                .wait_until => |expr| {
                    var out: std.ArrayList(u8) = .empty;
                    try out.appendSlice(b.a, "wait until ");
                    try b.append_expr(&out, expr);
                    try b.stage_node(depth, out.items, 0, fallback_line);
                },
                .animate => |a| {
                    const label = if (a.is_stop)
                        try std.fmt.allocPrint(b.a, "stop animate {s}", .{a.clip})
                    else if (std.mem.eql(u8, a.target, "Scene"))
                        try std.fmt.allocPrint(b.a, "animate {s}", .{a.clip})
                    else
                        try std.fmt.allocPrint(b.a, "animate({s}, {s})", .{ a.target, a.clip });
                    try b.stage_node(depth, label, a.line, fallback_line);
                },
                .act => |a| try b.stage_node(depth, try b.call_text("act", a.cue, a.args), a.line, fallback_line),
                .fire => |f| try b.stage_node(depth, try b.call_text("fire", f.cue, f.args), f.line, fallback_line),
                .shake => |sh| {
                    const label = if (sh.strength == 2)
                        try std.fmt.allocPrint(b.a, "shake screen for {d} ticks", .{sh.ticks})
                    else
                        try std.fmt.allocPrint(b.a, "shake screen for {d} ticks strength {d}", .{ sh.ticks, sh.strength });
                    try b.stage_node(depth, label, sh.line, fallback_line);
                },
                .loop_stmt => |body| try b.walk(body, depth, fallback_line),
                .if_stmt => |x| {
                    try b.walk(x.body, depth, fallback_line);
                    try b.walk(x.else_body, depth, fallback_line);
                },
                .interrupt_with => |x| try b.walk(x.body, depth, fallback_line),
                .choice_block => |cs| {
                    b.any = true;
                    for (cs) |c| {
                        var never: u8 = 0;
                        if (b.written) |w| {
                            var buf: [9]parser.FactPattern = undefined;
                            for (codegen.guard_patterns(c, &buf)) |p| {
                                if (!b.declared.contains(p.relation) or w.contains(p.relation)) continue;
                                const negated = if (c.guard) |g| g == .not_fact and std.mem.eql(u8, g.not_fact.relation, p.relation) else false;
                                never = if (negated) 2 else 1;
                                break;
                            }
                        }
                        try b.nodes.append(b.a, .{ .choice = true, .depth = depth, .text = c.text, .guard = try b.guard_text(c), .never = never, .line = b.e.locate(c.line).line });
                        try b.walk(c.body, depth + 1, c.line);
                    }
                },
                else => {},
            };
        }
    };
    var out: std.ArrayList(Conversation) = .empty;
    const add = struct {
        fn one(list: *std.ArrayList(Conversation), b: *Build, title: []const u8, line: u32, stmts: []const parser.Stmt) !void {
            b.nodes = .empty;
            b.any = false;
            try b.walk(stmts, 0, line);
            if (!b.any) return;
            const at = b.e.locate(line);
            try list.append(b.a, .{ .title = title, .at = .{ .script = at.file, .line = at.line, .end_line = at.line }, .nodes = b.nodes.items });
        }
    }.one;
    var b = Build{ .e = expanded, .a = arena, .written = written, .declared = &declared };
    // Dialogue blocks first, as written (P47-15, D-206); a handler that `talk`s one shows the
    // same lines again, expanded where it runs them.
    for (ast.dialogues) |d| {
        // A dialogue is listed even without choices, so the editor can open every one.
        b.nodes = .empty;
        b.any = false;
        try b.walk(d.body, 0, d.line);
        const from = expanded.locate(d.line);
        const to = expanded.locate(d.end_line);
        try out.append(arena, .{
            .title = try std.fmt.allocPrint(arena, "dialogue {s}", .{d.name}),
            .at = .{ .script = from.file, .line = from.line, .end_line = from.line },
            .nodes = b.nodes.items,
            .dialogue = d.name,
            .params = d.params,
            .block = .{ .script = from.file, .line = from.line, .end_line = to.line },
        });
    }
    const first_line: u32 = if (parse.initial_fact_lines.items.len > 0) parse.initial_fact_lines.items[0].line else 1;
    try add(&out, &b, "Top level", first_line, ast.initial_stmts.items);
    for (ast.cue_handlers.items) |h| {
        var title: std.ArrayList(u8) = .empty;
        try title.print(arena, "on cue {s}(", .{h.cue_name});
        for (h.params, 0..) |p, i| try title.print(arena, "{s}{s}", .{ if (i > 0) ", " else "", p });
        try title.append(arena, ')');
        try add(&out, &b, title.items, h.line, h.body);
    }
    for (ast.routines.items) |r| try add(&out, &b, try std.fmt.allocPrint(arena, "routine {s}({s})", .{ r.name, r.entity }), r.line, r.body);
    return out.items;
}

/// A `remember` statement anywhere in a script, for finding the lines that could have written a
/// fact (P47-09, D-205): its relation and arguments as written, and where it is.
pub const WriterLine = struct { relation: []const u8, args: []const []const u8, at: ScriptLines };
/// A declaration whose engine system writes facts: a decision, dilemma, or agenda.
pub const WriterDecl = struct { kind: []const u8, name: []const u8, at: ScriptLines };
pub const WriterSources = struct { remembers: []const WriterLine, declarations: []const WriterDecl };

/// Parses `source` far enough to list every `remember` line and the declarations whose systems
/// write facts (P47-09, D-205), as `cast_sources` does.
pub fn writer_sources(arena: std.mem.Allocator, source: []const u8, files: ?FileSource) !WriterSources {
    var failure = includes.Failure{};
    const expanded = try includes.expand(arena, source, files, &failure);
    var lex = Lexer.init(arena, expanded.text);
    var parse = try Parser.init(arena, &lex);
    parse.files = files;
    const ast = try parse.parse_program();
    const Walk = struct {
        e: includes.Expanded,
        a: std.mem.Allocator,
        out: std.ArrayList(WriterLine) = .empty,
        seen: std.AutoHashMapUnmanaged(u32, void) = .empty,
        fn walk(w: *@This(), stmts: []const parser.Stmt) !void {
            for (stmts) |st| switch (st) {
                .remember => |r| {
                    // A dialogue's lines appear wherever `talk` runs it (D-206); list each once.
                    if ((try w.seen.getOrPut(w.a, r.line)).found_existing) continue;
                    const at = w.e.locate(r.line);
                    try w.out.append(w.a, .{ .relation = r.relation, .args = r.args, .at = .{ .script = at.file, .line = at.line, .end_line = at.line } });
                },
                .loop_stmt => |b| try w.walk(b),
                .if_stmt => |x| {
                    try w.walk(x.body);
                    try w.walk(x.else_body);
                },
                .interrupt_with => |x| try w.walk(x.body),
                .choice_block => |cs| for (cs) |c| try w.walk(c.body),
                else => {},
            };
        }
    };
    var w = Walk{ .e = expanded, .a = arena };
    try w.walk(ast.initial_stmts.items);
    for (ast.routines.items) |r| try w.walk(r.body);
    for (ast.cue_handlers.items) |h| try w.walk(h.body);
    for (ast.when_rules.items) |r| try w.walk(r.body);
    for (ast.paths.items) |pd| {
        try w.walk(pd.facts);
        for (pd.routines) |r| try w.walk(r.body);
    }
    for (ast.dialogues) |d| try w.walk(d.body);
    var decls: std.ArrayList(WriterDecl) = .empty;
    for (ast.decisions.items) |d| {
        const at = expanded.locate(d.line);
        try decls.append(arena, .{ .kind = "decision", .name = d.name, .at = .{ .script = at.file, .line = at.line, .end_line = at.line } });
    }
    for (ast.dilemmas.items) |d| {
        const at = expanded.locate(d.line);
        try decls.append(arena, .{ .kind = "dilemma", .name = d.name, .at = .{ .script = at.file, .line = at.line, .end_line = at.line } });
    }
    return .{ .remembers = w.out.items, .declarations = decls.items };
}

pub fn check_source(allocator: std.mem.Allocator, source: []const u8) CheckResult {
    return check_source_with(allocator, source, null);
}

pub fn check_source_with(allocator: std.mem.Allocator, source: []const u8, files: ?FileSource) CheckResult {
    return check_reading(allocator, source, files, &reserved_mod.AUTHOR_FACING, .current);
}

/// `check_source_with` against a given table of engine relations (P48-10, D-180), so a test can
/// stand in for a later release.
pub fn check_source_against(allocator: std.mem.Allocator, source: []const u8, files: ?FileSource, engine_relations: []const reserved_mod.AuthorRelation) CheckResult {
    return check_reading(allocator, source, files, engine_relations, .current);
}

pub fn check_reading(allocator: std.mem.Allocator, source: []const u8, files: ?FileSource, engine_relations: []const reserved_mod.AuthorRelation, spellings: Spellings) CheckResult {
    if (source.len > MAX_SOURCE_SIZE) return CheckResult.failure(1, 1, "script exceeds the 16 MiB source limit").with_kind(error.ScriptTooLarge);
    var arena = std.heap.ArenaAllocator.init(allocator);
    defer arena.deinit();
    const alloc = arena.allocator();

    // Includes expand first (D-169); every position below is in the expanded text, and
    // `placed` maps it back to its file and line (D-185).
    var include_failure = includes.Failure{};
    const expanded = includes.expand(alloc, source, files, &include_failure) catch |err| switch (err) {
        error.IncludeFailed => return CheckResult.failure(include_failure.line, include_failure.column, include_failure.message).in_file(include_failure.file).with_kind(err),
        error.OutOfMemory => return CheckResult.failure(1, 1, failure_message(err)).with_kind(err),
    };
    const text = expanded.text;

    var lex = Lexer.init(alloc, text);
    defer lex.deinit();

    var parse = Parser.init(alloc, &lex) catch |err| return placed(expanded, lexer_failure(&lex, err));
    parse.files = files;
    parse.upgrading = spellings == .old;

    const ast = parse.parse_program() catch |err| {
        // `parse.diagnostic.message` points into `parse.diag_buf`; `failure` copies it out.
        if (parse.diagnostic) |d| return placed(expanded, CheckResult.failure(d.line, d.column, d.message).with_hint(parse.suggestion).with_kind(err));
        return placed(expanded, lexer_failure(&lex, err));
    };

    var dummy_world = World.init(alloc, 1024 * 1024) catch |err| return CheckResult.failure(1, 1, failure_message(err)).with_kind(err);
    defer dummy_world.deinit();

    var dummy_spatial = SpatialSystem.init(alloc);
    defer dummy_spatial.deinit();

    var cg = Codegen.init(alloc, &dummy_world, &dummy_spatial);
    cg.engine_relations = engine_relations;
    cg.far = force_far;
    var first = cg.compile(&ast);
    if (first) |_| {} else |err| if (!cg.far and overflows(err)) {
        // As `compile_source_with`: an overflowing near program checks again in far mode
        // (D-355), against an empty World, since the arena frees the first one's names.
        dummy_world = World.init(alloc, 1024 * 1024) catch |e| return CheckResult.failure(1, 1, failure_message(e)).with_kind(e);
        dummy_spatial = SpatialSystem.init(alloc);
        cg = Codegen.init(alloc, &dummy_world, &dummy_spatial);
        cg.engine_relations = engine_relations;
        cg.far = true;
        first = cg.compile(&ast);
    }
    var compiled = first catch |err| {
        var line = cg.error_line;
        var col = cg.error_column;
        if (line == 0) {
            const pos = source_position(text, cg.error_context);
            line = pos[0];
            col = pos[1];
        }
        if (err == error.UnreachableCueHandler) {
            // Name both handlers: the refused one by position, the one that covers it by line,
            // with its file when it is in another one.
            var buf: [check_message_capacity]u8 = undefined;
            const earlier = expanded.locate(source_position(text, cg.error_related)[0]);
            const here = expanded.locate(line);
            const message_text = if (std.mem.eql(u8, earlier.file, here.file))
                std.fmt.bufPrint(&buf, "this handler can never run: the handler on line {d} has the same signature and no guard", .{earlier.line}) catch failure_message(err)
            else
                std.fmt.bufPrint(&buf, "this handler can never run: the handler on line {d} of {s} has the same signature and no guard", .{ earlier.line, if (earlier.file.len > 0) earlier.file else "the main script" }) catch failure_message(err);
            return placed(expanded, CheckResult.failure(line, col, message_text).with_kind(err));
        }
        return placed(expanded, CheckResult.failure(line, col, failure_message(err)).with_hint(cg.error_suggestion).with_kind(err));
    };
    defer compiled.deinit();

    var result = CheckResult{
        .is_valid = true,
        .entity_count = ast.entities.items.len,
        .routine_count = ast.routines.items.len,
        .rule_count = ast.when_rules.items.len,
        .scene_count = if (ast.scene_defs.items.len > 0) ast.scene_defs.items.len else ast.scenes.items.len,
        .bytecode_len = compiled.chunk.count(),
    };
    for (cg.warnings.items) |w| {
        const pos = source_position(text, w.context);
        result.add_warning(expanded, pos[0], pos[1], w.message);
    }
    return result;
}

/// Moves a diagnostic from its line in the expanded text to the file and line it came from.
fn placed(expanded: includes.Expanded, res: CheckResult) CheckResult {
    const at = expanded.locate(res.line);
    var moved = res;
    moved.line = at.line;
    return moved.in_file(at.file);
}

fn lexer_failure(lex: *const Lexer, err: anyerror) CheckResult {
    if (lex.string_start) |tok| return CheckResult.failure(tok.line, tok.col, "unterminated string; add a closing double quote").with_kind(err);
    if (err == error.UnexpectedCharacter) {
        if (lex.unexpected) |tok| {
            // The language has no arithmetic expressions: P74-07 added `raise` and `lower`
            // statements, not operators, so a sum gets a pointer to the fix.
            const arithmetic = tok.slice.len == 1 and std.mem.indexOfScalar(u8, "+*/%", tok.slice[0]) != null;
            var buf: [160]u8 = undefined;
            const text = if (arithmetic)
                std.fmt.bufPrint(&buf, "unexpected character '{s}'; values are single numbers, so write the result, or change a value with raise or lower", .{tok.slice}) catch "unexpected character"
            else if (tok.slice[0] < 0x20 or tok.slice[0] == 0x7F)
                std.fmt.bufPrint(&buf, "unexpected control character 0x{X:0>2}", .{tok.slice[0]}) catch "unexpected character"
            else
                std.fmt.bufPrint(&buf, "unexpected character '{s}'; text belongs inside double quotes", .{tok.slice}) catch "unexpected character";
            return CheckResult.failure(tok.line, tok.col, text).with_kind(err);
        }
    }
    return CheckResult.failure(lex.line, lex.col, failure_message(err)).with_kind(err);
}

fn source_position(source: []const u8, context: []const u8) struct { u32, u32 } {
    const start = @intFromPtr(source.ptr);
    const pos = @intFromPtr(context.ptr);
    // Some AST names are assembled in the arena or synthesized. Never search for their
    // spelling in the source: that could point at an earlier, unrelated use.
    if (pos < start or pos - start > source.len) return .{ 1, 1 };
    const prefix = source[0 .. pos - start];
    const line = std.mem.count(u8, prefix, "\n") + 1;
    const line_start = if (std.mem.lastIndexOfScalar(u8, prefix, '\n')) |i| i + 1 else 0;
    return .{ @intCast(line), @intCast(prefix.len - line_start + 1) };
}

fn failure_message(err: anyerror) []const u8 {
    return switch (err) {
        // Bytecode's ListWriter translates allocation failure to WriteFailed.
        error.OutOfMemory, error.WriteFailed => "not enough memory to check this script",
        error.UnexpandedTalk => "a 'talk' was not replaced by its dialogue; please report this",
        error.Overflow => "number is outside the supported range",
        error.InvalidCharacter => "invalid numeric literal",
        error.DuplicateRoutineName => "routine name is already in use",
        error.UnboundVariable => "a lowercase name is a variable, and nothing binds this one here; names of things start with a capital letter",
        error.VariableNotAllowedHere => "a cue parameter cannot be used in this statement",
        error.WhenBodyVariable => "a falling one-shot when rule has no matching row to bind; use 'when each' or name the entity",
        error.LowercaseName => "names of things start with a capital letter",
        error.CaseTwinName => "this name differs from an existing name only in letter case; names are case-sensitive",
        error.UnknownLook => "this names a look the script does not declare with 'look'",
        error.NameForUnknownThing => "this gives a name to something the script never mentions",
        error.MixedRelationObject => "this relation's object is an entity in one place and a number in another; each relation holds one kind",
        error.MissingCueArguments => "a cue handler's arguments were read outside the handler",
        error.UnreachableCueHandler => "this handler can never run: an earlier handler has the same signature and no guard",
        error.UnknownArrivalMark => "this arrival rule needs a declared mark",
        error.UnknownMark => "this transition's 'at' names no mark of that scene",
        error.UnknownDoor => "no room has a door of this name: 'walk ... through' names an 'exit' mark of a room",
        error.AmbiguousDoor => "two rooms have a door of this name, so 'walk ... through' cannot tell which; rename one",
        error.NumberTargetSubject => "raise, lower, and roll into name one subject, such as Rep(Hero), and so does a property used as an amount",
        error.NumberNeedsProperty => "raise, lower, roll into, and their amounts need a property that holds numbers",
        error.AskTargetSubject => "an ask answers into one subject's property, such as into Name or into Name(Hero)",
        error.AskNeedsTextProperty => "an ask stores its answer as text in a property that holds things; declare it with 'property', with no range",
        error.NegativeAmount => "an amount is a whole number from 0; to take away, use lower",
        error.InvalidRollSpan => "a span runs from its lower end to its higher one, at most 255 values, such as roll 3 to 18",
        error.KeptNeedsProfile => "a kept relation needs a profile line naming its store, such as profile \"mygame\"",
        error.KeptInOpening => "a kept relation cannot be set at the top level, which runs again at every new run; set it in a handler",
        error.InvalidKeptRelation => "a kept relation is not known to this program",
        error.ValueOutOfRange => "this property has a declared range, and the value must be a whole number inside it",
        error.InvalidValueBound => "this property already has another range or is an axis; a relation has one range",
        error.UnknownPlaceholder => "a say text names something it cannot fill: use {Relation(Subject)}, {count Relation(a, b)}, a handler's parameter, such as {who}, or a 'text' block's name",
        error.FactPlaceholderSubject => "a fact placeholder reads one subject's value: write {Relation(Subject)}",
        error.PlaceholderNeedsProperty => "a fact placeholder reads a property relation's one value; declare it with 'property', or use {count Relation(a, b)} for a set",
        error.TooManyPlaceholders => "a say text names more than eight values",
        error.TextNamesItself => "this 'text' block names itself, directly or through another block's rows",
        error.TooManyTextLines => "this say line's 'text' blocks give it more than 64 possible lines; split the line",
        error.StatusPlaceholder => "a status line reads properties: write each value as '{Rel(Subject)}'",
        error.StatusRelation => "a status line reads a property the script declares; this one is not declared",
        error.StatusSubject => "a status line reads a thing the script declares; this one is not declared",
        error.StatusTooWide => "this status line can fill past 76 columns at its widest values; shorten it or declare narrower ranges ('from A to B')",
        error.NestingTooDeep => "listed choices nest more than 16 deep",
        error.PickVariable => "'pick' names a new lowercase variable, such as 'pick e where Unseen(Work, e) into Next(Player)'",
        error.PickPattern => "a pick's pattern names its variable once, with at most one other argument: a thing, a handler's parameter, or a property such as Current(Player)",
        error.PickTarget => "'pick' writes a property of one thing, such as 'into Next(Player)'",
        error.PickIntoKept => "'pick' cannot write a kept property: a rewind replays the draw but keeps the kept fact",
        error.PickWeight => "'weighted by' reads a number property of the picked thing, such as 'weighted by Weight(z)'",
        error.PickRead => "a pick's pattern reads a property of one thing, such as Current(Player)",
        error.ChoiceEachPattern => "a choice lists the matches of one fact with one new variable, such as 'where CaseFile(Player, f)'",
        error.ChoiceWindowWithoutMatch => "'from' and 'take' need a 'where' that names a new variable to list, such as 'where CaseFile(Player, f)'",
        error.ChoiceEachTake => "a set with more than one listed choice gives each one a 'take'",
        error.ChoiceEachHere => "a choice that lists matches needs its own stack; a 'when' body that reads no variable, or an 'interrupt with' body, runs on another routine's, so list from a routine or a handler",
        error.InvalidProgramText => "could not store this declaration's text",
        error.UnknownSocietyMember => "no society member has this name",
        error.SocietyNeedsSpatialSystem => "this society needs a spatial system",
        error.InvalidSocietyWorse => "a society need must say whether 'high' or 'low' is worse",
        error.InvalidSocietyMemberNeeds => "member needs must match the society's need declarations in order",
        error.UnknownSocietyActivity => "unknown society activity",
        error.UnknownSocietyPlace => "no society waypoint has this name",
        error.UnknownGridAttribute => "unknown grid cell attribute",
        error.UnknownGridMark => "no grid placement mark has this name",
        error.GridMarkOutsideRoom => "this mark belongs to a different room than the grid",
        error.InvalidGrid => "invalid grid dimensions, origin, or number of grids",
        error.CellOutOfBounds => "cell is outside the grid",
        error.DuplicateRoomGrid => "this room already has a grid",
        error.DuplicateGrid => "this grid name is already in use",
        error.UnknownDegradationStage => "no degradation stage has this name",
        error.InvalidConfig => "invalid degradation profile; check stage durations, vessel capacities, and relation names",
        error.DialogueTooLarge => "too many options in one choice set",
        error.TooManyCueParameters => "a cue handler can have at most three parameters",
        error.InvalidCueGuardPattern => "a cue guard needs one or two arguments per fact",
        error.NegatedGuardUnboundVariable => "a negated guard fact can only name a variable the cue or an earlier fact binds; write _ for any",
        error.OrBranchVariable => "a variable that only some 'or' branches bind cannot be read in the body; bind it in every branch or leave it out",
        error.TooManyCueGuardVariables => "a pattern or cue guard can bind at most eight variables",
        error.InvalidAgenda => "invalid agenda or too many agendas",
        error.UnknownHintRoom => "a need names no room, and no scene declares the prop or mark it names",
        error.InvalidGoal => "invalid goal or too many goals; check need names, prerequisites, rooms, and hint tiers",
        error.InvalidSpellbook => "invalid spellbook; check word kinds and tiers, and that each spell names a power, an element, and a form",
        error.InvalidDecision => "invalid decision; check its actor, cue, trigger lines, and scored options",
        error.InvalidScoreConfig => "invalid score; a mark falls at different times in two parts",
        error.InvalidRedLine => "invalid red lines; each must name an option a decision offers that character, and a decision needs one option left",
        error.InvalidArt => "invalid pixel art; the parser should have named the declaration, so please report this script",
        error.InvalidDilemma => "invalid dilemma; check its actor, cue, trigger lines, and that no decision shares its name",
        error.UnknownDilemmaAxis => "a dilemma weighs an axis that no 'axis' line declares",
        error.DilemmaCrossesRedLine => "this action is on the actor's red lines, so no tier may take it",
        error.InvalidAxis => "invalid axis; its name is already a relation, or the script declares too many axes",
        error.InvalidAxisValue => "a value on an axis needs a character and a whole number from -10 to +10",
        error.ComparisonNeedsProperty => "a comparison reads a property relation's one value; declare it with 'property', or use '3 points of' to total a set",
        error.NegativeValueOutsideAxis => "only a value on a declared axis may be negative",
        error.InvalidHeight => "a Raised height is at most 120 art pixels, and a Lowered one at most 64",
        error.HintTextTooLong => "a generated hint does not fit the caller's buffer",
        error.InvalidAlias => "alias phrases may use letters, digits, spaces, and apostrophes",
        error.InvalidFrame => "invalid command frame",
        error.InputTooLong => "command text is too long",
        error.TooManyWords => "command has too many words",
        // The declaration validator shares its error set with the container runtime.
        error.UnknownVessel => "vessel is not declared in this degradation profile",
        error.SameVessel => "source and target must be different vessels",
        error.SourceEmpty => "source vessel is empty",
        error.TargetNotEmpty => "target vessel is not empty",
        error.InsufficientCapacity => "target vessel cannot hold the source volume",
        error.VesselFailed => "vessel is in its terminal stage",
        error.InvalidState => "invalid vessel state",
        error.EntityLimitExceeded => "too many distinct entity names",
        error.EntityNameTooLong => "entity name exceeds 65,535 bytes",
        error.RelationLimitExceeded => "too many distinct relation names",
        error.RelationNameTooLong => "relation name exceeds 65,535 bytes",
        error.ReservedBookkeepingName => "names starting with '#' are reserved for the engine",
        error.WaypointNotFound => "waypoint could not be resolved",
        error.WaypointLimitExceeded => "too many waypoints (exceeds 65,535)",
        error.BytecodeTooLarge => "compiled bytecode exceeds the 1 MiB limit",
        error.JumpOffsetTooLarge => "this wait condition's 'and' or 'or' spans more than 32,767 bytes of bytecode",
        error.FarProgramNeedsEmptyWorld => "a program past 64 KiB of bytecode compiles only into an empty World and SpatialSystem",
        else => "compiler could not validate this script",
    };
}

test "P40-01: every code generation error has a user-facing message" {
    const result = @typeInfo(@TypeOf(Codegen.compile)).@"fn".return_type.?;
    const errors = @typeInfo(result).error_union.error_set;
    var missing: usize = 0;
    inline for (@typeInfo(errors).error_set.error_names.?) |name| {
        const err = @field(errors, name);
        if (std.mem.eql(u8, failure_message(err), "compiler could not validate this script")) {
            std.debug.print("missing compiler diagnostic for {s}\n", .{name});
            missing += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 0), missing);
}

test {
    _ = @import("compiler/lexer.zig");
    _ = @import("compiler/parser.zig");
    _ = @import("compiler/codegen.zig");
}

test "P15-03: check_source validates valid script and returns counts" {
    const testing = std.testing;
    const script =
        \\entity Guard, Cheese
        \\relation Carries(holder, item)
        \\
        \\routine Patrol(Guard):
        \\  wait 5 ticks
    ;

    const res = check_source(testing.allocator, script);
    try testing.expect(res.is_valid);
    try testing.expect(res.diagnostic() == null);
    try testing.expectEqual(@as(usize, 2), res.entity_count);
    try testing.expectEqual(@as(usize, 1), res.routine_count);
    try testing.expect(res.bytecode_len > 0);
}

test "P15-03: check_source reports diagnostic on invalid script syntax" {
    const testing = std.testing;
    const script =
        \\routine Patrol Guard):
        \\  wait 5 ticks
    ;

    const res = check_source(testing.allocator, script);
    try testing.expect(!res.is_valid);
    try testing.expect(res.diagnostic() != null);
    try testing.expectEqual(@as(u32, 1), res.diagnostic().?.line);
    try testing.expectEqual(@as(u32, 21), res.diagnostic().?.column);
    // `routine Name:` may leave out its actor (D-271), so the stray parenthesis is where the
    // header goes wrong.
    try testing.expect(std.mem.indexOf(u8, res.diagnostic().?.message, "expected ':'") != null);
}

test "P39-01: incomplete quoted names fail source validation" {
    for ([_][]const u8{ "entity \"", "entity \"Unfinished" }) |source| {
        const result = check_source(std.testing.allocator, source);
        try std.testing.expect(!result.is_valid);
        try std.testing.expect(result.diagnostic() != null);
    }
}

test "P40-01: lexical, syntax, numeric, and semantic diagnostics retain their source positions" {
    const testing = std.testing;
    const cases = [_]struct {
        source: []const u8,
        message: []const u8,
        line: u32,
        column: u32,
        hint: ?[]const u8 = null,
    }{
        .{ .source = "\"first\nsecond", .message = "unterminated string; add a closing double quote", .line = 1, .column = 1 },
        .{ .source = "routine Patrol(Guard):\n  say Guard: \"unfinished\nnext", .message = "unterminated string; add a closing double quote", .line = 2, .column = 14 },
        .{ .source = "# header\nrouitne Patrol(Guard):\n  wait 1 ticks", .message = "unexpected top-level text 'rouitne Patrol'", .line = 2, .column = 1, .hint = "routine" },
        .{ .source = "routine Patrol(Guard):\n  wiat 1 ticks", .message = "unexpected statement 'wiat 1'", .line = 2, .column = 3, .hint = "wait" },
        .{ .source = "routine Patrol(Guard):\n  walt 1 ticks", .message = "unexpected statement 'walt 1'", .line = 2, .column = 3 },
        .{ .source = "routine Patrol(Guard):\n  wait 1 tikcs", .message = "expected 'ticks', found 'tikcs'", .line = 2, .column = 10, .hint = "ticks" },
        .{ .source = "routine Patrol(Guard):\n  wait 4294967296 ticks", .message = "invalid tick count: '4294967296'", .line = 2, .column = 8 },
        .{ .source = "routine Patrol(Guard):\n  if roll 2d >= 8:", .message = "invalid dice expression: '2d'", .line = 2, .column = 11 },
        .{ .source = "play score Huming\nscore Humming: \"c\"", .message = "play of undeclared score 'Huming'", .line = 1, .column = 12, .hint = "Humming" },
        .{ .source = "play score Hump\nscore Hums: \"c\"\nscore Humpa: \"d\"", .message = "play of undeclared score 'Hump'", .line = 1, .column = 12 },
        .{ .source = "draft Signal(C, D, E, F)\nroutine Patrol(Guard):\n  weave Singal on Door", .message = "weave of undeclared draft 'Singal'", .line = 3, .column = 9, .hint = "Signal" },
        .{ .source = "marks: Gate\nwhen Guard arrives at Gtae:\n  wait 1 ticks", .message = "arrival at undeclared mark 'Gtae'", .line = 2, .column = 23, .hint = "Gate" },
        .{ .source = "scene Yard:\n  marks: Gate\ngrid Floor in Yard:\n  size 2 2\n  cell 10\n  place Gtae 0 0", .message = "no grid placement mark has this name", .line = 6, .column = 9, .hint = "Gate" },
        .{ .source = "entity Guard\nalias Guard: \"guard!\"", .message = "alias phrases may use letters, digits, spaces, and apostrophes", .line = 2, .column = 7 },
        .{ .source = "society S:\n  gathering Sq\n  flight to Sq every 2 ticks\n  need Hunger:\n    worse high, max 100\n    worsens 3, at rest 1\n    seeks at 55\n    trade from none: price 5, relief 50, floor 5\n    never steals", .message = "need 'Hunger' is missing 'item'", .line = 4, .column = 14 },
        .{ .source = "society S:\n  gathering Sq\n  flight to Sq every 2 ticks\n  need Hunger:\n    worse high, max 100, max 90", .message = "need 'Hunger' gives 'max' twice", .line = 5, .column = 26 },
        .{ .source = "society S:\n  gathering Sq\n  flight to Sq every 2 ticks\n  need Hunger:\n    worse high, hunger 3", .message = "need 'Hunger' has no part 'hunger'", .line = 5, .column = 17 },
        .{ .source = "society S:\n  gathering Sq\n  flight to Sq every 2 ticks\n  need Rest:\n    worse low, max 100\n    worsens 1, at rest 0\n    seeks at 20\n    stay at Sq: restore 9, until 90\n    activity sleeping\n    state \"weary\", verb \"rest\"\n    price 4", .message = "need 'Rest' stays, so it takes no trade parts", .line = 4, .column = 12 },
        .{ .source = "society S:\n  gathering Sq\n  flight to Sq every 2 ticks\n  member Baker:\n    idle working", .message = "member 'Baker' is missing 'gold N'", .line = 4, .column = 15 },
        .{ .source = "degradation D:\n  substance Grog\n  stage Sound lasts 0 ticks", .message = "stage 'Sound' lasts 0 ticks; write 'lasts forever' for the last stage", .line = 3, .column = 28 },
    };
    for (cases) |case| {
        const result = check_source(testing.allocator, case.source);
        errdefer std.debug.print("diagnostic source:\n{s}\n", .{case.source});
        try testing.expect(!result.is_valid);
        try testing.expectEqualStrings(case.message, result.message());
        try testing.expectEqual(case.line, result.line);
        try testing.expectEqual(case.column, result.column);
        if (case.hint) |hint| {
            try testing.expectEqualStrings(hint, result.suggestion() orelse "");
        } else try testing.expect(result.suggestion() == null);
    }
}

test "P40-01: a lexer allocation failure is reported instead of using a missing base indent" {
    const check = check_source(std.testing.failing_allocator, "entity Guard");
    try std.testing.expectEqualStrings("not enough memory to check this script", check.message());
}

test "P39-02: both compiler entry points reject oversized source" {
    const testing = std.testing;
    const source = try testing.allocator.alloc(u8, MAX_SOURCE_SIZE + 1);
    defer testing.allocator.free(source);
    @memset(source, ' ');
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    try testing.expectError(error.ScriptTooLarge, compile_source(testing.allocator, &world, null, source));
    const result = check_source(testing.allocator, source);
    try testing.expect(!result.is_valid);
    try testing.expectEqualStrings("script exceeds the 16 MiB source limit", result.message());
}

/// Fills a large stack frame with a byte pattern, so any slice still pointing at a returned
/// function's frame reads garbage. `noinline` keeps the frame real in release builds.
noinline fn scribble_stack(byte: u8) u8 {
    var junk: [8192]u8 = undefined;
    @memset(&junk, byte);
    std.mem.doNotOptimizeAway(&junk);
    return junk[junk.len / 2];
}

test "CheckResult owns its message after check_source returns" {
    const testing = std.testing;
    const res = check_source(testing.allocator, "routine Patrol Guard):\n  wait 5 ticks\n");
    // Reuse the stack the parser's `diag_buf` lived in, and the heap the arena held.
    _ = scribble_stack(0xAA);
    const noise = try testing.allocator.alloc(u8, 4096);
    defer testing.allocator.free(noise);
    @memset(noise, 0x55);

    const d = res.diagnostic().?;
    try testing.expectEqualStrings("expected ':', found ')'", d.message);
    try testing.expectEqualStrings(d.message, res.message());
    try testing.expectEqual(@as(u32, 1), d.line);
    try testing.expectEqual(@as(u32, 21), d.column);

    // A copied result carries the bytes, not a slice into the original.
    const copy = res;
    _ = scribble_stack(0x33);
    try testing.expectEqualStrings("expected ':', found ')'", copy.message());
}

test "routine names are unique across top-level, path, and during declarations" {
    const testing = std.testing;
    const top_level_duplicate =
        \\entity Guard, Hero
        \\routine Patrol(Guard):
        \\  wait 1 ticks
        \\routine Patrol(Hero):
        \\  wait 1 ticks
    ;
    const during_duplicate =
        \\during Crowd:
        \\  wait 1 ticks
        \\routine Crowd(Crowd):
        \\  wait 1 ticks
    ;
    const during_after_routine =
        \\routine Crowd(Crowd):
        \\  wait 1 ticks
        \\during Crowd:
        \\  wait 1 ticks
    ;
    const quoted_duplicate =
        \\routine "Judge Marrow"("Judge Marrow"):
        \\  wait 1 ticks
        \\routine "Judge Marrow"("Judge Marrow"):
        \\  wait 1 ticks
    ;
    const path_duplicate =
        \\entity Hero, Guard
        \\routine WitsPlan(Hero):
        \\  wait 1 ticks
        \\path Wits:
        \\  routine WitsPlan(Guard):
        \\    wait 1 ticks
    ;
    const two_path_duplicates =
        \\entity Hero, Guard
        \\path Wits:
        \\  routine Plan(Hero):
        \\    wait 1 ticks
        \\  routine Plan(Guard):
        \\    wait 1 ticks
    ;

    const cases = [_]struct { source: []const u8, line: u32, column: u32 }{
        .{ .source = top_level_duplicate, .line = 4, .column = 9 },
        .{ .source = during_duplicate, .line = 3, .column = 9 },
        .{ .source = during_after_routine, .line = 3, .column = 8 },
        .{ .source = quoted_duplicate, .line = 3, .column = 9 },
        .{ .source = path_duplicate, .line = 5, .column = 11 },
        .{ .source = two_path_duplicates, .line = 5, .column = 11 },
    };
    for (cases) |case| {
        const res = check_source(testing.allocator, case.source);
        try testing.expect(!res.is_valid);
        const d = res.diagnostic() orelse return error.TestUnexpectedResult;
        try testing.expectEqual(case.line, d.line);
        try testing.expectEqual(case.column, d.column);
        try testing.expectEqualStrings("routine name is already in use", d.message);
    }
}

const ARRIVAL_SCRIPT =
    \\scene Stall at Dusk:
    \\cast: Scout
    \\marks: Well, Gate, Barn
    \\
    \\routine Idle(Scout):
    \\  wait 500 ticks
    \\
    \\when Scout arrives at Gate:
    \\  remember ReachedGate(Scout, true)
;

test "P32-18: an arrival rule fires once per completed walk, not while resting or when placed" {
    const testing = std.testing;
    const vm_mod = @import("vm.zig");

    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compile_source(testing.allocator, &world, &spatial, ARRIVAL_SCRIPT);
    defer compiled.deinit();

    // `at` is still an ordinary word inside names.
    const yard = world.lookup_entity("Stall at Dusk").?;
    const scout = world.lookup_entity("Scout").?;
    const well = spatial.graph.find_waypoint_in_room(yard, "Well").?;
    const gate = spatial.graph.find_waypoint_in_room(yard, "Gate").?;
    const barn = spatial.graph.find_waypoint_in_room(yard, "Barn").?;
    spatial.graph.waypoints.items[well - 1].pos = .{ .x = 0, .y = 0 };
    spatial.graph.waypoints.items[gate - 1].pos = .{ .x = 20, .y = 0 };
    spatial.graph.waypoints.items[barn - 1].pos = .{ .x = 40, .y = 0 };
    spatial.graph.edges.clearRetainingCapacity();
    try spatial.graph.connect(well, gate, null);
    try spatial.graph.connect(gate, barn, null);
    try spatial.register_entity(scout, well, 10);

    var vm = vm_mod.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    vm.spatial = &spatial;
    try vm.load_compiled_rules(&compiled);
    const idle = try vm.spawn_routine(scout, compiled.routine_entries.get("Idle").?);

    const reached = world.lookup_relation("ReachedGate").?;
    const Check = struct {
        fn ticks(v: *vm_mod.VM, n: usize) !void {
            for (0..n) |_| try v.step_tick();
        }
    };

    // Standing at the Well without having walked is not an arrival anywhere.
    try Check.ticks(&vm, 2);
    try testing.expect(!world.has_fact(scout, reached, null));

    // Two ticks of walking: the rule fires on the tick the walk completes.
    _ = try spatial.walk_to(scout, gate);
    try vm.step_tick();
    try testing.expect(!world.has_fact(scout, reached, null));
    try vm.step_tick();
    try testing.expect(world.has_fact(scout, reached, null));

    // The rule interrupted the actor's routine and handed control back to it.
    const fiber = vm.fibers.items[idle - 1];
    try testing.expectEqual(@as(usize, 0), fiber.interrupt_stack.items.len);
    try testing.expectEqual(vm_mod.FiberStateTag.waiting_ticks, std.meta.activeTag(fiber.state));

    // Resting at the mark is a level, not an edge: no second firing.
    _ = world.forget(scout, reached, null);
    try Check.ticks(&vm, 3);
    try testing.expect(!world.has_fact(scout, reached, null));

    // Being placed on the mark is not an arrival.
    _ = try spatial.transition_actor(scout, yard, barn);
    _ = try spatial.transition_actor(scout, yard, gate);
    try Check.ticks(&vm, 2);
    try testing.expect(!world.has_fact(scout, reached, null));

    // A walk to the mark the actor already stands on completes at once and counts.
    _ = try spatial.walk_to(scout, gate);
    try vm.step_tick();
    try testing.expect(world.has_fact(scout, reached, null));
    _ = world.forget(scout, reached, null);

    // Arriving elsewhere does not fire, and neither does walking through the mark on the way
    // to another one.
    _ = try spatial.walk_to(scout, barn);
    try Check.ticks(&vm, 3);
    try testing.expectEqual(barn, spatial.get_current_waypoint(scout).?);
    try testing.expect(!world.has_fact(scout, reached, null));
    _ = try spatial.walk_to(scout, well);
    try Check.ticks(&vm, 5);
    try testing.expectEqual(well, spatial.get_current_waypoint(scout).?);
    try testing.expect(!world.has_fact(scout, reached, null));

    // Walking back to the mark fires again.
    _ = try spatial.walk_to(scout, gate);
    try Check.ticks(&vm, 2);
    try testing.expect(world.has_fact(scout, reached, null));
}

test "P32-18: arrival rules report a missing 'at' and an undeclared mark with a location" {
    const testing = std.testing;

    const no_at = check_source(testing.allocator,
        \\scene Yard:
        \\cast: Scout
        \\marks: Gate
        \\
        \\when Scout arrives Gate:
        \\  remember ReachedGate(Scout, true)
    );
    try testing.expect(!no_at.is_valid);
    try testing.expectEqual(@as(u32, 5), no_at.diagnostic().?.line);
    try testing.expect(std.mem.indexOf(u8, no_at.diagnostic().?.message, "expected 'at'") != null);

    const unknown = check_source(testing.allocator,
        \\scene Yard:
        \\cast: Scout
        \\marks: Gate
        \\
        \\when Scout arrives at Cellar:
        \\  remember ReachedGate(Scout, true)
    );
    try testing.expect(!unknown.is_valid);
    try testing.expectEqual(@as(u32, 5), unknown.diagnostic().?.line);
    try testing.expectEqual(@as(u32, 23), unknown.diagnostic().?.column);
    try testing.expect(std.mem.indexOf(u8, unknown.diagnostic().?.message, "undeclared mark 'Cellar'") != null);

    const valid = check_source(testing.allocator, ARRIVAL_SCRIPT);
    try testing.expect(valid.is_valid);
    try testing.expectEqual(@as(usize, 1), valid.rule_count);
}

test "P32-27: an unmatched cue has no handler; defaults and variable parameters are explicit" {
    const testing = std.testing;
    const script =
        \\scene Yard:
        \\cast: Scout, Warden
        \\props: Gate, Well, Lamp, Oil
        \\
        \\on cue Uses(Scout, Gate):
        \\  remember Opened(Gate, true)
        \\
        \\on cue LooksAt(Scout, Gate):
        \\  say Scout: "A gate."
        \\
        \\on cue LooksAt(Scout):
        \\  say Scout: "Nothing special."
        \\
        \\on cue Greets(visitor, Warden):
        \\  say Warden: "State your business."
        \\
        \\on cue Uses(Scout, Lamp, Oil):
        \\  remember Lit(Lamp, true)
        \\
        \\on cue Waves(waver, target):
        \\  say Warden: "Hm."
    ;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compile_source(testing.allocator, &world, &spatial, script);
    defer compiled.deinit();

    const gate = compiled.find_cue_handler("Uses", "Scout", "Gate", null).?;

    // No handler names the Well or the Warden, so nothing runs: not the Gate handler.
    try testing.expectEqual(@as(?usize, null), compiled.find_cue_handler("Uses", "Scout", "Well", null));
    try testing.expectEqual(@as(?usize, null), compiled.find_cue_handler("Uses", "Warden", "Gate", null));
    try testing.expectEqual(@as(?usize, null), compiled.find_cue_handler("Uses", "Scout", null, null));
    try testing.expectEqual(@as(?usize, null), compiled.find_cue_handler("Unknown", "Scout", "Gate", null));

    // An actor-only handler is the declared default for that actor, and only for that actor.
    const specific = compiled.find_cue_handler("LooksAt", "Scout", "Gate", null).?;
    const default = compiled.find_cue_handler("LooksAt", "Scout", "Well", null).?;
    try testing.expect(specific != default);
    try testing.expectEqual(default, compiled.find_cue_handler("LooksAt", "Scout", null, null).?);
    try testing.expectEqual(@as(?usize, null), compiled.find_cue_handler("LooksAt", "Warden", "Well", null));

    // A parameter declared as a variable matches any entity in that position.
    const greets = compiled.find_cue_handler("Greets", "Scout", "Warden", null).?;
    try testing.expectEqual(greets, compiled.find_cue_handler("Greets", "Warden", "Warden", null).?);
    try testing.expectEqual(@as(?usize, null), compiled.find_cue_handler("Greets", "Scout", "Gate", null));
    try testing.expect(compiled.find_cue_handler("Waves", "Scout", "Well", null) != null);

    // Two items combine in either order, and only those two.
    const lit = compiled.find_cue_handler("Uses", "Scout", "Lamp", "Oil").?;
    try testing.expect(lit != gate);
    try testing.expectEqual(lit, compiled.find_cue_handler("Uses", "Scout", "Oil", "Lamp").?);
    try testing.expectEqual(@as(?usize, null), compiled.find_cue_handler("Uses", "Scout", "Lamp", "Gate"));

    // A handler with no parameters could never be fired, so it is a compile error.
    const empty = check_source(testing.allocator, "entity Scout\non cue Rings():\n  wait 1 ticks\n");
    try testing.expect(!empty.is_valid);
    try testing.expect(std.mem.indexOf(u8, empty.diagnostic().?.message, "needs an actor") != null);
}

test "D-072: cue where guards bind cue parameters and fall through to the next handler" {
    const testing = std.testing;
    const script =
        \\entity Cat, Guard, Bard, Cheese, Fish, Lamp, Oil
        \\
        \\on cue Steal(Cat, victim) where CharmedBy(victim, _) and Carries(victim, loot):
        \\  remember Stolen(Cat)
        \\
        \\on cue Steal(thief, victim):
        \\  remember Caught(thief)
        \\
        \\on cue Fills(Cat, Lamp, fuel) where Fuel(fuel):
        \\  remember Lit(Lamp)
    ;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compile_source(testing.allocator, &world, null, script);
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 2), compiled.cue_guards.items.len);

    const cat = world.lookup_entity("Cat").?;
    const guard = world.lookup_entity("Guard").?;
    const bard = world.lookup_entity("Bard").?;
    const cheese = world.lookup_entity("Cheese").?;
    const fish = world.lookup_entity("Fish").?;
    const carries = world.lookup_relation("Carries").?;
    const charmed = world.lookup_relation("CharmedBy").?;

    const guarded = compiled.find_cue_handler("Steal", "Cat", "Guard", null).?;
    const fallback = compiled.find_cue_handler("Steal", "Bard", "Guard", null).?;
    try testing.expect(guarded != fallback);

    // Neither fact holds: the guarded handler declines and the variable handler runs.
    try testing.expectEqual(fallback, compiled.select_cue_handler(&world, "Steal", cat, guard, null).?);

    // The facts hold for the Bard, not for the Guard the cue names: `victim` is bound to the
    // cue's target, so the guard still fails.
    _ = try world.remember(bard, charmed, guard.to_int(), 0);
    _ = try world.remember(bard, carries, cheese.to_int(), 0);
    try testing.expectEqual(fallback, compiled.select_cue_handler(&world, "Steal", cat, guard, null).?);
    try testing.expectEqual(guarded, compiled.select_cue_handler(&world, "Steal", cat, bard, null).?);

    // Both clauses must hold for the same victim.
    _ = try world.remember(guard, charmed, bard.to_int(), 0);
    try testing.expectEqual(fallback, compiled.select_cue_handler(&world, "Steal", cat, guard, null).?);
    _ = try world.remember(guard, carries, fish.to_int(), 0);
    try testing.expectEqual(guarded, compiled.select_cue_handler(&world, "Steal", cat, guard, null).?);

    // Two items combine in either order (D-013). Fired as (Oil, Lamp), the handler matches with
    // the targets swapped, so `fuel` binds to the Oil, not to the cue's second target.
    const oil = world.lookup_entity("Oil").?;
    const lamp = world.lookup_entity("Lamp").?;
    _ = try world.remember(oil, try world.intern_relation("Fuel", .set), 0, 0);
    const fills = compiled.find_cue_handler("Fills", "Cat", "Lamp", "Oil").?;
    try testing.expectEqual(fills, compiled.select_cue_handler(&world, "Fills", cat, lamp, oil).?);
    try testing.expectEqual(fills, compiled.select_cue_handler(&world, "Fills", cat, oil, lamp).?);
    try testing.expectEqual(@as(?usize, null), compiled.select_cue_handler(&world, "Fills", cat, lamp, fish));

    // A guard pattern names a state or a fact; three arguments are a compile error.
    const wide = check_source(testing.allocator,
        \\entity Cat
        \\on cue Pounce(Cat, prey) where Near(Cat, prey, 3):
        \\  wait 1 ticks
    );
    try testing.expect(!wide.is_valid);
    // The parser refuses a third fact argument everywhere since P74-01, before codegen's own check.
    try testing.expect(std.mem.indexOf(u8, wide.message(), "third argument '3'") != null);
    try testing.expectEqual(@as(u32, 2), wide.line);
    try testing.expectEqual(@as(u32, 48), wide.column);
}

test "D-072: VM.fire_cue runs nothing when every matching handler's guard fails" {
    const testing = std.testing;
    const vm_mod = @import("vm.zig");
    const script =
        \\entity Cat, Guard, Cheese
        \\on cue Steal(Cat, victim) where Carries(victim, Cheese):
        \\  remember Stolen(Cheese)
    ;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compile_source(testing.allocator, &world, null, script);
    defer compiled.deinit();
    var vm = vm_mod.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    const cat = world.lookup_entity("Cat").?;
    const guard = world.lookup_entity("Guard").?;
    const cheese = world.lookup_entity("Cheese").?;

    try testing.expectEqual(@as(?vm_mod.FiberId, null), try vm.fire_cue(&compiled, "Steal", cat, guard, null));
    try testing.expectEqual(@as(usize, 0), vm.emitted_cues.items.len);

    _ = try world.remember(guard, try world.intern_relation("Carries", .set), cheese.to_int(), 0);
    try testing.expect((try vm.fire_cue(&compiled, "Steal", cat, guard, null)) != null);
    _ = try vm.step_tick();
    try testing.expect(world.has_fact(cheese, world.lookup_relation("Stolen").?, null));
}

pub const ORDERED_HANDLERS =
    \\entity Scout, Lamp, Oil, Cask
    \\
    \\on cue Uses(Scout, Lamp) where Lit(Lamp):
    \\  remember Burning(Scout)
    \\
    \\on cue Uses(Scout, Lamp) where Full(Oil):
    \\  remember Fills(Scout)
    \\
    \\on cue Uses(Scout, Lamp):
    \\  remember Dry(Scout)
    \\
    \\on cue Uses(Scout, Cask) where Full(Oil):
    \\  remember Spills(Scout)
    \\
    \\on cue Uses(Scout, Cask) where Lit(Lamp):
    \\  remember Warms(Scout)
    \\
    \\on cue Uses(Scout, thing):
    \\  remember Fiddles(Scout)
;

/// Fires `Uses(Scout, target)`, runs the handler, and reports whether it remembered `state`.
fn uses_answers(vm: anytype, compiled: *const CompiledProgram, world: *World, target: []const u8, state: []const u8) !bool {
    const scout = world.lookup_entity("Scout").?;
    _ = (try vm.fire_cue(compiled, "Uses", scout, world.lookup_entity(target).?, null)) orelse return false;
    _ = try vm.step_tick();
    const relation = world.lookup_relation(state) orelse return false;
    return world.has_fact(scout, relation, null);
}

test "P48-01: handlers that share a signature run in source order, each failed guard falling through" {
    const testing = std.testing;
    const vm_mod = @import("vm.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compile_source(testing.allocator, &world, null, ORDERED_HANDLERS);
    defer compiled.deinit();
    var vm = vm_mod.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    const lit = try world.intern_relation("Lit", .set);
    const full = try world.intern_relation("Full", .set);

    // No guard holds: the unguarded third handler is the default for the Lamp.
    try testing.expect(try uses_answers(&vm, &compiled, &world, "Lamp", "Dry"));
    // The second guard holds; the first still fails, so the second runs.
    _ = try world.remember(world.lookup_entity("Oil").?, full, 0, 0);
    try testing.expect(try uses_answers(&vm, &compiled, &world, "Lamp", "Fills"));
    // Both hold: the first in source order wins.
    _ = try world.remember(world.lookup_entity("Lamp").?, lit, 0, 0);
    try testing.expect(try uses_answers(&vm, &compiled, &world, "Lamp", "Burning"));

    // The Cask's two guarded handlers both hold, so the first runs; with neither, the
    // search leaves the signature for the broader `Uses(Scout, thing)` (D-072).
    try testing.expect(try uses_answers(&vm, &compiled, &world, "Cask", "Spills"));
    _ = world.forget(world.lookup_entity("Oil").?, full, null);
    try testing.expect(try uses_answers(&vm, &compiled, &world, "Cask", "Warms"));
    _ = world.forget(world.lookup_entity("Lamp").?, lit, null);
    try testing.expect(try uses_answers(&vm, &compiled, &world, "Cask", "Fiddles"));

    // The name-only lookup still names a signature's first handler.
    const first = compiled.find_cue_handler("Uses", "Scout", "Lamp", null).?;
    try testing.expect(compiled.cue_handler_chain.get(first) != null);
}

test "P48-01: a handler after an unguarded one of the same signature is refused, naming both lines" {
    const testing = std.testing;
    const cases = [_]struct { source: []const u8, line: u32, column: u32, earlier: u32 }{
        .{ .source =
        \\entity Scout, Lamp
        \\on cue Uses(Scout, Lamp):
        \\  wait 1 ticks
        \\on cue Uses(Scout, Lamp) where Lit(Lamp):
        \\  wait 1 ticks
        , .line = 4, .column = 8, .earlier = 2 },
        // Variable parameters share one signature whatever they are called.
        .{ .source =
        \\entity Scout, Lamp
        \\on cue Uses(Scout, thing) where Lit(thing):
        \\  wait 1 ticks
        \\on cue Uses(Scout, item):
        \\  wait 1 ticks
        \\on cue Uses(Scout, other):
        \\  wait 1 ticks
        , .line = 6, .column = 8, .earlier = 4 },
    };
    for (cases) |case| {
        const res = check_source(testing.allocator, case.source);
        try testing.expect(!res.is_valid);
        const d = res.diagnostic() orelse return error.TestUnexpectedResult;
        try testing.expectEqual(case.line, d.line);
        try testing.expectEqual(case.column, d.column);
        var buf: [128]u8 = undefined;
        const want = try std.fmt.bufPrint(&buf, "this handler can never run: the handler on line {d} has the same signature and no guard", .{case.earlier});
        try testing.expectEqualStrings(want, d.message);
    }
}

test "P48-02: a cue handler body reads the entities its cue was fired with" {
    const testing = std.testing;
    const bound_bodies =
        \\entity Cat, Guard, Bard, Cheese, Lamp, Oil, Hero
        \\
        \\on cue Steal(Cat, victim) where Carries(victim, loot):
        \\  remember Robbed(victim)
        \\  remember Holds(Cat, loot)
        \\  forget Carries(victim, loot)
        \\
        \\on cue Greets(Hero, other):
        \\  remember Met(Hero, other)
        \\  if Charmed(other):
        \\    remember Smitten(other)
        \\  say other: "Well met."
        \\
        \\on cue Fills(Cat, Lamp, fuel):
        \\  remember Burns(Lamp, fuel)
        \\
        \\on cue Waits(Hero, thing):
        \\  wait until thing is lit
        \\  remember Saw(Hero, thing)
    ;
    const vm_mod = @import("vm.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compile_source(testing.allocator, &world, null, bound_bodies);
    defer compiled.deinit();
    var vm = vm_mod.VM.init(testing.allocator, &world, &compiled.chunk);
    defer vm.deinit();
    const e = struct {
        fn of(w: *World, name: []const u8) world_mod.EntityId {
            return w.lookup_entity(name).?;
        }
    }.of;
    const carries = world.lookup_relation("Carries").?;

    // `victim` is the cue's target and `loot` what the guard matched; neither is interned as
    // a name of its own.
    _ = try world.remember(e(&world, "Guard"), carries, e(&world, "Cheese").to_int(), 0);
    _ = (try vm.fire_cue(&compiled, "Steal", e(&world, "Cat"), e(&world, "Guard"), null)).?;
    _ = try vm.step_tick();
    try testing.expect(world.has_fact(e(&world, "Guard"), world.lookup_relation("Robbed").?, null));
    try testing.expect(world.has_fact(e(&world, "Cat"), world.lookup_relation("Holds").?, e(&world, "Cheese").to_int()));
    try testing.expect(!world.has_fact(e(&world, "Guard"), carries, e(&world, "Cheese").to_int()));
    try testing.expect(world.lookup_entity("victim") == null);
    try testing.expect(world.lookup_entity("loot") == null);

    // An unguarded handler binds too, in a condition and as a speaker.
    _ = try world.remember(e(&world, "Bard"), try world.intern_relation("Charmed", .set), 0, 0);
    _ = (try vm.fire_cue(&compiled, "Greets", e(&world, "Hero"), e(&world, "Bard"), null)).?;
    _ = try vm.step_tick();
    try testing.expect(world.has_fact(e(&world, "Hero"), world.lookup_relation("Met").?, e(&world, "Bard").to_int()));
    try testing.expect(world.has_fact(e(&world, "Bard"), world.lookup_relation("Smitten").?, null));
    var said = false;
    for (vm.emitted_cues.items) |cue| {
        if (cue.cue_id == 2 and cue.args[0] == e(&world, "Bard").to_int()) said = true;
    }
    try testing.expect(said);

    // Two items combine in either order (D-013): fired as (Oil, Lamp), `fuel` is still the Oil.
    _ = (try vm.fire_cue(&compiled, "Fills", e(&world, "Cat"), e(&world, "Oil"), e(&world, "Lamp"))).?;
    _ = try vm.step_tick();
    try testing.expect(world.has_fact(e(&world, "Lamp"), world.lookup_relation("Burns").?, e(&world, "Oil").to_int()));

    // A `wait until` reads the binding on each tick it is checked.
    _ = (try vm.fire_cue(&compiled, "Waits", e(&world, "Hero"), e(&world, "Lamp"), null)).?;
    _ = try vm.step_tick();
    _ = try vm.step_tick();
    try testing.expect(world.lookup_relation("Saw") == null or !world.has_fact(e(&world, "Hero"), world.lookup_relation("Saw").?, null));
    _ = try world.remember(e(&world, "Lamp"), world.lookup_relation("Lit").?, 0, 0);
    _ = try vm.step_tick();
    _ = try vm.step_tick();
    try testing.expect(world.has_fact(e(&world, "Hero"), world.lookup_relation("Saw").?, e(&world, "Lamp").to_int()));
}

test "P48-02: a state word and its capitalised relation are one fact" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compile_source(testing.allocator, &world, null,
        \\entity Lamp
        \\Lamp is lit
    );
    defer compiled.deinit();
    try testing.expect(world.lookup_relation("lit") == null);
    try testing.expect(world.lookup_relation("Lit") != null);
}

test "P48-02: lowercase names of things and unbound variables are refused where they are written" {
    const testing = std.testing;
    const cases = [_]struct { source: []const u8, line: u32, column: u32, message: []const u8, help: ?[]const u8 }{
        .{ .source = "entity Hero\nroutine Idle(Hero):\n  remember Holds(Hero, sword)\n", .line = 3, .column = 24, .message = "a lowercase name is a variable, and nothing binds this one here; names of things start with a capital letter", .help = "Sword" },
        .{ .source = "entity Hero, hero\n", .line = 1, .column = 14, .message = "names of things start with a capital letter", .help = "Hero" },
        .{ .source = "relation lit(thing)\n", .line = 1, .column = 10, .message = "names of things start with a capital letter", .help = "Lit" },
        .{ .source = "entity Hero\nwhen who stops Armed:\n  remember Alert(who)\n", .line = 3, .column = 18, .message = "a falling one-shot when rule has no matching row to bind; use 'when each' or name the entity", .help = null },
        .{ .source = "entity Hero\nscene Yard:\nmarks: Gate\non cue Goes(Hero, place):\n  transition to scene place\n", .line = 5, .column = 23, .message = "a cue parameter cannot be used in this statement", .help = null },
    };
    for (cases) |case| {
        const res = check_source(testing.allocator, case.source);
        try testing.expect(!res.is_valid);
        const d = res.diagnostic() orelse return error.TestUnexpectedResult;
        try testing.expectEqualStrings(case.message, d.message);
        try testing.expectEqual(case.line, d.line);
        try testing.expectEqual(case.column, d.column);
        if (case.help) |help| try testing.expectEqualStrings(help, res.suggestion() orelse "") else try testing.expect(res.suggestion() == null);
    }
}

test "P48-08: a script declares its save version, and its build has a fingerprint" {
    const testing = std.testing;
    const base =
        \\entity Hero
        \\routine Idle(Hero):
        \\  wait 1 ticks
        \\
    ;
    const Build = struct {
        fn identity(source: []const u8) !@import("save.zig").ProgramIdentity {
            var world = try World.init(testing.allocator, 1024 * 1024);
            defer world.deinit();
            var compiled = try compile_source(testing.allocator, &world, null, source);
            defer compiled.deinit();
            return compiled.identity();
        }
    };
    const plain = try Build.identity(base);
    try testing.expectEqual(@as(u32, 1), plain.save_version);
    try testing.expect(plain.known());

    // A comment changes nothing the program does, so the build is the same.
    try testing.expectEqual(plain.fingerprint, (try Build.identity("# a note\n" ++ base)).fingerprint);
    // Waiting longer is a different build; declaring a save version changes only the version.
    try testing.expect(plain.fingerprint != (try Build.identity("entity Hero\nroutine Idle(Hero):\n  wait 2 ticks\n")).fingerprint);
    const declared = try Build.identity("save version 3\n" ++ base);
    try testing.expectEqual(@as(u32, 3), declared.save_version);
    try testing.expectEqual(plain.fingerprint, declared.fingerprint);

    const cases = [_]struct { source: []const u8, line: u32, column: u32 }{
        .{ .source = "save version 2\nsave version 3\n", .line = 2, .column = 1 },
        .{ .source = "save version 0\n", .line = 1, .column = 14 },
        .{ .source = "save version two\n", .line = 1, .column = 14 },
    };
    for (cases) |case| {
        const res = check_source(testing.allocator, case.source);
        try testing.expect(!res.is_valid);
        const d = res.diagnostic() orelse return error.TestUnexpectedResult;
        try testing.expectEqual(case.line, d.line);
        try testing.expectEqual(case.column, d.column);
    }
    // `save` and `version` stay usable as names.
    try testing.expect(check_source(testing.allocator, "entity Save, Version\n").is_valid);
}

test "P48-08: a relation's object kind is inferred, and using it both ways is refused" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compile_source(testing.allocator, &world, null,
        \\axis Mercy between Cruelty and Weakness
        \\entity Hero, Coin, Lamp
        \\remember Holds(Hero, Coin)
        \\remember Gold(Hero, 3)
        \\remember Mercy(Hero, 2)
        \\remember Lit(Lamp)
        \\on cue Gives(Hero, thing):
        \\  remember Owes(Hero, thing)
    );
    defer compiled.deinit();
    const kind = struct {
        fn of(w: *const World, name: []const u8) world_mod.ObjectKind {
            return w.object_kind(w.lookup_relation(name).?);
        }
    }.of;
    try testing.expectEqual(world_mod.ObjectKind.entity, kind(&world, "Holds"));
    try testing.expectEqual(world_mod.ObjectKind.number, kind(&world, "Gold"));
    try testing.expectEqual(world_mod.ObjectKind.number, kind(&world, "Mercy"));
    try testing.expectEqual(world_mod.ObjectKind.entity, kind(&world, "Owes"));
    try testing.expectEqual(world_mod.ObjectKind.unknown, kind(&world, "Lit"));

    const mixed = check_source(testing.allocator,
        \\entity Hero, Coin
        \\remember Holds(Hero, Coin)
        \\routine Idle(Hero):
        \\  if Holds(Hero, 2):
        \\    wait 1 ticks
    );
    try testing.expect(!mixed.is_valid);
    try testing.expectEqualStrings("MixedRelationObject", mixed.kind());
    try testing.expectEqual(@as(u32, 4), mixed.diagnostic().?.line);
    try testing.expectEqual(@as(u32, 18), mixed.diagnostic().?.column);
}

test "D-309: a height past its range is refused, in a fact or on a walk area line" {
    const testing = std.testing;
    const high = check_source(testing.allocator,
        \\entity Hero
        \\remember Raised(Hero, 121)
    );
    try testing.expect(!high.is_valid);
    try testing.expectEqualStrings("InvalidHeight", high.kind());
    const deep = check_source(testing.allocator,
        \\entity Hero
        \\remember Lowered(Hero, 65)
    );
    try testing.expect(!deep.is_valid);
    try testing.expectEqualStrings("InvalidHeight", deep.kind());
    const fine = check_source(testing.allocator,
        \\entity Hero
        \\remember Raised(Hero, 120)
        \\remember Lowered(Hero, 64)
    );
    try testing.expect(fine.is_valid);
    // Facts hold no negative number outside an axis, which is why sinking is its own relation.
    const negative = check_source(testing.allocator,
        \\entity Hero
        \\remember Raised(Hero, -4)
    );
    try testing.expect(!negative.is_valid);
    const area = check_source(testing.allocator,
        \\scene Yard:
        \\cast: Hero
        \\marks: Gate
        \\room Yard:
        \\  mark Gate at 40 120
        \\  walk area 10 100, 300 100, 300 170 height -65
    );
    try testing.expect(!area.is_valid);
    const ledge = check_source(testing.allocator,
        \\scene Yard:
        \\cast: Hero
        \\marks: Gate
        \\room Yard:
        \\  mark Gate at 40 120
        \\  walk area 10 100, 300 100, 300 170 facing Left scale 80 at 100 to 100 at 170 height -64
        \\  walk area Ledge: 10 40, 60 40, 60 60 height 120
    );
    try testing.expect(ledge.is_valid);
}

test "D-310: a screen shake needs its ticks, 1 to 60, and a strength of 1 to 8" {
    const testing = std.testing;
    const ok = check_source(testing.allocator,
        \\entity Hero
        \\routine Boom(Hero):
        \\  shake screen for 60 ticks strength 8
        \\  shake screen for 1 tick
    );
    try testing.expect(ok.is_valid);
    for ([_][]const u8{
        "entity Hero\nroutine Boom(Hero):\n  shake screen for 61 ticks\n",
        "entity Hero\nroutine Boom(Hero):\n  shake screen for 0 ticks\n",
        "entity Hero\nroutine Boom(Hero):\n  shake screen for 4 ticks strength 9\n",
        "entity Hero\nroutine Boom(Hero):\n  shake screen 4 ticks\n",
    }) |src| try testing.expect(!check_source(testing.allocator, src).is_valid);
}

test "D-311: act takes a cue with an actor and a target, and act is still a word" {
    const testing = std.testing;
    const ok = check_source(testing.allocator,
        \\entity Hero, Purser, Coin
        \\routine Errand(Hero):
        \\  act TalksTo(Hero, Purser)
        \\  act Gives(Hero, Purser, Coin)
        \\on cue Wakes(act):
        \\  act is lit
    );
    try testing.expect(ok.is_valid);
    for ([_][]const u8{
        "entity Hero\nroutine Errand(Hero):\n  act TalksTo(Hero)\n",
        "entity Hero, A, B, C\nroutine Errand(Hero):\n  act TalksTo(Hero, A, B, C)\n",
        "entity Hero\nroutine Errand(Hero):\n  act\n",
    }) |src| try testing.expect(!check_source(testing.allocator, src).is_valid);
}

test "D-214: player, LOOK text, and transition at a mark compile, and their mistakes are named" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compile_source(testing.allocator, &world, &spatial,
        \\scene Base:
        \\cast: Maren
        \\props: Stairwell, Lantern
        \\marks: Doorway, StairFoot
        \\scene "Meet at Dawn":
        \\  marks: Gate
        \\scene Belfry:
        \\props: Bell
        \\marks: StairTop, BellMark
        \\player Maren
        \\look Stairwell: "A spiral stair up to the belfry."
        \\on cue Uses(Maren, Stairwell):
        \\  transition to scene Belfry at StairTop
        \\on cue Uses(Maren, Bell):
        \\  transition to scene "Base" at StairFoot
        \\on cue Uses(Maren, Lantern):
        \\  transition to scene Meet at Dawn
    );
    defer compiled.deinit();
    try testing.expectEqual(world.lookup_entity("Maren").?, compiled.player);
    for (spatial.hotspots.items) |hs| {
        const name = world.get_entity_name(hs.entity).?;
        if (std.mem.eql(u8, name, "Stairwell")) try testing.expectEqualStrings("A spiral stair up to the belfry.", hs.examine_text);
        if (std.mem.eql(u8, name, "Lantern")) try testing.expectEqualStrings("Lantern", hs.examine_text);
    }
    // Two transitions name a mark; the scene whose name holds "at" is still one scene.
    const code = compiled.chunk.code.items;
    const op_at = [_]u8{@intFromEnum(bytecode_mod.Opcode.transition_scene_at)};
    const op_plain = [_]u8{@intFromEnum(bytecode_mod.Opcode.transition_scene)};
    const id = struct {
        fn bytes(w: *World, name: []const u8) [4]u8 {
            var b: [4]u8 = undefined;
            std.mem.writeInt(u32, &b, w.lookup_entity(name).?.to_int(), .little);
            return b;
        }
    }.bytes;
    try testing.expect(std.mem.indexOf(u8, code, &(op_at ++ id(&world, "Belfry") ++ id(&world, "StairTop"))) != null);
    try testing.expect(std.mem.indexOf(u8, code, &(op_at ++ id(&world, "Base") ++ id(&world, "StairFoot"))) != null);
    try testing.expect(std.mem.indexOf(u8, code, &(op_plain ++ id(&world, "Meet at Dawn"))) != null);

    const cases = [_]struct { script: []const u8, line: u32, kind: []const u8 }{
        .{ .script = "scene Yard:\ncast: Hero\nmarks: Gate\nplayer Ghost\n", .line = 4, .kind = "UnexpectedToken" },
        .{ .script = "scene Yard:\ncast: Hero\nprops: Bucket\nmarks: Gate\nlook Hero: \"A hero.\"\n", .line = 5, .kind = "UnexpectedToken" },
        .{ .script = "scene Yard:\ncast: Hero\nmarks: Gate\nplayer Hero\nplayer Hero\n", .line = 5, .kind = "UnexpectedToken" },
        .{ .script = "scene Yard:\ncast: Hero\nmarks: Gate\non cue Uses(Hero, Hero):\n  transition to scene Yard at Well\n", .line = 5, .kind = "UnknownMark" },
    };
    for (cases) |case| {
        const res = check_source(testing.allocator, case.script);
        errdefer std.debug.print("case: {s}\n", .{case.script});
        try testing.expect(!res.is_valid);
        try testing.expectEqual(case.line, res.diagnostic().?.line);
        try testing.expectEqualStrings(case.kind, res.kind_name);
    }
}

test "D-216: a scene's header name, and on enter and on leave, compile; a second name is refused" {
    const testing = std.testing;
    const ok = check_source(testing.allocator,
        \\scene Lodge: "The Keeper's Lodge"
        \\cast: Hero
        \\marks: Door
        \\scene "Hall at Dawn": "The Hall"
        \\  marks: Dais
        \\on enter Hall at Dawn:
        \\  say Hero: "Up early."
        \\on leave "Hall at Dawn":
        \\  say Hero: "Off again."
        \\on enter place:
        \\  if not Visited(place):
        \\    say Hero: "New to me."
    );
    try testing.expect(ok.is_valid);
    const twice = check_source(testing.allocator, "scene Lodge: \"One\"\n  marks: Door\nname Lodge: \"Two\"\n");
    try testing.expect(!twice.is_valid);
    try testing.expectEqual(@as(u32, 3), twice.diagnostic().?.line);
}

test "D-215: a room block's start lines and speed lines place and pace the cast, and their mistakes are named" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compile_source(testing.allocator, &world, &spatial,
        \\scene Inn:
        \\  cast: Tamsin, Rook
        \\  marks: Room4, Room7
        \\scene Yard:
        \\  cast: Bramble
        \\  marks: Path, DogBed
        \\room Inn:
        \\  mark Room4 at 69 94
        \\  mark Room7 at 141 94
        \\  start Rook at Room7
        \\room Yard:
        \\  mark Path at 69 94
        \\  mark DogBed at 222 94
        \\  start Bramble at DogBed
        \\speed Rook 11
        \\speed Bramble 2
    );
    defer compiled.deinit();
    const inn = world.lookup_entity("Inn").?;
    const yard = world.lookup_entity("Yard").?;
    const want = [_]struct { who: []const u8, room: @import("world.zig").EntityId, mark: []const u8 }{
        .{ .who = "Tamsin", .room = inn, .mark = "Room4" },
        .{ .who = "Rook", .room = inn, .mark = "Room7" },
        .{ .who = "Bramble", .room = yard, .mark = "DogBed" },
    };
    for (want) |w| {
        const actor = world.lookup_entity(w.who).?;
        const place = for (compiled.cast.items) |c| {
            if (c.actor == actor) break c;
        } else return error.TestUnexpectedResult;
        try testing.expectEqual(spatial.graph.find_waypoint_in_room(w.room, w.mark).?, place.mark);
    }
    try testing.expectEqual(@as(usize, 2), compiled.speeds.items.len);
    try testing.expectEqual(@as(u32, 2), compiled.speeds.items[1].speed);

    const room = "scene Inn:\n  cast: Tamsin, Rook\n  marks: Room4, Room7\nroom Inn:\n  mark Room4 at 69 94\n  mark Room7 at 141 94\n";
    const cases = [_]struct { tail: []const u8, line: u32 }{
        .{ .tail = "  start Bramble at Room7\n", .line = 7 },
        .{ .tail = "  start Rook at Hall\n", .line = 7 },
        .{ .tail = "  start Rook at Room7\n  start Rook at Room4\n", .line = 8 },
        .{ .tail = "speed Rook 0\n", .line = 7 },
        .{ .tail = "speed Rook 101\n", .line = 7 },
        .{ .tail = "speed Ghost 5\n", .line = 7 },
        .{ .tail = "speed Rook 5\nspeed Rook 6\n", .line = 8 },
    };
    for (cases) |case| {
        const script = try std.mem.concat(testing.allocator, u8, &.{ room, case.tail });
        defer testing.allocator.free(script);
        const res = check_source(testing.allocator, script);
        errdefer std.debug.print("case: {s}\n", .{case.tail});
        try testing.expect(!res.is_valid);
        try testing.expectEqual(case.line, res.diagnostic().?.line);
    }
}

test "P48-09: name and phrase lines set what players read, and their mistakes are named" {
    const testing = std.testing;
    const hint_mod = @import("hint.zig");
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compile_source(testing.allocator, &world, null,
        \\scene PlateArchive:
        \\cast: Ines
        \\props: ExposureSlip
        \\marks: Table
        \\name ExposureSlip: "the slip from the darkroom"
        \\name PlateArchive: "Archive des plaques"
        \\phrase HintRoom: "Cherchez dans {room}."
        \\phrase HintThing: "Il vous faut {thing}."
        \\phrase HintFact: "{subject} doit {relation} {object}."
        \\phrase HintState: "{subject} doit {relation}."
        \\relation Carries(holder, item)
        \\goal RecoverTheSlip:
        \\  need Slip:
        \\    met Carries(Ines, ExposureSlip)
        \\    room PlateArchive
        \\goal Rest:
        \\  need Sit:
        \\    met Seated(Ines)
        \\    room PlateArchive
        \\routine Idle(Ines):
        \\  wait 1 ticks
    );
    defer compiled.deinit();
    const ines = world.lookup_entity("Ines").?;
    try testing.expectEqualStrings("the slip from the darkroom", world.display_text(world.lookup_entity("ExposureSlip").?).?);

    // A replaced table changes every generated hint (P48-09 acceptance).
    var buf: [128]u8 = undefined;
    try testing.expectEqualStrings("Cherchez dans Archive des plaques.", (try hint_mod.query(compiled.goals.items[0..1], &world, ines, .room, &buf)).?.text);
    try testing.expectEqualStrings("Il vous faut the slip from the darkroom.", (try hint_mod.query(compiled.goals.items[0..1], &world, ines, .thing, &buf)).?.text);
    try testing.expectEqualStrings("Ines doit Carries the slip from the darkroom.", (try hint_mod.query(compiled.goals.items[0..1], &world, ines, .relation, &buf)).?.text);
    try testing.expectEqualStrings("Ines doit Seated.", (try hint_mod.query(compiled.goals.items[1..2], &world, ines, .relation, &buf)).?.text);

    const cases = [_]struct { source: []const u8, kind: []const u8, line: u32, column: u32, help: ?[]const u8 = null }{
        .{ .source = "phrase HintRom: \"x\"\n", .kind = "UnexpectedToken", .line = 1, .column = 8, .help = "HintRoom" },
        .{ .source = "phrase HintRoom: \"Look for {thing}.\"\n", .kind = "UnexpectedToken", .line = 1, .column = 18 },
        .{ .source = "phrase NotHere: \"a\"\nphrase NotHere: \"b\"\n", .kind = "UnexpectedToken", .line = 2, .column = 8 },
        .{ .source = "entity Hero\nname Hero: \"A\"\nname Hero: \"B\"\n", .kind = "UnexpectedToken", .line = 3, .column = 6 },
        .{ .source = "entity Hero\nname Heor: \"A\"\n", .kind = "NameForUnknownThing", .line = 2, .column = 6 },
    };
    for (cases) |case| {
        const res = check_source(testing.allocator, case.source);
        try testing.expect(!res.is_valid);
        try testing.expectEqualStrings(case.kind, res.kind());
        try testing.expectEqual(case.line, res.diagnostic().?.line);
        try testing.expectEqual(case.column, res.diagnostic().?.column);
        if (case.help) |help| try testing.expectEqualStrings(help, res.suggestion() orelse "");
    }
    // `name` and `phrase` stay usable as names.
    try testing.expect(check_source(testing.allocator, "entity Name, Phrase\n").is_valid);
}

test "P48-10: a script declaring a relation a later release adopted keeps it, with a warning" {
    const testing = std.testing;
    const later = [_]reserved_mod.AuthorRelation{.{ .name = "Hears", .since = .{ .major = 1, .minor = 1 } }};
    const source =
        \\entity Hero, Bell
        \\relation Hears(who, sound)
        \\remember Hears(Hero, Bell)
    ;
    const res = check_source_against(testing.allocator, source, null, &later);
    try testing.expect(res.is_valid);
    try testing.expectEqual(@as(usize, 1), res.warning_count);
    try testing.expectEqual(@as(u32, 2), res.warnings[0].line);
    try testing.expectEqual(@as(u32, 10), res.warnings[0].column);
    try testing.expectEqualStrings("BeSpoke 1.1 also uses 'Hears'; this game keeps its own, and the engine's 'Hears' is off for it", res.warnings[0].message());
    // Against the real table nothing is newer than 1.0, so the same script is quiet.
    try testing.expectEqual(@as(usize, 0), check_source(testing.allocator, source).warning_count);

    // The claim is recorded, so a later feature can ask before it uses the name.
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = @import("spatial.zig").SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var lex = Lexer.init(testing.allocator, source);
    defer lex.deinit();
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    var parse = try Parser.init(arena.allocator(), &lex);
    const ast = try parse.parse_program();
    var cg = Codegen.init(testing.allocator, &world, &spatial);
    cg.engine_relations = &later;
    var compiled = try cg.compile(&ast);
    defer compiled.deinit();
    defer {
        for (cg.warnings.items) |w| testing.allocator.free(w.message);
        cg.warnings.deinit(testing.allocator);
    }
    try testing.expect(!reserved_mod.engine_may_use(&world, "Hears"));
    try testing.expect(reserved_mod.engine_may_use(&world, "Knows"));
}

test "P48-10: engine bookkeeping cannot be named in a script, and a plain name is the script's own" {
    const testing = std.testing;
    try testing.expect(!check_source(testing.allocator, "entity Hero\nremember #DialogueOpen(Hero)\n").is_valid);
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compile_source(testing.allocator, &world, null, "entity Hero\nremember DialogueOpen(Hero)\n");
    defer compiled.deinit();
    try testing.expect(world.lookup_relation("DialogueOpen") != null);
    try testing.expect(world.lookup_relation("#DialogueOpen") == null);
}

test "P48-11: looks and parts compile, and their mistakes are named" {
    const testing = std.testing;
    const base =
        \\scene Shop:
        \\cast: Clerk
        \\props: Bell
        \\marks: Till
        \\palette:
        \\  "." transparent
        \\  "r" 200 40 40
        \\image BellSheet frames 2x2:
        \\  "r.r."
        \\  "rr.r"
        \\
    ;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compile_source(testing.allocator, &world, null, base ++
        \\look BellQuiet: BellSheet
        \\  idle: 0
        \\look BellRinging: BellSheet
        \\  idle: 0 for 4, 1 for 4
        \\sprite Bell: BellQuiet
        \\sprite Clapper: BellSheet
        \\part Clapper of Bell at 0 -2
        \\remember Looks(Bell, BellRinging)
    );
    defer compiled.deinit();
    const a = compiled.art;
    try testing.expectEqual(@as(usize, 2), a.looks.len);
    try testing.expectEqual(@as(u16, 1), a.look_named("BellRinging").?.frame_at(.idle, 5));
    try testing.expectEqual(@as(i16, -2), a.part_for(world.lookup_entity("Clapper").?).?.dy);
    try testing.expectEqual(world.lookup_entity("Bell").?, a.part_for(world.lookup_entity("Clapper").?).?.host);
    try testing.expectEqual(world_mod.RelationType.property, world.get_relation_meta(world.lookup_relation("Looks").?).?.rel_type);

    const cases = [_]struct { tail: []const u8, kind: []const u8, line: u32, column: u32, help: ?[]const u8 = null }{
        .{ .tail = "look BellQuiet: BellSheet\nremember Looks(Bell, BellQiet)\n", .kind = "UnknownLook", .line = 12, .column = 22, .help = "BellQuiet" },
        .{ .tail = "look BellSheet: BellSheet\n", .kind = "UnexpectedToken", .line = 11, .column = 6 },
        .{ .tail = "look BellQuiet: BellSheet\nsprite Bell: BellQuiet\n  idle: 1\n", .kind = "UnexpectedToken", .line = 13, .column = 9 },
        .{ .tail = "part Clapper of Nobody at 0 0\n", .kind = "UnexpectedToken", .line = 11, .column = 6 },
        .{ .tail = "part Bell of Bell at 0 0\n", .kind = "UnexpectedToken", .line = 11, .column = 6 },
    };
    for (cases) |case| {
        var buf: [512]u8 = undefined;
        const source = try std.fmt.bufPrint(&buf, "{s}{s}", .{ base, case.tail });
        const res = check_source(testing.allocator, source);
        try testing.expect(!res.is_valid);
        try testing.expectEqualStrings(case.kind, res.kind());
        try testing.expectEqual(case.line, res.diagnostic().?.line);
        try testing.expectEqual(case.column, res.diagnostic().?.column);
        if (case.help) |help| try testing.expectEqualStrings(help, res.suggestion() orelse "");
    }
}

const ART_BASE =
    \\scene Shop:
    \\cast: Clerk
    \\props: Bell
    \\marks: Till
    \\
    \\palette:
    \\  "." transparent
    \\  "r" 200 40 40
    \\  "y" 240 220 60
    \\
    \\image BellSheet frames 2x2:
    \\  "r.yy"
    \\  "rr.y"
    \\
;

test "P46-03: art declarations compile into the program with their bindings" {
    const testing = std.testing;
    const script = ART_BASE ++
        \\sprite Bell: BellSheet
        \\  idle: 0 for 30, 1
        \\sprite Clerk: BellSheet
        \\  walk left: 1 for 4
        \\image sprite:
        \\  "ry"
    ;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compile_source(testing.allocator, &world, null, script);
    defer compiled.deinit();
    const art = compiled.art;
    const sheet = art.find("BellSheet").?;
    try testing.expectEqual(@as(u32, 2), sheet.frame_count());
    // Codes become the palette's colours; the transparent code is no colour at all (D-166).
    const palette = [_]image_mod.Colour{ .{ .r = 0, .g = 0, .b = 0 }, .{ .r = 200, .g = 40, .b = 40 }, .{ .r = 240, .g = 220, .b = 60 } };
    try testing.expectEqualSlices(image_mod.Pixel, &comptime image_mod.from_indices(&palette, &.{ 1, 0, 2, 2, 1, 1, 0, 2 }), sheet.pixels);
    // An image may be named with an art word: the words are matched by position, not reserved.
    try testing.expectEqual(@as(u16, 2), art.find("sprite").?.width);
    const bell = art.sprite_for(world.lookup_entity("Bell").?).?;
    try testing.expectEqual(@as(u16, 0), bell.frame_at(.idle, 29));
    // A step with no `for` shows six display frames (D-152's ten a second).
    try testing.expectEqual(@as(u16, 1), bell.frame_at(.idle, 35));
    try testing.expectEqual(@as(u16, 0), bell.frame_at(.idle, 36));
    const clerk = art.sprite_for(world.lookup_entity("Clerk").?).?;
    try testing.expectEqual(@as(u16, 1), clerk.frame_at(.walk_left, 0));
    try testing.expectEqual(@as(u16, 0), clerk.frame_at(.walk_right, 0));

    // The art words stay usable where lowercase words go (D-161): as variables and as state
    // words.
    const names = check_source(testing.allocator,
        \\relation Lit(thing)
        \\entity Lamp, Hero
        \\on cue Shows(Hero, image):
        \\  remember Lit(image)
        \\on cue Hides(Hero, sprite) where Lit(sprite):
        \\  forget Lit(sprite)
        \\Lamp is palette
    );
    try testing.expect(names.is_valid);
}

test "P46-03: art mistakes are reported on their own line" {
    const testing = std.testing;
    const Case = struct { source: []const u8, message: []const u8, line: u32, hint: ?[]const u8 = null };
    const cases = [_]Case{
        .{ .source = ART_BASE ++ "sprite Bell: BelSheet", .message = "sprite 'Bell' names image 'BelSheet', which is not declared", .line = 14, .hint = "BellSheet" },
        .{ .source = ART_BASE ++ "sprite Bell: BellSheet\n  idle: 0, 2", .message = "image 'BellSheet' has 2 frame(s), numbered from 0; frame 2 does not exist", .line = 15 },
        .{ .source = ART_BASE ++ "sprite Bel: BellSheet", .message = "sprite 'Bel' is for a person or prop no scene declares in 'cast:' or 'props:', and no 'part' line names it", .line = 14, .hint = "Bell" },
        .{ .source = ART_BASE ++ "sprite Bell: BellSheet\n  idle: 0 for 0", .message = "sprite 'Bell' shows a frame for 0 display frames; use 1 to 600", .line = 15 },
        .{ .source = ART_BASE ++ "sprite Bell: BellSheet\n  walk sideways: 0", .message = "sprite 'Bell' walks up, down, left, right, up-left, up-right, down-left, or down-right, not 'sideways'", .line = 15 },
        .{ .source = ART_BASE ++ "sprite Bell: BellSheet\n  idle: 0\n  idle: 1", .message = "sprite 'Bell' declares the 'idle' animation twice", .line = 16 },
        // Direction loops and mirrors (P60-04, D-281).
        .{ .source = ART_BASE ++ "sprite Bell: BellSheet\n  stand sideways: 0", .message = "sprite 'Bell' stands up, down, left, right, up-left, up-right, down-left, or down-right, not 'sideways'", .line = 15 },
        .{ .source = ART_BASE ++ "sprite Bell: BellSheet\n  walk left: mirror walk left", .message = "sprite 'Bell' mirrors 'walk left' onto itself; name another loop", .line = 15 },
        .{ .source = ART_BASE ++ "sprite Bell: BellSheet\n  walk left: mirror walk right", .message = "sprite 'Bell' mirrors 'walk right', which has no frames of its own in this block", .line = 15 },
        .{ .source = ART_BASE ++ "sprite Bell: BellSheet\n  walk right: 0\n  walk left: mirror walk right\n  walk left: 1", .message = "sprite 'Bell' declares the 'walk left' animation twice", .line = 17 },
        .{ .source = ART_BASE ++ "sprite Bell: BellSheet\n  hover: 0", .message = "sprite 'Bell' has animations 'idle', 'walk <direction>', 'stand <direction>', and 'talk', not 'hover'", .line = 15 },
        .{ .source = ART_BASE ++ "image Odd:\n  \"rq\"", .message = "image 'Odd' row 1 uses code \"q\", which the palette does not declare", .line = 15 },
        .{ .source = ART_BASE ++ "image Odd:\n  \"ry\"\n  \"r\"", .message = "image 'Odd' row 2 is 1 characters wide; its first row is 2", .line = 16 },
        .{ .source = ART_BASE ++ "image Odd frames 3x2:\n  \"ryry\"\n  \"ryry\"", .message = "image 'Odd' is 4x2, which frames of 3x2 do not tile", .line = 14 },
        .{ .source = ART_BASE ++ "image BellSheet:\n  \"r\"", .message = "image 'BellSheet' is declared twice", .line = 14 },
        .{ .source = "scene Shop:\nbackdrop: Wall\n" ++ ART_BASE[12..] ++ "image Wall:\n  \"r\"", .message = "backdrop 'Wall' of scene 'Shop' is 1x1; a backdrop is one frame 180 high and 320 to 1280 wide (D-152, D-308)", .line = 2 },
        .{ .source = "scene Shop:\nbackdrop: Wal\nimage Wall:\n  \"r\"\npalette:\n  \".\" transparent\n  \"r\" 1 2 3", .message = "scene 'Shop' names image 'Wal', which is not declared", .line = 2, .hint = "Wall" },
        .{ .source = "backdrop: Wall", .message = "a backdrop belongs to a scene; put it under a 'scene:' line", .line = 1 },
        .{ .source = "image Lone:\n  \"r\"", .message = "image 'Lone' needs a 'palette:' declaration for its codes", .line = 1 },
        .{ .source = "palette:\n  \"r\" 1 2 3", .message = "the palette's first line is its transparent code, such as '\".\" transparent'; index 0 is never drawn", .line = 2 },
        .{ .source = "palette:\n  \".\" transparent\n  \"rr\" 1 2 3", .message = "palette code \"rr\" is 2 characters wide, but the first code is 1; every code is the same width", .line = 3 },
        .{ .source = "palette:\n  \".\" transparent\n  \"r\" 1 2 300", .message = "palette code \"r\" has a colour value of 300; each of red, green, and blue is 0 to 255", .line = 3 },
        .{ .source = "palette:\n  \".\" transparent\npalette:\n  \".\" transparent", .message = "the palette is declared twice; a game has one palette (D-152)", .line = 3 },
        .{ .source = ART_BASE ++ "area Bel: 0 0 4 4", .message = "area 'Bel' is for a prop no scene declares in 'props:'", .line = 14, .hint = "Bell" },
        .{ .source = ART_BASE ++ "area Bell: 1260 0 30 4", .message = "area 'Bell' is 30x4 at (1260, 0); an area is at least 1x1 and inside the widest room, 1280x180 (D-308)", .line = 14 },
    };
    for (cases) |case| {
        const result = check_source(testing.allocator, case.source);
        errdefer std.debug.print("art diagnostic source:\n{s}\ngot: {d}: {s}\n", .{ case.source, result.line, result.message() });
        try testing.expect(!result.is_valid);
        try testing.expectEqualStrings(case.message, result.message());
        try testing.expectEqual(case.line, result.line);
        if (case.hint) |hint| try testing.expectEqualStrings(hint, result.suggestion() orelse "");
    }
}

test "P48-13: limits raise a ceiling up to its cap, hints may have six tiers, and tuning lines compile" {
    const testing = std.testing;
    const goal =
        \\entity Ines, Slip, Archive
        \\relation Carries(holder, item)
        \\goal Recover:
        \\  need Take:
        \\    met Carries(Ines, Slip)
        \\    room Archive
        \\    hint 4 "Look under the press."
        \\    hint 5 "The drawer sticks."
        \\    hint 6 "Pull hard."
        \\
    ;
    // A limit may follow what it limits.
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compile_source(testing.allocator, &world, null, goal ++ "limit hints 6\n");
    defer compiled.deinit();
    const need = compiled.goals.items[0].goal.needs[0];
    try testing.expectEqual(@as(usize, 6), @import("hint.zig").tier_count(need));

    const cases = [_]struct { source: []const u8, line: u32, column: u32, message: []const u8 }{
        // Without the limit, the first tier past 3 is named, with the limit the script needs.
        .{ .source = goal, .line = 7, .column = 10, .message = "4 hint tiers in one need is past the limit of 3; add 'limit hints 6' to raise it, up to 24 (D-183)" },
        .{ .source = "limit hints 25\n" ++ goal, .line = 1, .column = 13, .message = "'limit hints' is 25; it may raise the default of 3 hint tiers in one need up to 24" },
        .{ .source = "limit hints 2\n" ++ goal, .line = 1, .column = 13, .message = "'limit hints' is 2; it may raise the default of 3 hint tiers in one need up to 24" },
        .{ .source = "limit leans 4\n", .line = 1, .column = 7, .message = "there is no limit on 'leans'; a script may raise goals, needs, decisions, options, dilemmas, axes, spells, words, hints, or commands" },
        .{ .source = "limit hints 6\nlimit hints 7\n", .line = 2, .column = 1, .message = "'limit hints' is declared twice" },
    };
    for (cases) |case| {
        const res = check_source(testing.allocator, case.source);
        try testing.expect(!res.is_valid);
        try testing.expectEqualStrings(case.message, res.message());
        try testing.expectEqual(case.line, res.diagnostic().?.line);
        try testing.expectEqual(case.column, res.diagnostic().?.column);
    }

    // A count ceiling: the 65th axis is past the default of 64 until `limit axes 65`.
    var axes = std.array_list.Managed(u8).init(testing.allocator);
    defer axes.deinit();
    for (0..65) |i| try axes.print("axis Virtue{d} between Fault{d} and Excess{d}\n", .{ i, i, i });
    const over = check_source(testing.allocator, axes.items);
    try testing.expectEqualStrings("65 axes is past the limit of 64; add 'limit axes 65' to raise it, up to 512 (D-183)", over.message());
    try testing.expectEqual(@as(u32, 65), over.diagnostic().?.line);
    try axes.appendSlice("limit axes 65\n");
    try testing.expect(check_source(testing.allocator, axes.items).is_valid);

    // An axis's drift step and a dilemma's tiers and drift cap reach the program.
    const tuned =
        \\entity Valerius, Thief
        \\relation Accused(who)
        \\axis Justice between Cruelty and Leniency
        \\axis Mercy between Vengeance and "Condoning Harm"
        \\  drift step 4
        \\dilemma StolenBread:
        \\  actor Valerius
        \\  fires Judged
        \\  requires Accused(Thief)
        \\  weighs Justice against Mercy
        \\  tiers 8 and 4
        \\  drift cap 3
        \\  drifts 2 toward Mercy when Accused(Thief)
        \\  strong Justice: "The law is the law." -> Hang
        \\  moderate Justice: "A night in the cells." -> Jail
        \\  neutral: "Show me why." -> Wait
        \\  moderate Mercy: "Pay for the loaf." -> Fine
        \\  strong Mercy: "Go." -> Pardon
        \\
    ;
    var world2 = try World.init(testing.allocator, 1024 * 1024);
    defer world2.deinit();
    var program = try compile_source(testing.allocator, &world2, null, tuned);
    defer program.deinit();
    try testing.expectEqual(@as(u8, 5), program.axes.items[0].drift_step);
    try testing.expectEqual(@as(u8, 4), program.axes.items[1].drift_step);
    const d = program.dilemmas.items[0].dilemma;
    try testing.expectEqual(@as(u8, 8), d.strong_at);
    try testing.expectEqual(@as(u8, 4), d.moderate_at);
    try testing.expectEqual(@as(u8, 3), d.drift_cap);
    try testing.expectEqual(@as(u8, 4), d.drifts[0].step);
}

test "D-199: a room block places marks and props in art pixels, and its walkways replace the chain" {
    const testing = std.testing;
    const src =
        \\scene Yard:
        \\  cast: Hero
        \\  props: Bucket
        \\  marks: Gate, Well, Shed
        \\
        \\scene Hall:
        \\  marks: Door, Hearth
        \\
        \\room Yard:
        \\  mark Gate at 40 120
        \\  mark Well at 200 132
        \\  mark Shed at 120 60
        \\  prop Bucket at 214 128
        \\  walkway Gate to Well
        \\  exit Well to Hall at Door
        \\
        \\room Hall:
        \\  mark Door at 30 140
        \\  mark Hearth at 250 140
        \\
        \\routine Stroll(Hero):
        \\  walk Hero to Well
        \\
    ;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compile_source(testing.allocator, &world, &spatial, src);
    defer compiled.deinit();
    const yard = world.lookup_entity("Yard").?;
    const hall = world.lookup_entity("Hall").?;
    const gate = spatial.graph.find_waypoint_in_room(yard, "Gate").?;
    const well = spatial.graph.find_waypoint_in_room(yard, "Well").?;
    const shed = spatial.graph.find_waypoint_in_room(yard, "Shed").?;
    try testing.expectEqual(spatial_mod.art_to_world(40, 120), spatial.graph.get_waypoint(gate).?.pos);
    try testing.expectEqual(spatial_mod.art_to_world(120, 60), spatial.graph.get_waypoint(shed).?.pos);
    // Only the declared walkway joins the yard's marks: Gate and Well, both ways; Shed stands
    // apart. The hall declares none, so its marks keep the default chain.
    var joined: [3]bool = @splat(false);
    for (spatial.graph.edges.items) |e| {
        if (spatial.graph.get_waypoint(e.from).?.room != yard) continue;
        if (e.from == gate and e.to == well) joined[0] = true;
        if (e.from == well and e.to == gate) joined[1] = true;
        if (e.from == shed or e.to == shed) joined[2] = true;
    }
    try testing.expect(joined[0] and joined[1] and !joined[2]);
    const door = spatial.graph.find_waypoint_in_room(hall, "Door").?;
    const hearth = spatial.graph.find_waypoint_in_room(hall, "Hearth").?;
    var chained = false;
    for (spatial.graph.edges.items) |e| if (e.from == door and e.to == hearth) {
        chained = true;
    };
    try testing.expect(chained);
    // The prop's hotspot stands where the block puts it, and the exit is the program's.
    const bucket = world.lookup_entity("Bucket").?;
    var found = false;
    for (spatial.hotspots.items) |hs| if (hs.entity == bucket) {
        try testing.expectEqual(spatial_mod.art_to_world(214, 128), hs.pos);
        found = true;
    };
    try testing.expect(found);
    try testing.expectEqual(@as(usize, 1), compiled.exits.items.len);
    try testing.expectEqualStrings("Well", compiled.exits.items[0].mark);
    try testing.expectEqualStrings("Hall", compiled.exits.items[0].to_scene);
    try testing.expectEqualStrings("Door", compiled.exits.items[0].to_mark);
}

test "D-199: room block refusals name the line and the missing thing" {
    const testing = std.testing;
    const head = "scene Yard:\n  marks: Gate, Well\n\nscene Hall:\n  marks: Door\n\n";
    const Case = struct { body: []const u8, line: u32, says: []const u8 };
    const cases = [_]Case{
        .{ .body = "room Yard:\n  mark Gate at 1 1\n", .line = 7, .says = "does not place mark 'Well'" },
        .{ .body = "room Yard:\n  mark Gate at 1 1\n  mark Well at 2 2\n  mark Pond at 3 3\n", .line = 10, .says = "does not list" },
        .{ .body = "room Yard:\n  mark Gate at 320 1\n  mark Well at 2 2\n", .line = 8, .says = "outside room 'Yard', which is 320 wide" },
        .{ .body = "room Yard:\n  mark Gate at 1 1\n  mark Well at 2 2\n  exit Gate to Cellar at Door\n", .line = 10, .says = "not a scene" },
        .{ .body = "room Yard:\n  mark Gate at 1 1\n  mark Well at 2 2\n  exit Gate to Hall at Hearth\n", .line = 10, .says = "not a mark of scene 'Hall'" },
        .{ .body = "room Yard:\n  mark Gate at 1 1\n  mark Well at 2 2\n  walkway Gate to Door\n", .line = 10, .says = "not a mark of scene 'Yard'" },
        .{ .body = "room Cellar:\n  mark Gate at 1 1\n", .line = 7, .says = "names no scene" },
        .{ .body = "room Hall:\n  mark Door at 1 1\n\nroom Hall:\n  mark Door at 2 2\n", .line = 10, .says = "two room blocks" },
        .{ .body = "room Yard:\n  mark Gate 1 1\n  mark Well at 2 2\n", .line = 8, .says = "expects 'at <x> <y>'" },
    };
    for (cases) |c| {
        var buf: [512]u8 = undefined;
        const src = try std.fmt.bufPrint(&buf, "{s}{s}", .{ head, c.body });
        const res = check_source(testing.allocator, src);
        if (res.is_valid or res.line != c.line or std.mem.indexOf(u8, res.message(), c.says) == null) {
            std.debug.print("case {s}: valid={} line={d} message={s}\n", .{ c.body, res.is_valid, res.line, res.message() });
            return error.TestUnexpectedResult;
        }
    }
}

test "D-206: a dialogue run by talk compiles to exactly the code of the same lines written inline" {
    const testing = std.testing;
    const head = "scene Quay:\n  cast: Hero, Guide\n\nrelation Paid(who)\n\n";
    const with_dialogue = head ++
        \\dialogue AskGuide:
        \\  speaker Guide
        \\  say "Well, traveller?"
        \\  choice "Pay the toll." if not Paid(Hero):
        \\    remember Paid(Hero)
        \\    say "Thank you kindly."
        \\  choice "Goodbye.":
        \\    say Hero: "Farewell."
        \\
        \\routine Greet(Hero):
        \\  wait 1 ticks
        \\  talk AskGuide
        \\
    ;
    const inline_lines = head ++
        \\routine Greet(Hero):
        \\  wait 1 ticks
        \\  say Guide: "Well, traveller?"
        \\  choice "Pay the toll." if not Paid(Hero):
        \\    remember Paid(Hero)
        \\    say Guide: "Thank you kindly."
        \\  choice "Goodbye.":
        \\    say Hero: "Farewell."
        \\
    ;
    var w1 = try World.init(testing.allocator, 1024 * 1024);
    defer w1.deinit();
    var c1 = try compile_source(testing.allocator, &w1, null, with_dialogue);
    defer c1.deinit();
    var w2 = try World.init(testing.allocator, 1024 * 1024);
    defer w2.deinit();
    var c2 = try compile_source(testing.allocator, &w2, null, inline_lines);
    defer c2.deinit();
    try testing.expectEqualSlices(u8, c2.chunk.code.items, c1.chunk.code.items);
    try testing.expectEqual(c2.fingerprint, c1.fingerprint);
}

test "D-206: the dialogue map lists a dialogue block, then the handler that talks it" {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const src =
        \\scene Quay:
        \\  cast: Hero, Guide
        \\
        \\dialogue AskGuide:
        \\  speaker Guide
        \\  say "Well?"
        \\  choice "Goodbye.":
        \\    say "Bye."
        \\
        \\on cue TalksTo(Hero, Guide):
        \\  talk AskGuide
        \\
    ;
    const conv = try dialogue_sources(arena.allocator(), src, null);
    try testing.expectEqual(@as(usize, 2), conv.len);
    try testing.expectEqualStrings("dialogue AskGuide", conv[0].title);
    try testing.expectEqual(@as(u32, 4), conv[0].at.line);
    try testing.expectEqualStrings("Guide", conv[0].nodes[0].speaker);
    try testing.expectEqual(@as(u32, 7), conv[0].nodes[1].line);
    // The handler shows the same lines, at the dialogue's own line numbers.
    try testing.expectEqualStrings("on cue TalksTo(Hero, Guide)", conv[1].title);
    try testing.expectEqual(@as(u32, 7), conv[1].nodes[1].line);
}

test "D-206: dialogue refusals name the line" {
    const testing = std.testing;
    const head = "scene Quay:\n  cast: Hero, Guide\n\n";
    const Case = struct { body: []const u8, line: u32, says: []const u8 };
    const cases = [_]Case{
        .{ .body = "routine Greet(Hero):\n  talk Nowhere\n", .line = 5, .says = "no dialogue 'Nowhere'" },
        .{ .body = "dialogue A:\n  speaker Guide\n  talk B\n\ndialogue B:\n  speaker Guide\n  talk A\n\nroutine Greet(Hero):\n  talk A\n", .line = 10, .says = "talks round to itself" },
        .{ .body = "dialogue A:\n  say \"Hello.\"\n", .line = 5, .says = "has no 'speaker' line" },
        .{ .body = "dialogue A:\n  speaker Guide\n  walk Hero to Quay\n", .line = 6, .says = "belongs in a handler or routine" },
        .{ .body = "dialogue A:\n  speaker Guide\n  say \"Hi.\"\n\ndialogue A:\n  speaker Guide\n  say \"Hi.\"\n", .line = 8, .says = "declared twice" },
    };
    for (cases) |c| {
        var buf: [512]u8 = undefined;
        const src = try std.fmt.bufPrint(&buf, "{s}{s}", .{ head, c.body });
        const res = check_source(testing.allocator, src);
        if (res.is_valid or res.line != c.line or std.mem.indexOf(u8, res.message(), c.says) == null) {
            std.debug.print("case {s}: valid={} line={d} message={s}\n", .{ c.body, res.is_valid, res.line, res.message() });
            return error.TestUnexpectedResult;
        }
    }
}

test "D-205: writer_sources lists every remember line and the declarations that write facts" {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const src =
        \\scene Quay:
        \\  cast: Hero, Guide
        \\
        \\relation Paid(who)
        \\remember Paid(Guide)
        \\
        \\on cue TalksTo(Hero, Guide):
        \\  choice "Pay.":
        \\    remember Paid(Hero)
        \\
        \\routine Idle(who):
        \\  remember Paid(who)
        \\
    ;
    const w = try writer_sources(arena.allocator(), src, null);
    try testing.expectEqual(@as(usize, 3), w.remembers.len);
    try testing.expectEqual(@as(u32, 5), w.remembers[0].at.line);
    // Top level, then routines, then handlers.
    try testing.expectEqual(@as(u32, 12), w.remembers[1].at.line);
    try testing.expectEqualStrings("who", w.remembers[1].args[0]);
    try testing.expectEqual(@as(u32, 9), w.remembers[2].at.line);
    try testing.expectEqualStrings("Hero", w.remembers[2].args[0]);
}

test "D-204: dialogue_sources gives each conversation's tree with guards, lines, and never-holding marks" {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const src =
        \\scene Quay:
        \\  cast: Hero, Guide
        \\
        \\relation Carries(who, thing)
        \\relation Paid(who)
        \\
        \\on cue TalksTo(Hero, Guide):
        \\  say Guide: "Well?"
        \\  choice "Pay the toll." if not Paid(Hero):
        \\    remember Paid(Hero)
        \\    say Guide: "Thank you."
        \\    choice "Ask the way.":
        \\      say Guide: "North."
        \\  choice "Show the sigil." if Carries(Hero, Guide):
        \\    say Guide: "Pass."
        \\
        \\routine Idle(Hero):
        \\  wait 1 ticks
        \\
    ;
    const conv = try dialogue_sources(arena.allocator(), src, null);
    try testing.expectEqual(@as(usize, 1), conv.len);
    try testing.expectEqualStrings("on cue TalksTo(Hero, Guide)", conv[0].title);
    const n = conv[0].nodes;
    try testing.expectEqual(@as(usize, 7), n.len);
    try testing.expect(!n[0].choice and n[0].line == 8);
    try testing.expectEqualStrings("not Paid(Hero)", n[1].guard);
    try testing.expectEqual(@as(u8, 0), n[1].never);
    try testing.expectEqual(@as(u16, 1), n[3].depth);
    try testing.expectEqualStrings("Ask the way.", n[3].text);
    try testing.expectEqual(@as(u16, 2), n[4].depth);
    try testing.expectEqual(@as(u8, 1), n[5].never);
    try testing.expectEqual(@as(u32, 14), n[5].line);
}

test "P70-04 / D-323: dialogue_sources preserves mid-dialogue staging lines and source lines" {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const src =
        \\scene Quay:
        \\  cast: Hero, Guide
        \\
        \\dialogue Staged:
        \\  speaker Guide
        \\  say "Watch."
        \\  animate(Guide, Nod)
        \\  shake screen for 3 ticks strength 4
        \\  fire Chime(Guide)
        \\  act Greets(Hero, Guide)
        \\  wait 2 ticks
        \\  choice "Continue":
        \\    wait 1 ticks
        \\    say "Done."
        \\
    ;
    const conv = try dialogue_sources(arena.allocator(), src, null);
    try testing.expectEqual(@as(usize, 1), conv.len);
    const n = conv[0].nodes;
    try testing.expectEqual(@as(usize, 9), n.len);
    try testing.expect(!n[0].stage and n[0].line == 6);
    try testing.expect(n[1].stage and std.mem.eql(u8, n[1].text, "animate(Guide, Nod)") and n[1].line == 7);
    try testing.expect(n[2].stage and std.mem.eql(u8, n[2].text, "shake screen for 3 ticks strength 4") and n[2].line == 8);
    try testing.expect(n[3].stage and std.mem.eql(u8, n[3].text, "fire Chime(Guide)") and n[3].line == 9);
    try testing.expect(n[4].stage and std.mem.eql(u8, n[4].text, "act Greets(Hero, Guide)") and n[4].line == 10);
    try testing.expect(n[5].stage and std.mem.eql(u8, n[5].text, "wait 2 ticks") and n[5].line == 11);
    try testing.expect(n[6].choice and n[6].depth == 0 and n[6].line == 12);
    try testing.expect(n[7].stage and n[7].depth == 1 and std.mem.eql(u8, n[7].text, "wait 1 ticks") and n[7].line == 13);
    try testing.expect(!n[8].stage and n[8].depth == 1 and n[8].line == 14);
}

test "D-204: a choice whose guard nothing remembers warns, at the choice, and a remembered one does not" {
    const testing = std.testing;
    const head =
        \\scene Quay:
        \\  cast: Hero, Guide
        \\
        \\relation Carries(who, thing)
        \\relation Sigil(thing)
        \\
        \\on cue TalksTo(Hero, Guide):
        \\  choice "Ask about the gate.":
        \\    say Guide: "It opens at dawn."
        \\  choice "Show the sigil." if Carries(Hero, Sigil):
        \\    say Guide: "Then you may pass."
        \\  choice "Beg." if not Carries(Hero, Sigil):
        \\    say Guide: "No."
        \\
    ;
    const res = check_source(testing.allocator, head);
    try testing.expect(res.is_valid);
    try testing.expectEqual(@as(usize, 2), res.warning_count);
    try testing.expectEqual(@as(u32, 10), res.warnings[0].line);
    try testing.expect(std.mem.indexOf(u8, res.warnings[0].message(), "never offered") != null);
    try testing.expect(std.mem.indexOf(u8, res.warnings[1].message(), "always offered") != null);
    // Once something remembers the relation, neither choice warns.
    const fixed = head ++ "routine Find(Hero):\n  remember Carries(Hero, Sigil)\n";
    const ok = check_source(testing.allocator, fixed);
    try testing.expectEqual(@as(usize, 0), ok.warning_count);
}

test "D-335: compound choice guards warn only when an 'and' requires what nothing remembers" {
    const testing = std.testing;
    const src =
        \\scene Quay:
        \\  cast: Hero, Guide
        \\
        \\relation Carries(who, thing)
        \\relation Sigil(thing)
        \\relation Lit(thing)
        \\
        \\on cue TalksTo(Hero, Guide):
        \\  remember Lit(Guide)
        \\  choice "Both." if Carries(Hero, Sigil) and Lit(Guide):
        \\    say Guide: "a"
        \\  choice "Either." if Carries(Hero, Sigil) or Lit(Guide):
        \\    say Guide: "b"
        \\  choice "Unless." if not Carries(Hero, Sigil) and Lit(Guide):
        \\    say Guide: "c"
        \\
    ;
    // Only "Both." can never be offered; the `or` and the negated part decide nothing alone.
    const res = check_source(testing.allocator, src);
    try testing.expect(res.is_valid);
    try testing.expectEqual(@as(usize, 1), res.warning_count);
    try testing.expectEqual(@as(u32, 10), res.warnings[0].line);
    try testing.expect(std.mem.indexOf(u8, res.warnings[0].message(), "never offered") != null);

    // The dialogue map shows a compound guard as the script writes it, parentheses included.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const grouped =
        \\scene Quay:
        \\  cast: Hero, Guide
        \\relation Lit(thing)
        \\on cue TalksTo(Hero, Guide):
        \\  choice "Go." if (Lit(Hero) and Lit(Guide)) or not (Lit(Quay)):
        \\    say Guide: "a"
        \\
    ;
    const conv = try dialogue_sources(arena.allocator(), grouped, null);
    try testing.expectEqualStrings("(Lit(Hero) and Lit(Guide)) or not (Lit(Quay))", conv[0].nodes[0].guard);
}

test "D-335: a wait until whose condition lowers to jumps takes its own opcode" {
    const testing = std.testing;
    const Probe = struct {
        /// The opcode that ends the routine's opening `wait until`: codegen jumps over the
        /// condition block, and the wait follows it.
        fn wait_op(source: []const u8) !bytecode_mod.Opcode {
            var world = try World.init(testing.allocator, 256 * 1024);
            defer world.deinit();
            var spatial = SpatialSystem.init(testing.allocator);
            defer spatial.deinit();
            var compiled = try compile_source(testing.allocator, &world, &spatial, source);
            defer compiled.deinit();
            const code = compiled.chunk.code.items;
            const entry = compiled.routine_entries.get("Watch").?;
            try testing.expectEqual(bytecode_mod.Opcode.jump, bytecode_mod.decode_opcode(code[entry]).?);
            const offset = std.mem.readInt(i16, code[entry + 1 ..][0..2], .little);
            const at: usize = @intCast(@as(isize, @intCast(entry + 3)) + offset);
            return bytecode_mod.decode_opcode(code[at]).?;
        }
    };
    const head = "scene Yard:\ncast: Scout\nmarks: Gate\nrelation Lit(thing)\nroutine Watch(Scout):\n  wait until ";
    try testing.expectEqual(bytecode_mod.Opcode.wait_until, try Probe.wait_op(head ++ "Lit(Gate)\n"));
    try testing.expectEqual(bytecode_mod.Opcode.wait_until, try Probe.wait_op(head ++ "not (Lit(Gate))\n"));
    try testing.expectEqual(bytecode_mod.Opcode.wait_until_jumps, try Probe.wait_op(head ++ "Lit(Gate) or Lit(Scout)\n"));
    try testing.expectEqual(bytecode_mod.Opcode.wait_until_jumps, try Probe.wait_op(head ++ "not (Lit(Gate) and Lit(Scout))\n"));
}

test "D-336: 'if P' then 'if not P' warns only when the first branch can change P" {
    const testing = std.testing;
    const src =
        \\scene Yard:
        \\cast: Hero
        \\props: Match
        \\relation Lit(thing)
        \\relation Seen(thing)
        \\on cue Uses(Hero, Match):
        \\  if Lit(Match):
        \\    forget Lit(Match)
        \\  if not Lit(Match):
        \\    remember Seen(Match)
        \\on cue LooksAt(Hero, Match):
        \\  if Lit(Match):
        \\    remember Seen(Match)
        \\  if not Lit(Match):
        \\    remember Seen(Hero)
        \\on cue Strikes(Hero, Match):
        \\  if not Lit(Match):
        \\    if Seen(Hero):
        \\      remember Lit(Match)
        \\  if Lit(Match):
        \\    remember Seen(Hero)
        \\on cue Drops(Hero, Match):
        \\  if Lit(Match):
        \\    forget Lit(Match)
        \\  else:
        \\    remember Seen(Match)
        \\
    ;
    // The trap (line 9) and its reverse, reached through a nested `if` (line 20), warn at the
    // second `if`; a pair that leaves the fact alone, and an `else:`, do not.
    const res = check_source(testing.allocator, src);
    try testing.expect(res.is_valid);
    try testing.expectEqual(@as(usize, 2), res.warning_count);
    try testing.expectEqual(@as(u32, 9), res.warnings[0].line);
    try testing.expectEqual(@as(u32, 3), res.warnings[0].column);
    try testing.expect(std.mem.indexOf(u8, res.warnings[0].message(), "forgets Lit(Match)") != null);
    try testing.expectEqual(@as(u32, 20), res.warnings[1].line);
    try testing.expect(std.mem.indexOf(u8, res.warnings[1].message(), "remembers Lit(Match)") != null);
}

test "D-339: a name that does nothing warns, with the near name when there is one" {
    const testing = std.testing;
    const src =
        \\scene Yard:
        \\cast: Hero
        \\marks: Gate, Well
        \\entity Lamp
        \\relation Lit(thing)
        \\
        \\on cue Uses(Hero, Lamp):
        \\  remember Lit(Lmap)
        \\  if Lt(Lamp):
        \\    say Haro: "Bright."
        \\  say Narrator: "An off-stage voice is no typo."
        \\on cue Usse(Hero, Lamp):
        \\  say Hero: "Never runs."
        \\on cue Ponders(Hero):
        \\  say Hero: "An engine cue, or one fired from outside, with no near name."
        \\
        \\routine Idle(Hero):
        \\  walk Hero to Nowhere
        \\  walk Hero to Wel
        \\  wait 20 ticks
        \\
    ;
    const res = check_source(testing.allocator, src);
    try testing.expect(res.is_valid);
    const Want = struct { line: u32, column: u32, text: []const u8 };
    const want = [_]Want{
        .{ .line = 9, .column = 6, .text = "nothing in the script or the engine writes 'Lt', so this condition never changes" },
        .{ .line = 18, .column = 16, .text = "no scene has a mark 'Nowhere', so this walk goes to the first mark" },
        .{ .line = 19, .column = 16, .text = "no scene has a mark 'Wel', so this walk goes to the first mark; did you mean 'Well'?" },
        .{ .line = 8, .column = 16, .text = "'Lmap' is declared nowhere and used only here; did you mean 'Lamp'?" },
        .{ .line = 10, .column = 9, .text = "'Haro' is declared nowhere and used only here; did you mean 'Hero'?" },
        .{ .line = 12, .column = 8, .text = "nothing fires 'Usse', so this handler never runs; did you mean 'Uses'?" },
    };
    try testing.expectEqual(want.len, res.warning_count);
    for (want, res.warnings[0..res.warning_count]) |w, got| {
        try testing.expectEqualStrings(w.text, got.message());
        try testing.expectEqual(w.line, got.line);
        try testing.expectEqual(w.column, got.column);
    }
}

test "D-339: a relation the engine writes, or one the script writes anywhere, does not warn" {
    const testing = std.testing;
    const src =
        \\scene Yard:
        \\cast: Hero
        \\marks: Gate
        \\entity Lamp, Box
        \\
        \\on cue Uses(Hero, Lamp):
        \\  if Closed(Box) and Carries(Hero, Lamp) and not Here(Yard):
        \\    say Hero: "Engine relations."
        \\  if 2 of Spark(_):
        \\    say Hero: "Written below."
        \\on cue Uses(Hero, Box):
        \\  remember Spark(Box)
        \\  fire Ponders(Hero)
        \\on cue Ponders(Hero):
        \\  say Hero: "Fired above."
        \\
    ;
    const res = check_source(testing.allocator, src);
    try testing.expect(res.is_valid);
    try testing.expectEqual(@as(usize, 0), res.warning_count);
}

test "D-340: an expiry rule on a fact nothing remembers for a time warns, and narrate parses in a dialogue" {
    const testing = std.testing;
    const src =
        \\scene Yard:
        \\  cast: Hero, Guide
        \\  props: Valve, Lamp
        \\  marks: Gate
        \\
        \\dialogue Chat:
        \\  speaker Guide
        \\  narrate "The guide looks up."
        \\  say "Morning."
        \\
        \\on cue Uses(Hero, Valve):
        \\  remember Tampered(Valve)
        \\  remember Holds(Hero, Valve)
        \\  remember Warm(Lamp) for 5 ticks
        \\
        \\when Valve forgets Tampered:
        \\  narrate "Never."
        \\when Hero forgets Holds:
        \\  narrate "Never either."
        \\when Lamp forgets Warm:
        \\  narrate "The lamp cools."
        \\
        \\routine Greet(Hero):
        \\  talk Chat
        \\
    ;
    const res = check_source(testing.allocator, src);
    try testing.expect(res.is_valid);
    try testing.expectEqual(@as(usize, 2), res.warning_count);
    try testing.expectEqual(@as(u32, 16), res.warnings[0].line);
    try testing.expectEqual(@as(u32, 20), res.warnings[0].column);
    try testing.expectEqualStrings("nothing remembers Tampered(Valve) for a time, so it never expires and this rule never runs; a 'forget' does not run it, and 'when Valve stops Tampered:' does", res.warnings[0].message());
    try testing.expectEqual(@as(u32, 18), res.warnings[1].line);
    try testing.expectEqualStrings("nothing remembers Holds(Hero, _) for a time, so it never expires and this rule never runs; a 'forget' does not run it, so do that work where the fact is forgotten", res.warnings[1].message());
}

test "D-203: dilemma_sources lists dilemmas, decisions, and red lines with their line ranges" {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const src =
        \\scene Court:
        \\  cast: Valerius, Thief
        \\
        \\relation Accused(who)
        \\relation Criminal(who)
        \\relation Chose(decision, option)
        \\axis Justice between Cruelty and Leniency
        \\axis Mercy between Vengeance and "Condoning Harm"
        \\
        \\decision Sentence:
        \\  actor Valerius
        \\  fires Sentenced
        \\  requires Accused(Thief)
        \\  option Execute:
        \\    picks 1 when Criminal(Thief)
        \\  option Pardon:
        \\    picks 1 when Accused(Thief)
        \\
        \\red lines Valerius: Execute
        \\
        \\dilemma StolenBread:
        \\  actor Valerius
        \\  fires Judged
        \\  requires Accused(Thief)
        \\  weighs Justice against Mercy
        \\  tiers 8 and 4
        \\  leans 3 toward Justice when Criminal(Thief)
        \\  strong Justice: "The law is the law." -> Hang
        \\  moderate Justice: "A night in the cells." -> Jail
        \\  neutral: "Show me why." -> Wait
        \\  moderate Mercy: "Pay for the loaf." -> Fine
        \\  strong Mercy: "Let him go." -> Pardon
        \\
    ;
    const d = try dilemma_sources(arena.allocator(), src, null);
    try testing.expectEqual(@as(usize, 1), d.dilemmas.len);
    const b = d.dilemmas[0];
    try testing.expectEqual(@as(u32, 21), b.block.line);
    try testing.expectEqual(@as(u32, 32), b.block.end_line);
    try testing.expectEqual(@as(u8, 8), b.strong);
    try testing.expectEqual(@as(u8, 4), b.moderate);
    try testing.expectEqual(@as(u32, 3), b.leans[0].points);
    try testing.expectEqualStrings("Jail", b.tiers[@intFromEnum(dilemma_mod.Tier.moderate_axis)].action);
    try testing.expectEqual(@as(u32, 10), d.decisions[0].block.line);
    try testing.expectEqual(@as(u32, 17), d.decisions[0].block.end_line);
    try testing.expectEqual(@as(usize, 2), d.decisions[0].options.len);
    try testing.expectEqual(@as(u32, 19), d.red_lines[0].at.line);
}

test "P55-01: score_sources lists one-line and block scores with their line ranges" {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const src =
        \\scene Hall:
        \\  cast: Bard
        \\  marks: Stage
        \\
        \\score Theme:
        \\  lead "t120 o4 l4 c d e f"
        \\  bass "o3 l2 c g"
        \\  scene Hall
        \\
        \\score Fanfare: "t140 o5 l8 c e g"
        \\
    ;
    const scores = try score_sources(arena.allocator(), src, null);
    try testing.expectEqual(@as(usize, 2), scores.len);
    try testing.expectEqualStrings("Theme", scores[0].name);
    try testing.expectEqual(@as(u32, 5), scores[0].block.line);
    try testing.expectEqual(@as(u32, 8), scores[0].block.end_line);
    try testing.expectEqual(@as(usize, 1), scores[0].scenes.len);
    try testing.expectEqualStrings("Hall", scores[0].scenes[0]);
    try testing.expectEqualStrings("Fanfare", scores[1].name);
    try testing.expectEqual(@as(u32, 10), scores[1].block.line);
    try testing.expectEqual(@as(u32, 10), scores[1].block.end_line);
}

test "D-202: cast_sources lists scenes, display names, axes, starting values, and code with their lines" {
    const testing = std.testing;
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const src =
        \\scene Court:
        \\  cast: Valerius, Ines
        \\  marks: Bench
        \\
        \\name Valerius: "Judge Valerius"
        \\
        \\axis Mercy between Vengeance and "Condoning Harm"
        \\  drift step 4
        \\
        \\remember Mercy(Valerius, -3)
        \\
        \\routine Sit(Valerius):
        \\  wait 1 ticks
        \\
        \\on cue TalksTo(Ines, Valerius):
        \\  say Valerius: "Speak."
        \\
    ;
    const c = try cast_sources(arena.allocator(), src, null);
    try testing.expectEqual(@as(usize, 1), c.scenes.len);
    try testing.expectEqual(@as(u32, 3), c.scenes[0].declared.end_line);
    try testing.expectEqual(@as(usize, 2), c.scenes[0].cast.len);
    try testing.expectEqualStrings("Judge Valerius", c.names[0].text);
    try testing.expectEqual(@as(u32, 5), c.names[0].at.line);
    try testing.expectEqualStrings("Condoning Harm", c.axes[0].high);
    try testing.expectEqual(@as(u32, 7), c.axes[0].at.line);
    try testing.expectEqual(@as(u32, 8), c.axes[0].at.end_line);
    try testing.expectEqual(@as(i32, -3), c.values[0].value);
    try testing.expectEqual(@as(u32, 10), c.values[0].at.line);
    try testing.expectEqual(@as(usize, 2), c.code.len);
    try testing.expectEqual(@as(u32, 12), c.code[0].at.line);
    try testing.expect(c.code[1].handler);
    try testing.expectEqualStrings("Ines", c.code[1].actor);
    try testing.expectEqual(@as(u32, 15), c.code[1].at.line);
}

test "D-200: room_sources lists each scene's lines, places, and room block across files" {
    const testing = std.testing;
    const Files = struct {
        fn read(context: *anyopaque, allocator: std.mem.Allocator, path: []const u8) anyerror![]const u8 {
            _ = context;
            if (std.mem.eql(u8, path, "rooms.bespoke")) return allocator.dupe(u8,
                \\# The yard's layout.
                \\room Yard:
                \\  mark Gate at 40 120
                \\  mark Well at 200 132
                \\  prop Bucket at 214 128
                \\  area Bucket: 210 120 8 9
                \\  walkway Gate to Well
                \\
            );
            return error.FileNotFound;
        }
    };
    var dummy: u8 = 0;
    const files = FileSource{ .context = &dummy, .read = Files.read };
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const src =
        \\scene Yard:
        \\  cast: Hero
        \\  props: Bucket
        \\  marks: Gate, Well
        \\
        \\scene Hall:
        \\  marks: Door, Hearth
        \\
        \\include "rooms.bespoke"
        \\
    ;
    const scenes = try room_sources(arena.allocator(), src, files);
    try testing.expectEqual(@as(usize, 2), scenes.len);
    const yard = scenes[0];
    try testing.expectEqualStrings("", yard.declared.script);
    try testing.expectEqual(@as(u32, 1), yard.declared.line);
    try testing.expectEqual(@as(u32, 4), yard.declared.end_line);
    try testing.expectEqualStrings("rooms.bespoke", yard.block.?.script);
    try testing.expectEqual(@as(u32, 2), yard.block.?.line);
    try testing.expectEqual(@as(u32, 7), yard.block.?.end_line);
    try testing.expect(!yard.chained);
    try testing.expectEqual(@as(usize, 3), yard.places.len);
    try testing.expect(yard.places[0].placed and yard.places[2].prop);
    try testing.expect(yard.areas[0].in_block);
    // The hall has no block: its marks sit on their default spots, drawn where the engine draws them.
    const hall = scenes[1];
    try testing.expect(hall.block == null and hall.chained);
    try testing.expect(!hall.places[0].placed);
    const w = spatial_mod.art_to_world(hall.places[1].x, hall.places[1].y);
    try testing.expectEqual(spatial_mod.Point2D{ .x = codegen.stage_x(1, 2), .y = 0 }, w);
}

test "D-196: art_sources names each image's script, line, and frames, and its animations" {
    const testing = std.testing;
    const Files = struct {
        fn read(context: *anyopaque, allocator: std.mem.Allocator, path: []const u8) anyerror![]const u8 {
            _ = context;
            if (std.mem.eql(u8, path, "art.bespoke")) return allocator.dupe(u8,
                \\
                \\image Lamp frames 1x1:
                \\  "bl"
                \\
                \\sprite Lantern: Lamp
                \\  idle: 1 for 50, 0 for 4
                \\
            );
            return error.FileNotFound;
        }
    };
    var dummy: u8 = 0;
    const files = FileSource{ .context = &dummy, .read = Files.read };
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const src =
        \\scene Room:
        \\  props: Lantern
        \\  marks: Door
        \\
        \\palette:
        \\  "." transparent
        \\  "b" 176 128 56
        \\  "l" 250 214 96
        \\
        \\include "art.bespoke"
        \\
    ;
    const art = try art_sources(arena.allocator(), src, files);
    try testing.expectEqual(@as(usize, 1), art.images.len);
    const lamp = art.images[0];
    try testing.expectEqualStrings("Lamp", lamp.name);
    try testing.expectEqualStrings("", lamp.file);
    try testing.expectEqualStrings("art.bespoke", lamp.script);
    try testing.expectEqual(@as(u32, 2), lamp.line);
    try testing.expectEqual(@as(u16, 2), lamp.width);
    try testing.expectEqual(@as(u16, 1), lamp.frame_width);
    try testing.expectEqual(@as(usize, 1), art.animations.len);
    try testing.expectEqualStrings("Lantern", art.animations[0].owner);
    try testing.expectEqual(image_mod.Anim.idle, art.animations[0].anim);
    try testing.expectEqual(@as(usize, 2), art.animations[0].steps.len);
    try testing.expectEqual(@as(u16, 50), art.animations[0].steps[0].duration);
    // The declared colours, without the transparent code.
    try testing.expectEqual(@as(usize, 2), art.palette.len);
    try testing.expectEqual(@as(u8, 176), art.palette[0].r);
}

test "P48-15: an included program compiles in source order, and its errors name their file" {
    const testing = std.testing;
    const Files = struct {
        fn read(context: *anyopaque, allocator: std.mem.Allocator, path: []const u8) anyerror![]const u8 {
            _ = context;
            if (std.mem.indexOf(u8, path, "..") != null) return error.PathOutsideScriptFolder;
            if (std.mem.eql(u8, path, "guarded.bespoke")) return allocator.dupe(u8, "on cue Uses(Scout, Lamp) where Lit(Lamp):\n  remember Saw(Scout, Lamp)\n");
            if (std.mem.eql(u8, path, "default.bespoke")) return allocator.dupe(u8, "on cue Uses(Scout, Lamp):\n  remember Lit(Lamp)\n");
            if (std.mem.eql(u8, path, "typo.bespoke")) return allocator.dupe(u8, "\n\nremember Lit(lamp)\n");
            return error.FileNotFound;
        }
    };
    var dummy: u8 = 0;
    const files = FileSource{ .context = &dummy, .read = Files.read };
    const head = "entity Scout, Lamp\nrelation Lit(thing)\nrelation Saw(who, thing)\n";

    // Guarded first, then the default: valid, and a repeated include is skipped.
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var compiled = try compile_source_with(testing.allocator, &world, null, head ++ "include \"guarded.bespoke\"\ninclude \"default.bespoke\"\ninclude \"guarded.bespoke\"\n", files);
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 1), compiled.cue_handler_chain.count());

    // The default first makes the guarded handler unreachable; both lines are named by file.
    const order = check_source_with(testing.allocator, head ++ "include \"default.bespoke\"\ninclude \"guarded.bespoke\"\n", files);
    try testing.expectEqualStrings("UnreachableCueHandler", order.kind());
    try testing.expectEqualStrings("guarded.bespoke", order.file());
    try testing.expectEqual(@as(u32, 1), order.line);
    try testing.expectEqualStrings("this handler can never run: the handler on line 1 of default.bespoke has the same signature and no guard", order.message());

    // An error inside an included file has that file's line; the main script's lines after an
    // include keep their own numbers.
    const typo = check_source_with(testing.allocator, head ++ "include \"typo.bespoke\"\n", files);
    try testing.expectEqualStrings("typo.bespoke", typo.file());
    try testing.expectEqual(@as(u32, 3), typo.line);
    try testing.expectEqual(@as(u32, 14), typo.column);
    const after = check_source_with(testing.allocator, head ++ "include \"guarded.bespoke\"\nremember Lit(lamp)\n", files);
    try testing.expectEqualStrings("", after.file());
    try testing.expectEqual(@as(u32, 5), after.line);

    // A missing file and an escaping path are refused at the include line.
    const missing = check_source_with(testing.allocator, head ++ "include \"gone.bespoke\"\n", files);
    try testing.expectEqualStrings("include cannot read \"gone.bespoke\" (FileNotFound)", missing.message());
    try testing.expectEqual(@as(u32, 4), missing.line);
    const escaping = check_source_with(testing.allocator, "include \"../up.bespoke\"\n", files);
    try testing.expectEqualStrings("include cannot read \"../up.bespoke\" (PathOutsideScriptFolder)", escaping.message());
    // Without a file source, as in the browser, an include is refused like a PNG.
    try testing.expectEqualStrings("IncludeFailed", check_source(testing.allocator, "include \"guarded.bespoke\"\n").kind());
}

test "P48-24: quoted # bookkeeping names and #path routines are refused" {
    const testing = std.testing;
    const cases = [_][]const u8{
        "entity Hero\nnow Hero is \"#DialogueOpen\"\n",
        "entity Hero\nwhen Hero is \"#GridSeeded\":\n  wait 1 ticks\n",
        "entity Hero\nroutine Go(Hero):\n  now Hero is \"#Secret\"\n",
        "entity Hero\nroutine \"#path:Wits\"(Hero):\n  wait 1 ticks\n",
        "entity Hero\nroutine \"#DialogueChoice\"(Hero):\n  wait 1 ticks\n",
    };
    for (cases) |source| {
        const res = check_source(testing.allocator, source);
        try testing.expect(!res.is_valid);
        try testing.expectEqualStrings("ReservedBookkeepingName", res.kind());
    }
}

test "P48-24: parser bounds, 9-variable when rules, and failed compile cleanup leak nothing" {
    const testing = std.testing;

    // 1. 0-arg fact pattern, u32 area addition overflow, and priority > 65535 fail cleanly.
    const bad_parse = [_][]const u8{
        "entity Hero\nrelation Flag(who)\nwhen Flag():\n  wait 1 ticks\n",
        "scene Room:\n  props Lamp\npalette:\n  \".\" transparent\nimage Bg:\n  \"..\"\narea Lamp: 4294967290 0 10 10\n",
        "entity Guard, Coin\nscene S:\n  marks Gate\nsociety Town:\n  need Hunger rate 1 seek 50 at Gate\n  member Guard owns Coin\n  gathering Gate\n  flight Gate\n  priority 70000\n",
    };
    for (bad_parse) |src| {
        const res = check_source(testing.allocator, src);
        try testing.expect(!res.is_valid);
    }

    // 2. A `when` rule with 9 distinct variables is refused instead of wrapping or out-of-bounds.
    const nine_vars =
        \\entity E
        \\relation R(a, b)
        \\when R(?a, ?b) and R(?c, ?d) and R(?e, ?f) and R(?g, ?h) and R(?i, _):
        \\  wait 1 ticks
        \\
    ;
    const nine_res = check_source(testing.allocator, nine_vars);
    try testing.expect(!nine_res.is_valid);
    try testing.expectEqualStrings("TooManyCueGuardVariables", nine_res.kind());

    // 3. A script that allocates routines, cues, and rules before failing late in compile()
    //    must leak zero bytes under testing.allocator.
    const late_fail =
        \\entity Hero
        \\relation Ready(who)
        \\routine Alpha(Hero):
        \\  remember Ready(Hero)
        \\on cue Uses(Hero, _):
        \\  wait 1 ticks
        \\when Ready(?who):
        \\  remember Looks(Hero, MissingLook)
        \\
    ;
    var world = try World.init(testing.allocator, 256 * 1024);
    defer world.deinit();
    try testing.expectError(error.UnknownLook, compile_source(testing.allocator, &world, null, late_fail));
}

test "P48-20: case-only twins of entity, relation, routine, and scene names are refused with the existing spelling" {
    const testing = std.testing;

    // 1. Entity case twin.
    const entity_twin =
        \\entity Lamp, LAMP
        \\
    ;
    const entity_res = check_source(testing.allocator, entity_twin);
    try testing.expect(!entity_res.is_valid);
    try testing.expectEqualStrings("CaseTwinName", entity_res.kind());
    try testing.expectEqualStrings("Lamp", entity_res.suggestion().?);

    // 2. Relation case twin.
    const rel_twin =
        \\entity Lamp
        \\relation Lit(x)
        \\routine Light(Lamp):
        \\  remember LIT(Lamp)
        \\
    ;
    const rel_res = check_source(testing.allocator, rel_twin);
    try testing.expect(!rel_res.is_valid);
    try testing.expectEqualStrings("CaseTwinName", rel_res.kind());
    try testing.expectEqualStrings("Lit", rel_res.suggestion().?);

    // 3. Routine case twin.
    const routine_twin =
        \\entity Hero
        \\routine Patrol(Hero):
        \\  wait 1 ticks
        \\routine PATROL(Hero):
        \\  wait 1 ticks
        \\
    ;
    const routine_res = check_source(testing.allocator, routine_twin);
    try testing.expect(!routine_res.is_valid);
    try testing.expectEqualStrings("CaseTwinName", routine_res.kind());
    try testing.expectEqualStrings("Patrol", routine_res.suggestion().?);

    // 4. Scene case twin.
    const scene_twin =
        \\scene Garden:
        \\  marks: Gate
        \\scene GARDEN:
        \\  marks: Corner
        \\
    ;
    const scene_res = check_source(testing.allocator, scene_twin);
    try testing.expect(!scene_res.is_valid);
    try testing.expectEqualStrings("CaseTwinName", scene_res.kind());
    try testing.expectEqualStrings("Garden", scene_res.suggestion().?);

    // 5. Lowercase variable parameters, same-spelling cross-namespace names, and spoken prose remain allowed.
    const allowed =
        \\entity Lamp, Scout, Mercy
        \\axis Mercy between Cruelty and Weakness
        \\relation Holds(who, item)
        \\on cue Uses(Scout, lamp):
        \\  say Scout: "LAMP"
        \\  remember Holds(Scout, Lamp)
        \\  choice "lamp":
        \\    wait 1 ticks
        \\
    ;
    const allowed_res = check_source(testing.allocator, allowed);
    try testing.expect(allowed_res.is_valid);

    // 6. Lowercase declarations and exact duplicate routines keep their existing errors.
    const lower_res = check_source(testing.allocator, "entity Hero, hero\n");
    try testing.expect(!lower_res.is_valid);
    try testing.expectEqualStrings("LowercaseName", lower_res.kind());

    const dup_routine =
        \\entity Hero
        \\routine Patrol(Hero):
        \\  wait 1 ticks
        \\routine Patrol(Hero):
        \\  wait 1 ticks
        \\
    ;
    const dup_res = check_source(testing.allocator, dup_routine);
    try testing.expect(!dup_res.is_valid);
    try testing.expectEqualStrings("DuplicateRoutineName", dup_res.kind());
}

test "P74-04: a program past the near limits compiles in far mode, up to 1 MiB" {
    const testing = std.testing;
    // 1. An `if` body past 32,767 bytes compiled to JumpOffsetTooLarge through 1.13; now the
    // program compiles again in far mode (D-355).
    var big_if = std.array_list.Managed(u8).init(testing.allocator);
    defer big_if.deinit();
    try big_if.appendSlice("entity Hero\nrelation Flag(who)\nroutine Patrol(Hero):\n  if Flag(Hero):\n");
    // Each `remember Flag(Hero)` emits push_entity(5) + push_relation(3) + push_const(5) + remember(5) = 18 bytes.
    // 1,900 statements = ~34,200 bytes > 32,767.
    for (0..1900) |_| try big_if.appendSlice("    remember Flag(Hero)\n");
    const if_res = check_source(testing.allocator, big_if.items);
    try testing.expect(if_res.is_valid);

    // 2. Routines past 65,535 bytes in all, which was BytecodeTooLarge.
    var big_prog = std.array_list.Managed(u8).init(testing.allocator);
    defer big_prog.deinit();
    try big_prog.appendSlice("entity Hero\nrelation Flag(who)\n");
    for (0..10) |ri| {
        var hdr: [64]u8 = undefined;
        try big_prog.appendSlice(try std.fmt.bufPrint(&hdr, "routine R{d}(Hero):\n", .{ri}));
        for (0..400) |_| try big_prog.appendSlice("  remember Flag(Hero)\n");
    }
    const prog_res = check_source(testing.allocator, big_prog.items);
    try testing.expect(prog_res.is_valid);
    try testing.expect(prog_res.bytecode_len > bytecode_mod.MAX_NEAR_BYTECODE_LEN);

    // 3. Past 1 MiB is still refused: 60 routines of 1,000 statements is about 1.08 MB.
    var huge = std.array_list.Managed(u8).init(testing.allocator);
    defer huge.deinit();
    try huge.appendSlice("entity Hero\nrelation Flag(who)\n");
    for (0..60) |ri| {
        var hdr: [64]u8 = undefined;
        try huge.appendSlice(try std.fmt.bufPrint(&hdr, "routine R{d}(Hero):\n", .{ri}));
        for (0..1000) |_| try huge.appendSlice("  remember Flag(Hero)\n");
    }
    const huge_res = check_source(testing.allocator, huge.items);
    try testing.expect(!huge_res.is_valid);
    try testing.expectEqualStrings("BytecodeTooLarge", huge_res.kind());

    // 4. A wait condition stays near in far mode, so one whose `or` spans past 32,767 bytes
    // is refused. Each `Flag(Hero)` part is query_has plus `not` and a jump: 15 bytes.
    var long_wait = std.array_list.Managed(u8).init(testing.allocator);
    defer long_wait.deinit();
    try long_wait.appendSlice("entity Hero\nrelation Flag(who)\nroutine Patrol(Hero):\n  wait until Flag(Hero)");
    for (0..2500) |_| try long_wait.appendSlice(" or Flag(Hero)");
    try long_wait.appendSlice("\n");
    const wait_res = check_source(testing.allocator, long_wait.items);
    try testing.expect(!wait_res.is_valid);
    try testing.expectEqualStrings("JumpOffsetTooLarge", wait_res.kind());
}

test "P74-04: a far rerun refuses a World that held names before the compile" {
    const testing = std.testing;
    var big_prog = std.array_list.Managed(u8).init(testing.allocator);
    defer big_prog.deinit();
    try big_prog.appendSlice("entity Hero\nrelation Flag(who)\n");
    for (0..10) |ri| {
        var hdr: [64]u8 = undefined;
        try big_prog.appendSlice(try std.fmt.bufPrint(&hdr, "routine R{d}(Hero):\n", .{ri}));
        for (0..400) |_| try big_prog.appendSlice("  remember Flag(Hero)\n");
    }

    // Into an empty World it compiles far and the World holds the program's names.
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compile_source(testing.allocator, &world, &spatial, big_prog.items);
    defer compiled.deinit();
    try testing.expect(compiled.chunk.count() > bytecode_mod.MAX_NEAR_BYTECODE_LEN);
    try testing.expect(world.lookup_entity("Hero") != null);

    // A World that already named something would lose it, so the rerun is refused.
    var used = try World.init(testing.allocator, 1024 * 1024);
    defer used.deinit();
    _ = try used.intern_entity("Lamp");
    try testing.expectError(error.FarProgramNeedsEmptyWorld, compile_source(testing.allocator, &used, null, big_prog.items));
}

test "parser rejects statement nesting deeper than MAX_STMT_DEPTH" {
    const testing = std.testing;
    var src = std.array_list.Managed(u8).init(testing.allocator);
    defer src.deinit();
    try src.appendSlice("entity Hero\nrelation Flag(who)\nroutine Deep(Hero):\n");
    for (0..parser.MAX_STMT_DEPTH + 2) |depth| {
        for (0..depth + 1) |_| try src.appendSlice("  ");
        try src.appendSlice("if Flag(Hero):\n");
    }
    for (0..parser.MAX_STMT_DEPTH + 3) |_| try src.appendSlice("  ");
    try src.appendSlice("remember Flag(Hero)\n");

    const res = check_source(testing.allocator, src.items);
    try testing.expect(!res.is_valid);
    try testing.expectEqualStrings("NestingTooDeep", res.kind());
}

test "P49-01: colour cycles compile with explicit or default intervals and reject invalid declarations" {
    const testing = std.testing;
    const valid =
        \\scene Shore:
        \\  cast: Hero
        \\  marks: Pier
        \\palette:
        \\  "." transparent
        \\  "a" 10 20 30
        \\  "b" 40 50 60
        \\  "c" 70 80 90
        \\  "d" 100 110 120
        \\  "e" 130 140 150
        \\cycle "a" "b" "c" every 8
        \\cycle "d" "e"
        \\entity Cycle
        \\routine CycleCheck(Cycle):
        \\  wait 1 ticks
    ;
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compile_source(testing.allocator, &world, &spatial, valid);
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 2), compiled.art.cycles.len);
    try testing.expectEqual(@as(u16, 8), compiled.art.cycles[0].every);
    try testing.expectEqual(@as(usize, 3), compiled.art.cycles[0].colours.len);
    try testing.expectEqual(@as(u16, image_mod.DEFAULT_CYCLE_INTERVAL), compiled.art.cycles[1].every);
    try testing.expectEqual(@as(usize, 2), compiled.art.cycles[1].colours.len);

    const Case = struct { src: []const u8, line: u32, needle: []const u8 };
    const cases = [_]Case{
        .{ .src = "cycle \"a\" \"b\"\n", .line = 1, .needle = "palette:" },
        .{ .src = "palette:\n  \".\" transparent\n  \"a\" 1 2 3\ncycle \"a\"\n", .line = 4, .needle = "at least two" },
        .{ .src = "palette:\n  \".\" transparent\n  \"a\" 1 2 3\ncycle \"a\" \"z\"\n", .line = 4, .needle = "does not declare" },
        .{ .src = "palette:\n  \".\" transparent\n  \"a\" 1 2 3\ncycle \".\" \"a\"\n", .line = 4, .needle = "transparent" },
        .{ .src = "palette:\n  \".\" transparent\n  \"a\" 1 2 3\n  \"b\" 1 2 3\ncycle \"a\" \"b\"\n", .line = 5, .needle = "repeats colour" },
        .{ .src = "palette:\n  \".\" transparent\n  \"a\" 1 2 3\n  \"b\" 4 5 6\n  \"c\" 7 8 9\ncycle \"a\" \"b\"\ncycle \"b\" \"c\"\n", .line = 7, .needle = "repeats colour" },
        .{ .src = "palette:\n  \".\" transparent\n  \"a\" 1 2 3\n  \"b\" 4 5 6\ncycle \"a\" \"b\" every 0\n", .line = 5, .needle = "1 to 600" },
        .{ .src = "palette:\n  \".\" transparent\n  \"a\" 1 2 3\n  \"b\" 4 5 6\ncycle \"a\" \"b\" every 601\n", .line = 5, .needle = "1 to 600" },
        .{ .src = "palette:\n  \".\" transparent\n  \"a\" 1 2 3\n  \"b\" 4 5 6\ncycle \"a\" \"b\" extra\n", .line = 5, .needle = "optional 'every <N>'" },
    };
    for (cases) |c| {
        const res = check_source(testing.allocator, c.src);
        try testing.expect(!res.is_valid);
        try testing.expectEqual(c.line, res.line);
        try testing.expect(std.mem.indexOf(u8, res.message(), c.needle) != null);
    }
}

test "P53-04: compiler parses instrument fm blocks before or after score, preserves identifier use, and validates fields" {
    const testing = std.testing;
    const valid =
        \\entity Horn
        \\on cue Plays(instrument):
        \\  say instrument: "tuned"
        \\
        \\score BrassAir:
        \\  lead "@(WarmBrass) o4 l4 c d @(DefaultBell) e"
        \\
        \\instrument WarmBrass fm:
        \\  algorithm additive
        \\  feedback 4
        \\  modulator mult 2, detune -12, wave half_sine, level 180, attack 40, decay 80, sustain 140, release 50
        \\  carrier mult 3, detune 6, wave quarter_sine, level 220, attack 30, decay 60, sustain 200, release 70
        \\
        \\instrument DefaultBell fm:
    ;
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var compiled = try compile_source(testing.allocator, &world, null, valid);
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 2), compiled.fm_patches.items.len);
    const warm = compiled.fm_patches.items[0];
    try testing.expectEqualStrings("WarmBrass", warm.name);
    try testing.expectEqual(mml_mod.FmAlgorithm.additive, warm.patch.algorithm);
    try testing.expectEqual(@as(u3, 4), warm.patch.feedback);
    try testing.expectEqual(@as(u8, 2), warm.patch.modulator.mult);
    try testing.expectEqual(@as(i32, -12), warm.patch.modulator.detune);
    try testing.expectEqual(mml_mod.FmWave.half_sine, warm.patch.modulator.wave);
    try testing.expectEqual(@as(u8, 180), warm.patch.modulator.level);
    try testing.expectEqual(@as(u16, 40), warm.patch.modulator.attack);
    try testing.expectEqual(@as(u16, 80), warm.patch.modulator.decay);
    try testing.expectEqual(@as(u16, 140), warm.patch.modulator.sustain);
    try testing.expectEqual(@as(u16, 50), warm.patch.modulator.release);
    try testing.expectEqual(@as(u8, 3), warm.patch.carrier.mult);
    try testing.expectEqual(@as(i32, 6), warm.patch.carrier.detune);
    try testing.expectEqual(mml_mod.FmWave.quarter_sine, warm.patch.carrier.wave);
    try testing.expectEqual(@as(u16, 200), warm.patch.carrier.sustain);
    try testing.expectEqualStrings("DefaultBell", compiled.fm_patches.items[1].name);
    try testing.expectEqual(mml_mod.FmPatch{}, compiled.fm_patches.items[1].patch);

    const Case = struct { src: []const u8, line: u32, needle: []const u8 };
    const cases = [_]Case{
        .{ .src = "score S:\n  lead \"@(Missing) c4\"\n", .line = 2, .needle = "unknown custom instrument" },
        .{ .src = "instrument A fm:\ninstrument A fm:\n", .line = 2, .needle = "declared twice" },
        .{ .src = "instrument A fm:\n  feedback 8\n", .line = 2, .needle = "feedback must be 0 to 7" },
        .{ .src = "instrument A fm:\n  algorithm FM2\n", .line = 2, .needle = "must be 'fm' or 'additive'" },
        .{ .src = "instrument A fm:\n  modulator sustain 257\n", .line = 2, .needle = "sustain must be 0 to 256" },
        .{ .src = "instrument A fm:\n  carrier wave noise\n", .line = 2, .needle = "unknown FM wave" },
    };
    for (cases) |c| {
        const res = check_source(testing.allocator, c.src);
        try testing.expect(!res.is_valid);
        try testing.expectEqual(c.line, res.line);
        try testing.expect(std.mem.indexOf(u8, res.message(), c.needle) != null);
    }
}

test "P54-04: compiler parses instrument sid blocks before or after score and validates fields" {
    const testing = std.testing;
    const valid =
        \\score SynthAir:
        \\  lead "@(AcidLead) o4 l8 c e g @(DefaultPulse) a"
        \\
        \\instrument AcidLead sid:
        \\  wave saw, pulse
        \\  duty 20480
        \\  pwm rate 120000, depth 8192
        \\  sync hard true, ring false, semitones -5, detune 300
        \\  filter mode low_pass, cutoff 3600, sweep -12, resonance 190
        \\  envelope attack 100, decay 80, sustain 180, release 45
        \\  arp offsets -12 7, samples 735
        \\
        \\instrument DefaultPulse sid:
    ;
    var world = try World.init(testing.allocator, world_mod.DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var compiled = try compile_source(testing.allocator, &world, null, valid);
    defer compiled.deinit();
    try testing.expectEqual(@as(usize, 2), compiled.sid_patches.items.len);
    const acid = compiled.sid_patches.items[0];
    try testing.expectEqualStrings("AcidLead", acid.name);
    try testing.expect(acid.patch.wave.saw);
    try testing.expect(acid.patch.wave.pulse);
    try testing.expect(!acid.patch.wave.triangle);
    try testing.expectEqual(@as(u16, 20480), acid.patch.duty);
    try testing.expectEqual(@as(u32, 120000), acid.patch.pwm_rate);
    try testing.expectEqual(@as(u16, 8192), acid.patch.pwm_depth);
    try testing.expect(acid.patch.hard_sync);
    try testing.expect(!acid.patch.ring_mod);
    try testing.expectEqual(@as(i8, -5), acid.patch.sync_semitones);
    try testing.expectEqual(@as(i32, 300), acid.patch.sync_detune);
    try testing.expectEqual(mml_mod.SidFilterMode.low_pass, acid.patch.filter_mode);
    try testing.expectEqual(@as(u16, 3600), acid.patch.cutoff);
    try testing.expectEqual(@as(i16, -12), acid.patch.cutoff_sweep);
    try testing.expectEqual(@as(u8, 190), acid.patch.resonance);
    try testing.expectEqual(@as(u16, 100), acid.patch.attack);
    try testing.expectEqual(@as(u16, 80), acid.patch.decay);
    try testing.expectEqual(@as(u16, 180), acid.patch.sustain);
    try testing.expectEqual(@as(u16, 45), acid.patch.release);
    try testing.expectEqual([3]i8{ 0, -12, 7 }, acid.patch.arp_offsets);
    try testing.expectEqual(@as(u8, 3), acid.patch.arp_len);
    try testing.expectEqual(@as(u16, 735), acid.patch.arp_samples);

    try testing.expectEqualStrings("DefaultPulse", compiled.sid_patches.items[1].name);
    try testing.expectEqual(mml_mod.SidPatch{}, compiled.sid_patches.items[1].patch);

    const Case = struct { src: []const u8, line: u32, needle: []const u8 };
    const cases = [_]Case{
        .{ .src = "instrument Shared fm:\ninstrument Shared sid:\n", .line = 2, .needle = "declared twice" },
        .{ .src = "instrument S sid:\n  duty 100\n", .line = 2, .needle = "duty must be 2048 to 63488" },
        .{ .src = "instrument S sid:\n  filter cutoff 20000\n", .line = 2, .needle = "cutoff must be 128 to 16384" },
        .{ .src = "instrument S sid:\n  filter mode notch\n", .line = 2, .needle = "unknown SID filter mode" },
        .{ .src = "instrument S sid:\n  wave sine\n", .line = 2, .needle = "unknown SID waveform" },
        .{ .src = "instrument S sid:\n  arp offsets 4 25\n", .line = 2, .needle = "arp offsets must be -24 to 24" },
        .{ .src = "instrument S sid:\n  envelope sustain 257\n", .line = 2, .needle = "sustain must be 0 to 256" },
    };
    for (cases) |c| {
        const res = check_source(testing.allocator, c.src);
        try testing.expect(!res.is_valid);
        try testing.expectEqual(c.line, res.line);
        try testing.expect(std.mem.indexOf(u8, res.message(), c.needle) != null);
    }
}

test "D-271: a negated guard may not bind a variable, and a choice's where may not be negated" {
    const testing = std.testing;
    const unbound = check_source(testing.allocator,
        \\scene Hall:
        \\cast: Hero
        \\marks: Door
        \\relation Has(a, b)
        \\on cue Waits(Hero) where not Has(Hero, x):
        \\  say Hero: "empty-handed"
    );
    try testing.expect(!unbound.is_valid);
    try testing.expectEqualStrings("NegatedGuardUnboundVariable", unbound.kind());
    // `_` reads as any value, and a variable a positive fact binds may be negated later.
    const bound = check_source(testing.allocator,
        \\scene Hall:
        \\cast: Hero
        \\marks: Door
        \\relation Has(a, b)
        \\relation Near(a, b)
        \\on cue Waits(Hero) where not Has(Hero, _):
        \\  say Hero: "empty-handed"
        \\on cue Listens(Hero) where not Has(Hero, x) and Near(Hero, x):
        \\  say Hero: "something near"
    );
    try testing.expect(bound.is_valid);
    const choice = check_source(testing.allocator,
        \\scene Hall:
        \\cast: Hero, Keeper
        \\marks: Door
        \\relation Met(a)
        \\on cue TalksTo(Hero, Keeper):
        \\  choice "Hello" where not Met(Hero):
        \\    say Keeper: "Hi."
    );
    try testing.expect(!choice.is_valid);
    try testing.expect(std.mem.indexOf(u8, choice.message(), "cannot be negated") != null);
}

test "P74-01: a character no token starts with is refused, not skipped" {
    const testing = std.testing;
    // `55 + 5` once checked and stored 55: the lexer skipped `+`.
    const sum = check_source(testing.allocator,
        \\entity Player
        \\property Rep(subject, value)
        \\remember Rep(Player, 55 + 5)
    );
    try testing.expect(!sum.is_valid);
    try testing.expectEqualStrings("UnexpectedCharacter", sum.kind());
    try testing.expectEqual(@as(u32, 3), sum.line);
    try testing.expectEqual(@as(u32, 25), sum.column);
    try testing.expect(std.mem.indexOf(u8, sum.message(), "'+'") != null);
    try testing.expect(std.mem.indexOf(u8, sum.message(), "raise or lower") != null);
    for ([_][]const u8{ "*", "/", "%", "? 5", "{", "'" }) |c| {
        var buf: [96]u8 = undefined;
        const src = try std.fmt.bufPrint(&buf, "entity Player\nproperty Rep(subject, value)\nremember Rep(Player, 5 {s} 5)\n", .{c});
        const res = check_source(testing.allocator, src);
        try testing.expect(!res.is_valid);
        try testing.expectEqualStrings("UnexpectedCharacter", res.kind());
    }
    // `?who` still marks a variable (D-037).
    const marker = check_source(testing.allocator,
        \\entity Hero
        \\relation Ready(who)
        \\when Ready(?who):
        \\  wait 1 ticks
    );
    try testing.expect(marker.is_valid);
    // A byte order mark is not a stray character.
    const bom = check_source(testing.allocator, "\xEF\xBB\xBFentity Player\r\nrelation Met(a)\r\nremember Met(Player)");
    try testing.expect(bom.is_valid);
    // A UTF-8 character is reported whole.
    const curly = check_source(testing.allocator, "entity Player\nrelation Met(a)\nremember Met(Player) \u{2019}\n");
    try testing.expect(!curly.is_valid);
    try testing.expect(std.mem.indexOf(u8, curly.message(), "'\u{2019}'") != null);
}

test "P74-01: a full stop ends a state sentence and nothing else" {
    const testing = std.testing;
    const sentences = check_source(testing.allocator,
        \\scene Hall:
        \\cast: Hero
        \\marks: Door
        \\DoorStatus is a state, which can be open or shut. The door is shut in the scene.
        \\routine Watch(Hero):
        \\  Hero is not waiting in the scene.
    );
    try testing.expect(sentences.is_valid);
    const stray = check_source(testing.allocator,
        \\entity Player
        \\relation Met(a)
        \\remember Met(Player).
    );
    try testing.expect(!stray.is_valid);
    try testing.expect(std.mem.indexOf(u8, stray.message(), "'.'") != null);
}

test "P74-01: a fact takes at most two arguments and no more than its declaration lists" {
    const testing = std.testing;
    const three = check_source(testing.allocator,
        \\entity Player, Door
        \\relation Near(a, b)
        \\remember Near(Player, Door, Player)
    );
    try testing.expect(!three.is_valid);
    try testing.expectEqual(@as(u32, 3), three.line);
    try testing.expectEqual(@as(u32, 29), three.column);
    try testing.expect(std.mem.indexOf(u8, three.message(), "third argument 'Player'") != null);
    // Guards are fact patterns too.
    const guard = check_source(testing.allocator,
        \\scene Hall:
        \\cast: Hero, Keeper
        \\marks: Door
        \\relation Asked(a, b)
        \\on cue TalksTo(Hero, Keeper):
        \\  choice "Again?" if Asked(Hero, Keeper, 1):
        \\    say Keeper: "Again."
    );
    try testing.expect(!guard.is_valid);
    try testing.expect(std.mem.indexOf(u8, guard.message(), "third argument") != null);
    const declared = check_source(testing.allocator,
        \\entity Player, Door
        \\relation Met(a)
        \\remember Met(Player, Door)
    );
    try testing.expect(!declared.is_valid);
    try testing.expect(std.mem.indexOf(u8, declared.message(), "declared with 1 parameter but given 2") != null);
    // A cue carries an actor and up to two targets.
    const cue = check_source(testing.allocator,
        \\scene Hall:
        \\cast: Hero
        \\props: Cup, Jug
        \\marks: Door
        \\routine Pour(Hero):
        \\  fire Pours(Hero, Cup, Jug)
        \\on cue Pours(Hero, Cup, Jug):
        \\  say Hero: "Poured."
    );
    try testing.expect(cue.is_valid);
}

test "P74-09: a kept relation needs a profile, stays out of the opening, and the key is safe" {
    const testing = std.testing;
    const ok = check_source(testing.allocator,
        \\entity Hero, Slot
        \\profile "trs-2_x"
        \\kept relation Unlocked(who, what)
        \\kept property Portrait(who, n)
        \\on cue Reset(Hero):
        \\  forget Unlocked(_)
        \\  forget Portrait(Hero)
        \\on cue Find(Hero):
        \\  remember Unlocked(Hero, Slot)
        \\
    );
    try testing.expect(ok.is_valid);
    const Case = struct { source: []const u8, kind: []const u8 };
    const cases = [_]Case{
        .{ .kind = "KeptNeedsProfile", .source = "entity Hero\nkept relation Unlocked(who)\n" },
        .{ .kind = "KeptInOpening", .source = "entity Hero\nprofile \"p\"\nkept relation Unlocked(who)\nremember Unlocked(Hero)\n" },
        .{ .kind = "UnexpectedToken", .source = "entity Hero\nprofile \"../x\"\n" },
        .{ .kind = "UnexpectedToken", .source = "entity Hero\nprofile \"\"\n" },
        .{ .kind = "UnexpectedToken", .source = "entity Hero\nprofile \"abcdefghijklmnopqrstuvwxyz0123456\"\n" },
        .{ .kind = "UnexpectedToken", .source = "entity Hero\nprofile \"a\"\nprofile \"b\"\n" },
    };
    for (cases) |c| {
        const res = check_source(testing.allocator, c.source);
        if (res.is_valid or !std.mem.eql(u8, c.kind, res.kind())) {
            std.debug.print("case {s}: got {s}\n", .{ c.source, if (res.is_valid) "valid" else res.kind() });
            return error.TestUnexpectedResult;
        }
    }
}

test "P74-07: raise, lower, and roll into are checked for a number property and sound amounts" {
    const testing = std.testing;
    const head = "entity Hero, Key\nproperty Rep(who, value) from 0 to 100\nproperty Holds(who, thing)\nrelation Seen(who)\nroutine Go(Hero):\n";
    const Case = struct { body: []const u8, kind: []const u8 };
    const cases = [_]Case{
        .{ .body = "  raise Seen(Hero) by 1\n", .kind = "NumberNeedsProperty" },
        .{ .body = "  remember Holds(Hero, Key)\n  raise Holds(Hero) by 1\n", .kind = "MixedRelationObject" },
        .{ .body = "  raise Rep(_) by 1\n", .kind = "NumberTargetSubject" },
        .{ .body = "  raise Rep(Hero) by -3\n", .kind = "NegativeAmount" },
        .{ .body = "  raise Rep(Hero) by Seen(Hero)\n", .kind = "NumberNeedsProperty" },
        .{ .body = "  raise Rep(Hero) by 2 scaled by 3 / 0\n", .kind = "UnexpectedToken" },
        .{ .body = "  raise Rep(Hero) by 2 scaled by 3\n", .kind = "UnexpectedToken" },
        .{ .body = "  roll 0 to 300 into Rep(Hero)\n", .kind = "ValueOutOfRange" },
        .{ .body = "  roll 9 to 3 into Rep(Hero)\n", .kind = "InvalidRollSpan" },
        .{ .body = "  roll -1 to 3 into Holds(Hero)\n", .kind = "NegativeValueOutsideAxis" },
        .{ .body = "  roll 0d6 into Rep(Hero)\n", .kind = "UnexpectedToken" },
        .{ .body = "  roll 2d6 into Seen(Hero)\n", .kind = "NumberNeedsProperty" },
        .{ .body = "  remember Rep(Hero, 4 / 2)\n", .kind = "UnexpectedCharacter" },
    };
    for (cases) |c| {
        const source = try std.mem.concat(testing.allocator, u8, &.{ head, c.body });
        defer testing.allocator.free(source);
        const res = check_source(testing.allocator, source);
        if (res.is_valid or !std.mem.eql(u8, c.kind, res.kind())) {
            std.debug.print("case {s}: got {s}\n", .{ c.body, if (res.is_valid) "valid" else res.kind() });
            return error.TestUnexpectedResult;
        }
    }
    // A property may scale itself, and a span may hold 255 values.
    const ok = check_source(testing.allocator,
        \\entity Hero
        \\property Rep(who, value)
        \\routine Go(Hero):
        \\  raise Rep(Hero) by 1 scaled by Rep(Hero) / 2
        \\  roll 1 to 255 into Rep(Hero)
        \\  wait 1 ticks
        \\
    );
    try testing.expect(ok.is_valid);
}

test "P74-10: ask stores into one subject's text property, and stays a usable word" {
    const testing = std.testing;
    const head = "entity Hero, Key\nproperty Name(who, text)\nproperty Rep(who, value) from 0 to 9\nproperty Holds(who, thing)\nproperty Gold(who, value)\nrelation Seen(who)\nroutine Go(Hero):\n";
    const Case = struct { body: []const u8, kind: []const u8 };
    const cases = [_]Case{
        .{ .body = "  ask Hero \"Name?\" into Seen\n", .kind = "AskNeedsTextProperty" },
        .{ .body = "  ask Hero \"Name?\" into Rep\n", .kind = "AskNeedsTextProperty" },
        .{ .body = "  remember Gold(Hero, 5)\n  ask Hero \"Name?\" into Gold\n", .kind = "MixedRelationObject" },
        .{ .body = "  ask Hero \"Name?\" into Name(_)\n", .kind = "AskTargetSubject" },
        .{ .body = "  ask Hero \"Name?\" into Name(Hero, Key)\n", .kind = "AskTargetSubject" },
        .{ .body = "  ask Hero \"Name?\"\n", .kind = "UnexpectedToken" },
        .{ .body = "  ask Hero \"Name?\" into Name\n  raise Name(Hero) by 1\n", .kind = "MixedRelationObject" },
    };
    for (cases) |c| {
        const source = try std.mem.concat(testing.allocator, u8, &.{ head, c.body });
        defer testing.allocator.free(source);
        const res = check_source(testing.allocator, source);
        if (res.is_valid or !std.mem.eql(u8, c.kind, res.kind())) {
            std.debug.print("case {s}: got {s}\n", .{ c.body, if (res.is_valid) "valid" else res.kind() });
            return error.TestUnexpectedResult;
        }
    }
    // Both forms, a templated prompt, a later remember of the answer's property, and `ask` as
    // a command's word.
    const ok = check_source(testing.allocator,
        \\entity Hero, Guide
        \\property Name(who, text)
        \\property Motto(who, text)
        \\command Asks: "ask <thing>"
        \\routine Go(Hero):
        \\  ask Hero "What is your name?" into Name
        \\  ask Hero "A motto, {Name(Hero)}?" into Motto(Guide)
        \\  remember Name(Guide, Hero)
        \\  wait 1 ticks
        \\
    );
    if (!ok.is_valid) std.debug.print("got {s}\n", .{ok.kind()});
    try testing.expect(ok.is_valid);
}

test "P74-06: a range refuses literals outside it, is no axis, and prints only unsigned" {
    const testing = std.testing;
    const Case = struct { source: []const u8, kind: []const u8 };
    const ok = check_source(testing.allocator,
        \\entity Hero
        \\property Rep(who, value) from 0 to 100
        \\property Temp(who, degrees) from -20 to 20
        \\routine Show(Hero):
        \\  if Temp(Hero) < 0:
        \\    say Hero: "Rep {Rep(Hero)}."
        \\remember Rep(Hero, 100)
        \\remember Temp(Hero, -20)
        \\
    );
    try testing.expect(ok.is_valid);
    const cases = [_]Case{
        // A literal the range cannot hold is the author's mistake (D-357), as on an axis.
        .{ .kind = "ValueOutOfRange", .source = 
        \\entity Hero
        \\property Rep(who, value) from 0 to 100
        \\remember Rep(Hero, 140)
        \\
        },
        .{ .kind = "ValueOutOfRange", .source = 
        \\entity Hero
        \\property Rep(who, value) from 0 to 100
        \\routine Show(Hero):
        \\  if Rep(Hero) >= 101:
        \\    wait 1 ticks
        \\
        },
        .{ .kind = "ValueOutOfRange", .source = 
        \\entity Hero
        \\property Rep(who, value) from 0 to 100
        \\remember Rep(Hero)
        \\
        },
        // A dilemma weighs axes alone.
        .{ .kind = "UnknownDilemmaAxis", .source = 
        \\entity Valerius, Thief
        \\relation Accused(who)
        \\property Justice(who, value) from -10 to 10
        \\axis Mercy between Vengeance and "Condoning Harm"
        \\dilemma StolenBread:
        \\  actor Valerius
        \\  fires Judged
        \\  requires Accused(Thief)
        \\  weighs Justice against Mercy
        \\  strong Justice: "The law is the law." -> Hang
        \\  moderate Justice: "A night in the cells." -> Jail
        \\  neutral: "Show me why." -> Wait
        \\  moderate Mercy: "Pay for the loaf." -> Fine
        \\  strong Mercy: "Go." -> Pardon
        \\
        },
        .{ .kind = "InvalidValueBound", .source = 
        \\entity Hero
        \\property Rep(who, value) from 0 to 100
        \\property Rep(who, value) from 0 to 50
        \\
        },
    };
    for (cases) |c| {
        const res = check_source(testing.allocator, c.source);
        try testing.expect(!res.is_valid);
        try testing.expectEqualStrings(c.kind, res.kind());
    }
    // A range sits on a property with a value, and its bounds stay in reach.
    for ([_][]const u8{
        "entity Hero\nrelation Rep(who, value) from 0 to 100\n",
        "entity Hero\nproperty Rep(who) from 0 to 100\n",
        "entity Hero\nproperty Rep(who, value) from 9 to 3\n",
        "entity Hero\nproperty Rep(who, value) from -1 to 4294967295\n",
        "entity Hero\nproperty Rep(who, value) from 0 to 4294967296\n",
    }) |source| {
        const res = check_source(testing.allocator, source);
        try testing.expect(!res.is_valid);
    }
}

test "P74-05: a fact placeholder needs one subject of a property, and no axis yet" {
    const testing = std.testing;
    const ok = check_source(testing.allocator,
        \\entity Hero
        \\property Gold(who, amount)
        \\routine Count(Hero):
        \\  say Hero: "I have {Gold(Hero)} coins."
        \\remember Gold(Hero, 3)
        \\
    );
    try testing.expect(ok.is_valid);
    const set = check_source(testing.allocator,
        \\entity Hero
        \\relation Seen(who, what)
        \\routine Count(Hero):
        \\  say Hero: "I saw {Seen(Hero)}."
        \\
    );
    try testing.expect(!set.is_valid);
    try testing.expectEqualStrings("PlaceholderNeedsProperty", set.kind());
    const two = check_source(testing.allocator,
        \\entity Hero
        \\property Gold(who, amount)
        \\routine Count(Hero):
        \\  say Hero: "I have {Gold(Hero, 3)}."
        \\
    );
    try testing.expect(!two.is_valid);
    try testing.expectEqualStrings("FactPlaceholderSubject", two.kind());
    const axis = check_source(testing.allocator,
        \\entity Hero
        \\axis Mercy between Cruelty and Weakness
        \\routine Count(Hero):
        \\  say Hero: "Mercy {Mercy(Hero)}."
        \\
    );
    // An axis value prints signed since P74-23 (D-372).
    try testing.expect(axis.is_valid);
}

test "P74-03 / D-372: a guard-bound value on an axis prints, as an unsigned one does" {
    const testing = std.testing;
    const signed = check_source(testing.allocator,
        \\axis Mercy between Cruelty and Weakness
        \\scene Hall:
        \\cast: Hero
        \\marks: Door
        \\remember Mercy(Hero, -2)
        \\on cue Asks(Hero) where Mercy(Hero, m):
        \\  say Hero: "Mercy is {m}."
    );
    try testing.expect(signed.is_valid);
    // An unsigned number bound the same way is fine too.
    const plain = check_source(testing.allocator,
        \\scene Hall:
        \\cast: Hero
        \\marks: Door
        \\remember Gold(Hero, 2)
        \\on cue Asks(Hero) where Gold(Hero, g):
        \\  say Hero: "Gold is {g}."
    );
    try testing.expect(plain.is_valid);
}

test "P74-17 / D-366: a line past the surface it reaches warns once; a choice placeholder is refused" {
    const testing = std.testing;
    const long: [200]u8 = @splat('x');
    const mid: [300]u8 = @splat('y');
    // Under `speech: above` a speaker's line reaches a balloon (160) and narration a box (256).
    const above = "speech: above\nscene Hall:\n  cast: Hero, Pilot\ndialogue Talk:\n  speaker Pilot\n  say \"" ++ long ++ "\"\nroutine Go(Hero):\n  narrate \"" ++ long ++ "\"\n  narrate \"" ++ mid ++ "\"\n  talk Talk\n  talk Talk\n";
    const a = check_source(testing.allocator, above);
    try testing.expect(a.is_valid);
    // The dialogue's line warns once though talked twice; the 200-byte narration fits a box.
    try testing.expectEqual(@as(usize, 2), a.warning_count);
    const one = a.warnings[0].message();
    const two = a.warnings[1].message();
    const balloon = "200 bytes and a speech balloon shows 160";
    const box = "300 bytes and a message box shows 256";
    try testing.expect((std.mem.indexOf(u8, one, balloon) != null and std.mem.indexOf(u8, two, box) != null) or
        (std.mem.indexOf(u8, two, balloon) != null and std.mem.indexOf(u8, one, box) != null));
    // Under `speech: log` the same lines fit the log; placeholders are not counted.
    const log = "scene Hall:\n  cast: Hero, Pilot\nrelation Seen(who)\nroutine Go(Hero):\n  say Pilot: \"" ++ mid ++ "\"\n  say Pilot: \"{count Seen(_)}" ++ @as([500]u8, @splat('z')) ++ "\"\n  choice \"" ++ @as([161]u8, @splat('c')) ++ "\":\n    say Pilot: \"ok\"\n";
    const l = check_source(testing.allocator, log);
    try testing.expect(l.is_valid);
    try testing.expectEqual(@as(usize, 1), l.warning_count);
    try testing.expect(std.mem.indexOf(u8, l.warnings[0].message(), "161 bytes and a choice shows 160") != null);
    // P74-20 (D-369) fills choice text in as a `say` line is, so `{n}`, which names nothing a
    // line can fill, is refused as it would be in `say`.
    const refused = check_source(testing.allocator, "scene Hall:\n  cast: Hero, Pilot\nroutine Go(Hero):\n  choice \"Take {n}.\":\n    say Pilot: \"ok\"\n");
    try testing.expect(!refused.is_valid);
    try testing.expectEqualStrings("UnknownPlaceholder", refused.kind());
}

test "P74-24 / D-377: one-row text refuses a line break, and check warns past the rows a surface shows" {
    const testing = std.testing;
    const head = "scene Hall:\n  cast: Hero, Pilot\n  props: Lamp\n";
    for ([_][2][]const u8{
        .{ "name Pilot: \"Old\\nPilot\"\n", "a name shows" },
        .{ "scene Loft: \"The\\nLoft\"\n  cast: Rook\n", "a name shows" },
        .{ "status: \"One\\nTwo\"\n", "a status line shows" },
        .{ "button Help: \"He\\nlp\"\n", "a button label shows" },
        .{ "verbset Water:\n  verb Swims: \"SW\\nIM\"\n", "a verb label shows" },
        .{ "verbset Water:\n  verb Swims: \"SWIM\" word \"sw\\nim\"\n", "a verb's phrase shows" },
        .{ "property Said(who, text)\nroutine Go(Hero):\n  ask Hero \"Your\\nname?\" into Said\n", "an 'ask' prompt shows" },
    }) |case| {
        const source = try std.mem.concat(testing.allocator, u8, &.{ head, case[0] });
        defer testing.allocator.free(source);
        const got = check_source(testing.allocator, source);
        try testing.expect(!got.is_valid);
        try testing.expect(std.mem.indexOf(u8, got.message(), case[1]) != null);
        try testing.expect(std.mem.indexOf(u8, got.message(), "cannot hold a line break (\\n)") != null);
    }
    // A balloon drops the empty line, so three lines fit and a fourth warns; a choice of six
    // rows, its empty one counted, warns too.
    const tall = check_source(testing.allocator, "speech: above\n" ++ head ++
        "routine Go(Hero):\n  say Pilot: \"a\\n\\nb\\nc\"\n  say Pilot: \"a\\nb\\nc\\nd\"\n  choice \"a\\n\\nb\\nc\\nd\\ne\":\n    say Pilot: \"ok\"\n");
    try testing.expect(tall.is_valid);
    try testing.expectEqual(@as(usize, 2), tall.warning_count);
    for (tall.warnings[0..2]) |w| {
        const m = w.message();
        try testing.expect(std.mem.indexOf(u8, m, "breaks into 4 rows and a speech balloon shows 3") != null or
            std.mem.indexOf(u8, m, "breaks into 6 rows and a choice shows 5") != null);
    }
}

test "P74-24 / D-377: look lines, reply tables, phrases, and hints store their breaks" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    var spatial = SpatialSystem.init(testing.allocator);
    defer spatial.deinit();
    var compiled = try compile_source(testing.allocator, &world, &spatial, "scene Hall:\n  cast: Hero\n  props: Lamp\n  marks: Door\n" ++
        "look Lamp: \"Lit.\\nWarm.\"\nphrase NothingHappens: \"No.\\nNothing.\"\nrespond Lamp:\n  Takes: \"Hot.\\nToo hot.\"\n");
    defer compiled.deinit();
    try testing.expectEqualStrings("Hot.\nToo hot.", compiled.responses.items[0].text);
    try testing.expectEqualStrings("No.\nNothing.", @import("phrase.zig").text(&world, .nothing_happens));
    const lamp = world.lookup_entity("Lamp").?;
    const seen = for (spatial.hotspots.items) |*hs| {
        if (hs.entity == lamp) break hs.examine_text;
    } else "";
    try testing.expectEqualStrings("Lit.\nWarm.", seen);
}

test "P74-18 / D-367: a prompt compiles only where it is written, warns past the panel's room, and stays a usable word" {
    const testing = std.testing;
    const head = "scene Hall:\n  cast: Hero, Pilot\nroutine Go(Hero):\n";
    const choices = "  choice \"Go.\":\n    say Pilot: \"ok\"\n";
    // A set without a prompt carries no prompt instruction: the program is 7 bytes shorter
    // (the body's 5-byte push and the 2-byte `choice_prompt`), so older readers load it.
    var sizes: [2]usize = undefined;
    for ([_][]const u8{ "", "  prompt \"Which way?\"\n" }, 0..) |prompt, i| {
        const source = try std.mem.concat(testing.allocator, u8, &.{ head, prompt, choices });
        defer testing.allocator.free(source);
        var world = try World.init(testing.allocator, 1024 * 1024);
        defer world.deinit();
        var compiled = try compile_source(testing.allocator, &world, null, source);
        defer compiled.deinit();
        sizes[i] = compiled.chunk.code.items.len;
    }
    try testing.expectEqual(sizes[0] + 7, sizes[1]);

    const long = check_source(testing.allocator, "scene Hall:\n  cast: Hero, Pilot\nroutine Go(Hero):\n  prompt \"" ++ @as([65]u8, @splat('h')) ++ "\": \"" ++ @as([481]u8, @splat('b')) ++ "\"\n" ++ choices);
    try testing.expect(long.is_valid);
    try testing.expectEqual(@as(usize, 2), long.warning_count);
    var saw_heading = false;
    var saw_body = false;
    for (long.warnings[0..2]) |w| {
        if (std.mem.indexOf(u8, w.message(), "65 bytes and a prompt's heading shows 64") != null) saw_heading = true;
        if (std.mem.indexOf(u8, w.message(), "481 bytes and a prompt shows 480") != null) saw_body = true;
    }
    try testing.expect(saw_heading and saw_body);

    // Inside a dialogue, and `prompt` as a command's word.
    const ok = check_source(testing.allocator,
        \\scene Hall:
        \\  cast: Hero, Pilot
        \\command Prompts: "prompt <thing>"
        \\dialogue Talk:
        \\  speaker Pilot
        \\  prompt "Pilot": "Where to?"
        \\  choice "North.":
        \\    say "North it is."
        \\routine Go(Hero):
        \\  talk Talk
        \\
    );
    if (!ok.is_valid) std.debug.print("{s}\n", .{ok.message()});
    try testing.expect(ok.is_valid);
}

test "P74-19 / D-368: a status line is checked for its shape, its names, and its widest fill" {
    const testing = std.testing;
    const head = "entity Hero\nproperty Gold(who, value)\nproperty Rank(who, value) from 0 to 9\nproperty Home(who, place)\nrelation Seen(who)\nproperty Mood(who, value) from -5 to 5\nscene Hall:\n  cast: Hero\n";
    const Case = struct { body: []const u8, kind: []const u8 };
    const cases = [_]Case{
        .{ .body = "status: \"{count Seen(_)}\"\n", .kind = "StatusPlaceholder" },
        .{ .body = "status: \"{Gold(Nobody)}\"\n", .kind = "StatusSubject" },
        .{ .body = "status: \"{Gould(Hero)}\"\n", .kind = "StatusRelation" },
        .{ .body = "status: \"{Seen(Hero)}\"\n", .kind = "PlaceholderNeedsProperty" },
        .{ .body = "status: none\n", .kind = "UnexpectedToken" },
        .{ .body = "status: \"a\"\nstatus: \"b\"\n", .kind = "UnexpectedToken" },
        .{ .body = "  status: \"a\"\n  status: none\n", .kind = "UnexpectedToken" },
        // Eight unranged numbers are 80 digits at their widest.
        .{ .body = "status: \"{Gold(Hero)}{Gold(Hero)}{Gold(Hero)}{Gold(Hero)}{Gold(Hero)}{Gold(Hero)}{Gold(Hero)}{Gold(Hero)}\"\n", .kind = "StatusTooWide" },
    };
    for (cases) |c| {
        const source = try std.mem.concat(testing.allocator, u8, &.{ head, c.body });
        defer testing.allocator.free(source);
        const res = check_source(testing.allocator, source);
        if (res.is_valid or !std.mem.eql(u8, c.kind, res.kind())) {
            std.debug.print("case {s}: got {s}\n", .{ c.body, if (res.is_valid) "valid" else res.kind() });
            return error.TestUnexpectedResult;
        }
    }
    // A ranged number counts its widest bound: 76 columns exactly is accepted.
    const fits = check_source(testing.allocator, head ++ "status: \"" ++ @as([65]u8, @splat('r')) ++ "{Rank(Hero)}{Gold(Hero)}\"\n");
    try testing.expect(fits.is_valid);
    try testing.expectEqual(@as(usize, 0), fits.warning_count);
    const over = check_source(testing.allocator, head ++ "status: \"" ++ @as([66]u8, @splat('r')) ++ "{Rank(Hero)}{Gold(Hero)}\"\n");
    try testing.expect(!over.is_valid);
    // A thing's name has no known width, so it warns; `status` stays a usable word.
    const thing = check_source(testing.allocator, head ++ "status: \"AT {Home(Hero)}\"\ncommand Stat: \"status <thing>\"\nroutine Go(Hero):\n  remember Home(Hero, Hall)\n");
    try testing.expect(thing.is_valid);
    try testing.expectEqual(@as(usize, 1), thing.warning_count);
    try testing.expect(std.mem.indexOf(u8, thing.warnings[0].message(), "names a thing") != null);
}

test "P74-20 / D-369: a listed choice is refused where its variable has no slot or the set cannot fit" {
    const testing = std.testing;
    const head = "scene Hall:\n  cast: Hero, Pilot\nentity S1\nrelation CaseFile(who, entry)\nrelation Pair(a, b)\n";
    const Case = struct { body: []const u8, kind: []const u8 };
    const cases = [_]Case{
        .{ .body = "routine Go(Hero):\n  choice \"{a}\" where Pair(a, b):\n    say Pilot: \"x\"\n", .kind = "ChoiceEachPattern" },
        .{ .body = "routine Go(Hero):\n  choice \"{f}\" where CaseFile(Hero, f) and CaseFile(Pilot, g):\n    say Pilot: \"x\"\n", .kind = "ChoiceEachPattern" },
        .{ .body = "routine Go(Hero):\n  choice \"{f}\" where CaseFile(Hero, f):\n    say Pilot: \"x\"\n  choice \"{g}\" where CaseFile(Pilot, g):\n    say Pilot: \"y\"\n", .kind = "ChoiceEachTake" },
        .{ .body = "routine Go(Hero):\n  choice \"{f}\" where CaseFile(Hero, f) take 9:\n    say Pilot: \"x\"\n  choice \"Back\":\n    say Pilot: \"y\"\n", .kind = "DialogueTooLarge" },
        .{ .body = "routine Go(Hero):\n  choice \"Look\" from 2:\n    say Pilot: \"x\"\n", .kind = "ChoiceWindowWithoutMatch" },
        .{ .body = "when CaseFile(Hero, S1):\n  interrupt Hero with:\n    choice \"{f}\" where CaseFile(Hero, f):\n      say Pilot: \"x\"\n", .kind = "ChoiceEachHere" },
    };
    for (cases) |c| {
        const source = try std.mem.concat(testing.allocator, u8, &.{ head, c.body });
        defer testing.allocator.free(source);
        const res = check_source(testing.allocator, source);
        if (res.is_valid or !std.mem.eql(u8, c.kind, res.kind())) {
            std.debug.print("case {s}: got {s} {s}\n", .{ c.body, if (res.is_valid) "valid" else res.kind(), if (res.is_valid) "" else res.message() });
            return error.TestUnexpectedResult;
        }
    }
    // Eight offers and a Back fill the set exactly; a missing `take` is what the set leaves.
    const fits = check_source(testing.allocator, head ++ "routine Go(Hero):\n  choice \"{f}\" where CaseFile(Hero, f) take 8:\n    say Pilot: \"x\"\n  choice \"Back\":\n    say Pilot: \"y\"\n");
    try testing.expect(fits.is_valid);
    const open = check_source(testing.allocator, head ++ "routine Go(Hero):\n  choice \"{f}\" where CaseFile(Hero, f):\n    say Pilot: \"x\"\n  choice \"Back\":\n    say Pilot: \"y\"\n");
    try testing.expect(open.is_valid);
}

test "P74-21 / D-370: pick refuses a bound or doubled variable, a kept or set target, and a stray weight" {
    const testing = std.testing;
    const head = "scene Hall:\n  cast: Hero, Pilot\nprofile \"hall\"\nentity S1\nrelation Zone(z)\nrelation Pair(a, b)\nproperty Weight(z, value)\nproperty Got(who, z)\nkept property Kept(who, z)\nrelation Flag(who, z)\nproperty Name(who, z)\n";
    const Case = struct { body: []const u8, kind: []const u8 };
    const cases = [_]Case{
        .{ .body = "routine Go(Hero):\n  pick z where Pair(z, z) into Got(Hero)\n", .kind = "PickPattern" },
        .{ .body = "routine Go(Hero):\n  pick z where Pair(z, y) into Got(Hero)\n", .kind = "PickPattern" },
        .{ .body = "routine Go(Hero):\n  pick z where Pair(Hero, S1) into Got(Hero)\n", .kind = "PickPattern" },
        .{ .body = "routine Go(Hero):\n  pick z where Zone(z) into Kept(Hero)\n", .kind = "PickIntoKept" },
        .{ .body = "routine Go(Hero):\n  pick z where Zone(z) into Flag(Hero)\n", .kind = "PickTarget" },
        .{ .body = "routine Go(Hero):\n  pick z where Zone(z) weighted by Weight(Hero) into Got(Hero)\n", .kind = "PickWeight" },
        .{ .body = "routine Go(Hero):\n  pick z where Pair(Flag(Hero), z) into Got(Hero)\n", .kind = "PickRead" },
        .{ .body = "on cue Ask(Hero, z):\n  pick z where Zone(z) into Got(Hero)\n", .kind = "PickVariable" },
    };
    for (cases) |c| {
        const source = try std.mem.concat(testing.allocator, u8, &.{ head, c.body });
        defer testing.allocator.free(source);
        const res = check_source(testing.allocator, source);
        if (res.is_valid or !std.mem.eql(u8, c.kind, res.kind())) {
            std.debug.print("case {s}: got {s} {s}\n", .{ c.body, if (res.is_valid) "valid" else res.kind(), if (res.is_valid) "" else res.message() });
            return error.TestUnexpectedResult;
        }
    }
    // A handler's parameter may be the fixed argument, and `pick` stays usable as a name.
    const ok = check_source(testing.allocator, head ++ "on cue Ask(Hero, who):\n  pick z where Pair(who, z) weighted by Weight(z) into Got(who)\n");
    if (!ok.is_valid) std.debug.print("{s}\n", .{ok.message()});
    try testing.expect(ok.is_valid);
}

test "P74-22 / D-371: forget everything about names one thing" {
    const testing = std.testing;
    const refused = check_source(testing.allocator, "scene Hall:\n  cast: Hero, Pilot\nproperty Gold(who, n)\nroutine Go(Hero):\n  forget everything about _\n");
    try testing.expect(!refused.is_valid);
    // `_` is not a name, so the parser refuses it before codegen sees the line.
    try testing.expectEqualStrings("UnexpectedToken", refused.kind());
}

test "P74-23 / D-372: a status line's widest fill counts a negative range's minus sign" {
    const testing = std.testing;
    const head = "entity Hero\nproperty Mood(who, value) from -5 to 5\nscene Hall:\n  cast: Hero\n";
    // 74 columns of text and "-5" fill 76, the most a status line shows; one more is too wide,
    // which a count without the sign would miss.
    const fits = head ++ "status: \"" ++ @as([74]u8, @splat('m')) ++ "{Mood(Hero)}\"\n";
    const wide = head ++ "status: \"" ++ @as([75]u8, @splat('m')) ++ "{Mood(Hero)}\"\n";
    try testing.expect(check_source(testing.allocator, fits).is_valid);
    const refused = check_source(testing.allocator, wide);
    try testing.expect(!refused.is_valid);
    try testing.expectEqualStrings("StatusTooWide", refused.kind());
}

test "P76-07: a title is one row of 1 to 48 characters, given once, and Start keeps its words" {
    const testing = std.testing;
    const hall = "\nscene Hall:\n  cast: Hero\n";
    // Counted in characters, not bytes: 48 of two bytes each.
    const longest = comptime blk: {
        var text: []const u8 = "";
        for (0..48) |_| text = text ++ "é";
        break :blk text;
    };
    inline for (.{ "title \"Signal 47\"", "title \"" ++ longest ++ "\"", "title: none", "phrase MenuContinue: \"\"\nphrase MenuUndo: \"\"" }) |line|
        try testing.expect(check_source(testing.allocator, line ++ hall).is_valid);
    inline for (.{
        "title \"\"",
        "title \"" ++ longest ++ "e\"",
        "title \"Signal\\n47\"",
        "title: some",
        "title Signal",
        "title \"A\"\ntitle \"B\"",
        "title: none\ntitle: none",
        "phrase MenuStart: \"\"",
    }) |line| {
        errdefer std.debug.print("accepted: {s}\n", .{line});
        try testing.expect(!check_source(testing.allocator, line ++ hall).is_valid);
    }
}

test "P76-08: a spelling 2.0 removed is refused where it stands, and the message says what to write" {
    const testing = std.testing;
    const head =
        \\scene Yard:
        \\cast: Hero, Scout
        \\props: Lamp
        \\relation Lit(thing)
        \\relation Held(who, thing)
        \\
    ;
    const Case = struct { source: []const u8, line: u32, column: u32, says: []const u8 };
    const cases = [_]Case{
        .{ .source = "scene: Shed\n", .line = 6, .column = 6, .says = "write 'scene Name:'" },
        .{ .source = "verb Uses(Hero, Lamp):\n  forget Lit(Lamp)\n", .line = 6, .column = 1, .says = "write 'on cue'" },
        .{ .source = "on cue Uses(Hero):\n  remember Held[Hero, Lamp]\n", .line = 7, .column = 16, .says = "write 'Rel(A, B)'" },
        .{ .source = "on cue Uses(Hero):\n  say Scene: \"Light.\"\n", .line = 7, .column = 3, .says = "write 'narrate" },
        .{ .source = "dialogue HeroTalk:\n  say Scene: \"Light.\"\n", .line = 7, .column = 3, .says = "write 'narrate" },
        .{ .source = "on cue Uses(Hero):\n  if !Lit(Lamp):\n    done\n", .line = 7, .column = 6, .says = "write 'not'" },
        .{ .source = "on cue Uses(Hero):\n  if Lamp is !Lit:\n    done\n", .line = 7, .column = 14, .says = "write 'not'" },
        .{ .source = "on cue Uses(Hero) where !Lit(Lamp):\n  done\n", .line = 6, .column = 25, .says = "write 'not'" },
        .{ .source = "on cue Uses(Hero):\n  now Lamp is !Lit\n", .line = 7, .column = 15, .says = "write 'not'" },
        .{ .source = "transition to scene: Yard\n", .line = 6, .column = 20, .says = "write 'transition to scene Name'" },
        .{ .source = "on cue Uses(Hero):\n  transition to scene: Yard\n", .line = 7, .column = 22, .says = "write 'transition to scene Name'" },
        .{ .source = "when currently Lamp is Lit:\n  done\n", .line = 6, .column = 6, .says = "write 'when X is Y'" },
        .{ .source = "when Lamp stops being Lit:\n  done\n", .line = 6, .column = 17, .says = "write 'when X stops Y'" },
        .{ .source = "when Held(Hero, Lamp), Lit(Lamp):\n  done\n", .line = 6, .column = 22, .says = "write 'and'" },
        .{ .source = "on cue Uses(Hero):\n  choice \"Take\" where Lit(Lamp), Held(Hero, Lamp):\n    done\n", .line = 7, .column = 32, .says = "write 'and'" },
        .{ .source = "on cue Uses(Hero):\n  resume watching\n", .line = 7, .column = 3, .says = "write 'done'" },
    };
    for (cases) |case| {
        errdefer std.debug.print("source: {s}\n", .{case.source});
        const source = try std.mem.concat(testing.allocator, u8, &.{ head, case.source });
        defer testing.allocator.free(source);
        const res = check_source(testing.allocator, source);
        try testing.expectEqualStrings("RemovedSpelling", res.kind());
        try testing.expect(std.mem.startsWith(u8, res.message(), "BeSpoke 2.0 removed "));
        try testing.expect(std.mem.indexOf(u8, res.message(), case.says) != null);
        try testing.expectEqual(case.line, res.line);
        try testing.expectEqual(case.column, res.column);
        // The replacement it names is the one `upgrade` writes, and 1.x read the old one.
        try testing.expect(check_reading(testing.allocator, source, null, &reserved_mod.AUTHOR_FACING, .old).is_valid);
    }
}

test "P76-08: a score's while keeps '!', which 1.16 did not warn about" {
    const testing = std.testing;
    try testing.expect(check_source(testing.allocator,
        \\scene Yard:
        \\relation Lit(thing)
        \\score Watch:
        \\  lead "t120 o4 c1 !Calm L e1 !Turn g1"
        \\  bass "o2 L c1" while !Lit(Yard)
        \\  jump Turn to Calm while not Lit(Yard)
        \\  scene Yard
        \\
    ).is_valid);
}

test "D-383: a full warning list counts what it leaves out" {
    const testing = std.testing;
    var src: std.ArrayList(u8) = .empty;
    defer src.deinit(testing.allocator);
    try src.appendSlice(testing.allocator, "scene Yard:\ncast: Hero\non cue Uses(Hero):\n");
    for (0..40) |k| try src.print(testing.allocator, "  walk Hero to Nook{d}\n", .{k});
    const res = check_source(testing.allocator, src.items);
    try testing.expect(res.is_valid);
    try testing.expectEqual(@as(usize, max_check_warnings), res.warning_count);
    try testing.expectEqual(@as(usize, 40 - max_check_warnings), res.warnings_dropped);
}
