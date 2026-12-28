//! The Studio's view of an opened project (P47-01, D-151, D-192): the files the page read from
//! the author's folder, held as raw bytes, and a check of one script against them with the
//! engine's own compiler. The Studio keeps no project state of its own (D-151 item 6): this
//! table lives only while the page is open, and the page refills it from disk on every open.
const std = @import("std");
const bespoke = @import("bespoke");
const compiler = bespoke.compiler;
const png_write = @import("png_write.zig");

const Allocator = std.mem.Allocator;

/// One file of the opened project. `path` is relative to the opened folder, with `/` between
/// parts. Bytes are kept exactly as read; nothing here decodes or rewrites them, which is what
/// lets a save without edits leave every file byte-identical.
pub const File = struct {
    path: []u8,
    bytes: []u8,
};

pub const Project = struct {
    allocator: Allocator,
    files: std.ArrayList(File) = .empty,
    /// The last check, as JSON for the page; see `write_result`.
    result: std.ArrayList(u8) = .empty,
    /// The last built game, as `.bspk` bytes for the play module (P47-06, D-195); empty when
    /// the last build failed.
    package: std.ArrayList(u8) = .empty,
    /// The pixel editor's last answer (P47-02, D-196): a sheet's RGBA pixels from `pixels`, or
    /// PNG bytes from `encode`. `blob_width` and `blob_height` size a sheet.
    blob: std.ArrayList(u8) = .empty,
    blob_width: u32 = 0,
    blob_height: u32 = 0,

    pub fn init(allocator: Allocator) Project {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Project) void {
        self.clear();
        self.files.deinit(self.allocator);
        self.result.deinit(self.allocator);
        self.package.deinit(self.allocator);
        self.blob.deinit(self.allocator);
    }

    pub fn clear(self: *Project) void {
        for (self.files.items) |f| {
            self.allocator.free(f.path);
            self.allocator.free(f.bytes);
        }
        self.files.clearRetainingCapacity();
        self.result.clearRetainingCapacity();
        self.package.clearRetainingCapacity();
        self.blob.clearRetainingCapacity();
    }

    /// Copies `path` and `bytes` in. A second file with the same path replaces the first, so
    /// reloading one file from disk needs no separate call.
    pub fn add(self: *Project, path: []const u8, bytes: []const u8) !void {
        if (!is_clean_path(path)) return error.BadPath;
        const p = try self.allocator.dupe(u8, path);
        errdefer self.allocator.free(p);
        const b = try self.allocator.dupe(u8, bytes);
        errdefer self.allocator.free(b);
        for (self.files.items) |*f| if (std.mem.eql(u8, f.path, path)) {
            self.allocator.free(f.path);
            self.allocator.free(f.bytes);
            f.* = .{ .path = p, .bytes = b };
            return;
        };
        try self.files.append(self.allocator, .{ .path = p, .bytes = b });
    }

    /// Drops `path` from the table; nothing happens when it is not there.
    pub fn remove(self: *Project, path: []const u8) void {
        for (self.files.items, 0..) |f, i| if (std.mem.eql(u8, f.path, path)) {
            self.allocator.free(f.path);
            self.allocator.free(f.bytes);
            _ = self.files.orderedRemove(i);
            return;
        };
    }

    pub fn find(self: *const Project, path: []const u8) ?[]const u8 {
        for (self.files.items) |f| if (std.mem.eql(u8, f.path, path)) return f.bytes;
        return null;
    }

    /// Checks the script at `main_path` with `compiler.check_source_with`, resolving its
    /// includes and images from this table, and leaves the outcome in `result`. Returns
    /// whether the script is valid. A missing main script is reported in the same shape as a
    /// compiler diagnostic, so the page has one way to show every failure.
    pub fn check(self: *Project, main_path: []const u8) !bool {
        self.result.clearRetainingCapacity();
        const source = self.find(main_path) orelse {
            try self.write_missing(main_path);
            return false;
        };
        var reader = Reader{ .project = self, .dir = "" };
        const res = compiler.check_source_with(self.allocator, source, reader.source());
        try self.write_result(main_path, &res);
        return res.is_valid;
    }

    /// Builds the script at `main_path` into a package, as `bespoke compile` does, for the
    /// play window (P47-06, D-195). The check runs first and its JSON lands in `result` either
    /// way, so a script that does not compile reports the same diagnostic the project window
    /// shows; only a valid script reaches the compiler. Returns true with `package` filled.
    pub fn build(self: *Project, main_path: []const u8) !bool {
        self.package.clearRetainingCapacity();
        if (!try self.check(main_path)) return false;
        const source = self.find(main_path).?;
        var world = try bespoke.World.init(self.allocator, bespoke.world.DEFAULT_ARENA_SIZE);
        defer world.deinit();
        var spatial = bespoke.SpatialSystem.init(self.allocator);
        defer spatial.deinit();
        var reader = Reader{ .project = self, .dir = "" };
        var compiled = try compiler.compile_source_with(self.allocator, &world, &spatial, source, reader.source());
        defer compiled.deinit();
        var out: std.Io.Writer.Allocating = .fromArrayList(self.allocator, &self.package);
        defer self.package = out.toArrayList();
        try bespoke.package.save_package(self.allocator, &out.writer, &compiled, &world, &spatial);
        return true;
    }

    /// Lists the art the script at `main_path` declares, as JSON in `result`, for the pixel
    /// editor (P47-02, D-196): each image with the table path of its PNG (empty for inline
    /// rows) and of the script that declares it, its frames, the sprites' and looks' animations,
    /// and the declared palette. A script that does not parse gets the check's JSON instead and
    /// returns false, so the editor shows the same diagnostic the project window does.
    pub fn art(self: *Project, main_path: []const u8) !bool {
        self.result.clearRetainingCapacity();
        const source = self.find(main_path) orelse {
            try self.write_missing(main_path);
            return false;
        };
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        var reader = Reader{ .project = self, .dir = "" };
        const found = compiler.art_sources(arena.allocator(), source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        const dir = "";
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        var buf: [1024]u8 = undefined;
        try w.raw("{\"valid\":true,\"images\":[");
        for (found.images, 0..) |img, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"name\":");
            try w.string(img.name);
            try w.raw(",\"file\":");
            try w.string(if (img.file.len == 0) "" else join_clean(&buf, dir, img.file) orelse "");
            try w.raw(",\"script\":");
            try w.string(if (img.script.len == 0) main_path else join_clean(&buf, dir, img.script) orelse main_path);
            try w.raw(",\"line\":");
            try w.number(img.line);
            inline for (.{ "width", "height", "frame_width", "frame_height" }) |field| {
                try w.raw(",\"" ++ field ++ "\":");
                try w.number(@field(img, field));
            }
            try w.raw("}");
        }
        try w.raw("],\"animations\":[");
        for (found.animations, 0..) |anim, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"owner\":");
            try w.string(anim.owner);
            try w.raw(if (anim.look) ",\"look\":true" else ",\"look\":false");
            try w.raw(",\"image\":");
            try w.number(anim.image);
            try w.raw(",\"anim\":");
            try w.string(@tagName(anim.anim));
            try w.raw(if (anim.mirror) ",\"mirror\":true" else ",\"mirror\":false");
            try w.raw(",\"steps\":[");
            for (anim.steps, 0..) |step, j| {
                if (j > 0) try w.raw(",");
                try w.raw("[");
                try w.number(step.frame);
                try w.raw(",");
                try w.number(step.duration);
                try w.raw("]");
            }
            try w.raw("]}");
        }
        try w.raw("],\"palette\":[");
        for (found.palette, 0..) |c, i| {
            if (i > 0) try w.raw(",");
            try w.rgb(c);
        }
        try w.raw("],\"shades\":[");
        for (found.shades, 0..) |sh, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"name\":");
            try w.string(sh.name);
            try w.raw(",\"percent\":");
            try w.number(sh.percent);
            try w.raw(",\"colours\":[");
            for (sh.colours, 0..) |c, j| {
                if (j > 0) try w.raw(",");
                try w.rgb(c);
            }
            try w.raw("]}");
        }
        try w.raw("],\"palettes\":[");
        for (found.palettes, 0..) |pal, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"name\":");
            try w.string(pal.name);
            try w.raw(",\"over\":");
            try w.number(pal.over);
            try w.raw(",\"recolours\":[");
            for (pal.recolours, 0..) |rc, j| {
                if (j > 0) try w.raw(",");
                try w.raw("{\"from\":");
                try w.rgb(rc.from);
                try w.raw(",\"to\":");
                try w.rgb(rc.to);
                try w.raw("}");
            }
            try w.raw("]}");
        }
        try w.raw("]}");
        return true;
    }

    /// Decodes the PNG at table path `path` with the engine's own reader, the one the compiler
    /// uses, into `blob` as RGBA. False when the table has no such file or it is not a PNG the
    /// engine reads.
    pub fn pixels(self: *Project, path: []const u8) !bool {
        self.blob.clearRetainingCapacity();
        const bytes = self.find(path) orelse return false;
        var rgba = bespoke.png.decode(self.allocator, bytes) catch |err| {
            if (err == error.OutOfMemory) return err;
            return false;
        };
        defer rgba.deinit(self.allocator);
        try self.blob.appendSlice(self.allocator, rgba.pixels);
        self.blob_width = rgba.width;
        self.blob_height = rgba.height;
        return true;
    }

    /// Encodes `rgba` as a PNG into `blob`, read back through the engine's decoder first
    /// (`png_write.encode_checked`). Errors name what was refused.
    pub fn encode(self: *Project, width: u32, height: u32, rgba: []const u8) png_write.Error!void {
        self.blob.clearRetainingCapacity();
        const bytes = try png_write.encode_checked(self.allocator, width, height, rgba);
        defer self.allocator.free(bytes);
        try self.blob.appendSlice(self.allocator, bytes);
    }

    pub const NewImage = struct {
        /// The script that gets the `image` line, a table path.
        script: []const u8,
        /// One word: a letter, then letters, digits, or underscores.
        name: []const u8,
        /// The PNG as the `from` line names it, relative to the main script's folder.
        file: []const u8,
        /// 0 and 0 for a sheet that is one frame.
        frame_width: u32 = 0,
        frame_height: u32 = 0,
        /// The PNG's bytes, kept exactly (an import) or a fresh transparent sheet.
        png: []const u8,
    };

    /// Adds a new image to the project (P47-10, D-197): `img.png` at its table path and one
    /// `image` line in `img.script` after that script's last image declaration, or at its end.
    /// The project is then checked with both; when it does not check, both changes are undone.
    /// `result` holds JSON: `{"added":true,"script":..,"file":..,"line":N}` when kept,
    /// `{"added":false,"refused":".."}` for a request refused before the check, or the check's
    /// own JSON when the compiler refused the result. Returns whether the image was added.
    pub fn add_image(self: *Project, main_path: []const u8, img: NewImage) !bool {
        self.result.clearRetainingCapacity();
        const dir = "";
        var path_buf: [1024]u8 = undefined;
        const refusal: ?[]const u8 = blk: {
            if (!is_image_word(img.name)) break :blk "an image name is one word: a letter, then letters, digits, or underscores";
            if (!beside_script(img.file) or !std.ascii.endsWithIgnoreCase(img.file, ".png")) break :blk "the file is a .png path inside the project, written with / and no ..";
            if ((img.frame_width == 0) != (img.frame_height == 0)) break :blk "frames need both a width and a height";
            if (self.find(img.script) == null) break :blk "the project has no such script";
            break :blk null;
        };
        if (refusal) |why| return self.refuse(why);
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        // Copied out at once: `path_buf` is reused for every join below.
        const png_owned = try a.dupe(u8, join_clean(&path_buf, dir, img.file) orelse return self.refuse("the file's path is too long"));
        if (self.find(png_owned) != null) return self.refuse("a file with that path is already in the project");
        // Names already declared, and where the chosen script's last image ends.
        var reader = Reader{ .project = self, .dir = dir };
        const declared = compiler.art_sources(a, self.find(main_path) orelse return self.refuse("the project has no main script"), reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        var after: u32 = 0; // the script line the new line follows; 0 means the end
        for (declared.images) |existing| {
            if (std.mem.eql(u8, existing.name, img.name)) return self.refuse("the script already declares an image with that name");
            const in_script = if (existing.script.len == 0) main_path else join_clean(&path_buf, dir, existing.script) orelse "";
            if (!std.mem.eql(u8, in_script, img.script)) continue;
            // An inline image's rows follow its line, one per row.
            const last = existing.line + if (existing.file.len == 0) @as(u32, existing.height) else 0;
            after = @max(after, last);
        }
        const old_script = try self.allocator.dupe(u8, self.find(img.script).?);
        defer self.allocator.free(old_script);
        const line_text = if (img.frame_width == 0)
            try std.fmt.allocPrint(a, "image {s} from \"{s}\"", .{ img.name, img.file })
        else
            try std.fmt.allocPrint(a, "image {s} from \"{s}\" frames {d}x{d}", .{ img.name, img.file, img.frame_width, img.frame_height });
        const spliced = try insert_line(a, old_script, after, line_text);
        try self.add(png_owned, img.png);
        try self.add(img.script, spliced.bytes);
        if (!try self.check(main_path)) {
            self.remove(png_owned);
            try self.add(img.script, old_script);
            return false;
        }
        self.result.clearRetainingCapacity();
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        try w.raw("{\"added\":true,\"script\":");
        try w.string(img.script);
        try w.raw(",\"file\":");
        try w.string(png_owned);
        try w.raw(",\"line\":");
        try w.number(spliced.line);
        try w.raw("}");
        return true;
    }

    pub const FrameEdit = struct {
        name: []const u8,
        frame_width: u32,
        frame_height: u32,
        png: []const u8,
    };

    /// Re-slices an existing PNG-backed image (P52-11, D-240): updates the PNG's bytes and rewrites
    /// only the `frames WxH` values on the declaring `image` line, preserving every other byte of
    /// the script and never changing the sheet's pixel size. Both are checked by the compiler; a
    /// refusal restores both and leaves `result` with the refusal or diagnostic.
    pub fn set_image_frames(self: *Project, main_path: []const u8, req: FrameEdit) !bool {
        self.result.clearRetainingCapacity();
        if (req.frame_width == 0 or req.frame_height == 0 or req.frame_width > bespoke.image.MAX_SHEET_SIDE or req.frame_height > bespoke.image.MAX_SHEET_SIDE) {
            return self.refuse_room("frames need a width and height from 1 to 2048");
        }
        const source = self.find(main_path) orelse {
            try self.write_missing(main_path);
            return false;
        };
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const dir = "";
        var reader = Reader{ .project = self, .dir = dir };
        const found = compiler.art_sources(a, source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        var path_buf: [1024]u8 = undefined;
        const existing = for (found.images) |item| {
            if (std.mem.eql(u8, item.name, req.name)) break item;
        } else return self.refuse_room("the script declares no image with that name");
        if (existing.file.len == 0) return self.refuse_room("inline images have no PNG sheet to re-slice");
        const script_path = if (existing.script.len == 0) main_path else try a.dupe(u8, join_clean(&path_buf, dir, existing.script) orelse return self.refuse_room("the script's path is too long"));
        const png_path = try a.dupe(u8, join_clean(&path_buf, dir, existing.file) orelse return self.refuse_room("the file's path is too long"));
        if (existing.width > bespoke.image.MAX_SHEET_SIDE or existing.height > bespoke.image.MAX_SHEET_SIDE) {
            return self.refuse_room("the sheet is larger than 2048 pixels on a side");
        }
        if (existing.width % req.frame_width != 0 or existing.height % req.frame_height != 0) {
            return self.refuse_room("those frame dimensions do not tile the sheet");
        }
        const decoded = bespoke.png.decode(a, req.png) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.refuse_room("the re-sliced PNG is not readable");
        };
        if (decoded.width != existing.width or decoded.height != existing.height) {
            return self.refuse_room("a frame edit cannot change the sheet's pixel size");
        }
        const old_script = try self.allocator.dupe(u8, self.find(script_path) orelse return self.refuse_room("the project has no such script"));
        defer self.allocator.free(old_script);
        const old_png = try self.allocator.dupe(u8, self.find(png_path) orelse return self.refuse_room("the project has no such PNG"));
        defer self.allocator.free(old_png);
        const rewritten = rewrite_image_frames_line(a, old_script, existing.line, req.frame_width, req.frame_height) catch |err| switch (err) {
            error.OutOfMemory => return err,
            else => return self.refuse_room("could not locate the image declaration's frames clause"),
        };
        try self.add(png_path, req.png);
        try self.add(script_path, rewritten);
        if (!try self.check(main_path)) {
            try self.add(png_path, old_png);
            try self.add(script_path, old_script);
            return false;
        }
        self.result.clearRetainingCapacity();
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        try w.raw("{\"written\":true,\"script\":");
        try w.string(script_path);
        try w.raw(",\"file\":");
        try w.string(png_path);
        try w.raw(",\"line\":");
        try w.number(existing.line);
        try w.raw(",\"frame_width\":");
        try w.number(req.frame_width);
        try w.raw(",\"frame_height\":");
        try w.number(req.frame_height);
        try w.raw("}");
        return true;
    }

    /// Lists the scenes of the script at `main_path` for the room editor (P47-03, D-200), as
    /// JSON in `result`: each scene's file and lines, backdrop image, marks and props with their
    /// written and drawn art positions, walkways, exits, areas, grids, and room block, with
    /// whether that block holds a comment. A script that does not parse gets the check's JSON
    /// and returns false.
    pub fn rooms(self: *Project, main_path: []const u8) !bool {
        self.result.clearRetainingCapacity();
        const source = self.find(main_path) orelse {
            try self.write_missing(main_path);
            return false;
        };
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const dir = "";
        var reader = Reader{ .project = self, .dir = dir };
        const scenes = compiler.room_sources(arena.allocator(), source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        var buf: [1024]u8 = undefined;
        try w.raw("{\"valid\":true,\"scenes\":[");
        for (scenes, 0..) |sc, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"name\":");
            try w.string(sc.name);
            try w.raw(",\"declared\":");
            try self.json_lines(&w, &buf, main_path, dir, sc.declared);
            try w.raw("}");
            try w.raw(",\"backdrop\":");
            try w.string(sc.backdrop);
            try w.raw(",\"chained\":");
            try w.raw(if (sc.chained) "true" else "false");
            try w.raw(",\"places\":[");
            for (sc.places, 0..) |pl, j| {
                if (j > 0) try w.raw(",");
                try w.raw("{\"name\":");
                try w.string(pl.name);
                try w.raw(if (pl.prop) ",\"prop\":true" else ",\"prop\":false");
                try w.raw(if (pl.placed) ",\"placed\":true" else ",\"placed\":false");
                try w.raw(if (pl.by_grid) ",\"by_grid\":true" else ",\"by_grid\":false");
                inline for (.{ "x", "y", "drawn_x", "drawn_y" }) |f| {
                    try w.raw(",\"" ++ f ++ "\":");
                    try w.number(@field(pl, f));
                }
                try w.raw("}");
            }
            try w.raw("],\"walkways\":[");
            for (sc.walkways, 0..) |wk, j| {
                if (j > 0) try w.raw(",");
                try w.raw("[");
                try w.string(wk.a);
                try w.raw(",");
                try w.string(wk.b);
                try w.raw("]");
            }
            try w.raw("],\"exits\":[");
            for (sc.exits, 0..) |e, j| {
                if (j > 0) try w.raw(",");
                try w.raw("{\"mark\":");
                try w.string(e.mark);
                try w.raw(",\"to_scene\":");
                try w.string(e.to_scene);
                try w.raw(",\"to_mark\":");
                try w.string(e.to_mark);
                try w.raw("}");
            }
            try w.raw("],\"starts\":[");
            for (sc.starts, 0..) |st, j| {
                if (j > 0) try w.raw(",");
                try w.raw("{\"actor\":");
                try w.string(st.actor);
                try w.raw(",\"mark\":");
                try w.string(st.mark);
                try w.raw("}");
            }
            try w.raw("],\"layers\":[");
            for (sc.layers, 0..) |lr, j| {
                if (j > 0) try w.raw(",");
                try w.raw("{\"kind\":");
                try w.string(switch (lr.kind) {
                    .behind => "behind",
                    .trigger => "trigger",
                    .no_go => "no-go",
                });
                inline for (.{ "r", "g", "b", "y" }) |f| {
                    try w.raw(",\"" ++ f ++ "\":");
                    try w.number(@field(lr, f));
                }
                try w.raw(",\"prop\":");
                try w.string(lr.prop);
                try w.raw("}");
            }
            try w.raw("],\"scale\":");
            if (sc.scale) |scl| {
                try w.raw("{");
                inline for (.{ "far_y", "far_pct", "near_y", "near_pct" }, 0..) |f, k| {
                    try w.raw((if (k > 0) "," else "") ++ "\"" ++ f ++ "\":");
                    try w.number(@field(scl, f));
                }
                try w.raw("}");
            } else try w.raw("null");
            // Walk areas (D-282), each a flat list of corner coordinates.
            try w.raw(",\"walk_areas\":[");
            for (sc.walk_areas, 0..) |poly, j| {
                if (j > 0) try w.raw(",");
                try w.raw("[");
                for (poly, 0..) |pt, k| {
                    if (k > 0) try w.raw(",");
                    try w.number(pt.x);
                    try w.raw(",");
                    try w.number(pt.y);
                }
                try w.raw("]");
            }
            try w.raw("]");
            // Walk areas' rules (D-297), one per walk area: its name and facing ("" for none)
            // and its scale (null for none).
            try w.raw(",\"walk_rules\":[");
            for (sc.walk_rules, 0..) |wr, j| {
                if (j > 0) try w.raw(",");
                try w.raw("{\"name\":");
                try w.string(wr.name);
                try w.raw(",\"facing\":");
                try w.string(wr.facing);
                try w.raw(",\"scale\":");
                if (wr.scale) |scl| {
                    try w.raw("{");
                    inline for (.{ "far_y", "far_pct", "near_y", "near_pct" }, 0..) |fld, k| {
                        try w.raw((if (k > 0) "," else "") ++ "\"" ++ fld ++ "\":");
                        try w.number(@field(scl, fld));
                    }
                    try w.raw("}");
                } else try w.raw("null");
                // Its height (D-309), 0 for the floor.
                try w.raw(",\"height\":");
                try w.number(wr.height);
                try w.raw("}");
            }
            try w.raw("]");
            // Walk-to points (D-295), each a prop, its point, and its facing ("" for none).
            try w.raw(",\"walk_tos\":[");
            for (sc.walk_tos, 0..) |wt, j| {
                if (j > 0) try w.raw(",");
                try w.raw("{\"prop\":");
                try w.string(wt.prop);
                try w.raw(",\"x\":");
                try w.number(wt.x);
                try w.raw(",\"y\":");
                try w.number(wt.y);
                try w.raw(",\"facing\":");
                try w.string(wt.facing);
                try w.raw("}");
            }
            try w.raw("]");
            try w.raw(",\"areas\":[");
            for (sc.areas, 0..) |ar, j| {
                if (j > 0) try w.raw(",");
                try w.raw("{\"prop\":");
                try w.string(ar.prop);
                inline for (.{ "x", "y", "w", "h" }) |f| {
                    try w.raw(",\"" ++ f ++ "\":");
                    try w.number(@field(ar, f));
                }
                try w.raw(if (ar.in_block) ",\"in_block\":true}" else ",\"in_block\":false}");
            }
            try w.raw("],\"grids\":[");
            for (sc.grids, 0..) |g, j| {
                if (j > 0) try w.raw(",");
                try w.raw("{\"name\":");
                try w.string(g.name);
                inline for (.{ "width", "height", "cell", "origin_x", "origin_y", "burn", "spread", "dissipate", "flow" }) |f| {
                    try w.raw(",\"" ++ f ++ "\":");
                    try w.number(@field(g, f));
                }
                try w.raw(",\"places\":[");
                for (g.places, 0..) |gp, k| {
                    if (k > 0) try w.raw(",");
                    try w.raw("{\"mark\":");
                    try w.string(gp.mark);
                    try w.raw(",\"x\":");
                    try w.number(gp.x);
                    try w.raw(",\"y\":");
                    try w.number(gp.y);
                    try w.raw("}");
                }
                try w.raw("],\"block\":");
                try self.json_lines(&w, &buf, main_path, dir, g.block);
                const gpath = table_script(&buf, main_path, dir, g.block.script);
                try w.raw(if (has_comment(self.find(gpath) orelse "", g.block.line, g.block.end_line)) ",\"comments\":true}" else ",\"comments\":false}");
                try w.raw(",\"rects\":[");
                for (g.rects, 0..) |r, k| {
                    if (k > 0) try w.raw(",");
                    try w.raw("{\"attribute\":");
                    try w.string(r.attribute);
                    inline for (.{ "x", "y", "width", "height" }) |f| {
                        try w.raw(",\"" ++ f ++ "\":");
                        try w.number(@field(r, f));
                    }
                    try w.raw("}");
                }
                try w.raw("]}");
            }
            try w.raw("],\"block\":");
            if (sc.block) |b| {
                try self.json_lines(&w, &buf, main_path, dir, b);
                const path = table_script(&buf, main_path, dir, b.script);
                // `json_lines` leaves its object open, so the block adds whether it has comments.
                try w.raw(if (has_comment(self.find(path) orelse "", b.line, b.end_line)) ",\"comments\":true}" else ",\"comments\":false}");
            } else try w.raw("null");
            try w.raw("}");
        }
        try w.raw("]}");
        return true;
    }

    /// Writes `lines` as an object without its closing brace, so a caller can add fields.
    fn json_lines(self: *Project, w: *Json, buf: []u8, main_path: []const u8, dir: []const u8, lines: compiler.ScriptLines) !void {
        _ = self;
        try w.raw("{\"script\":");
        try w.string(table_script(buf, main_path, dir, lines.script));
        try w.raw(",\"line\":");
        try w.number(lines.line);
        try w.raw(",\"end_line\":");
        try w.number(lines.end_line);
    }

    /// A layout edit as the page sends it: one record per line, fields split by tabs, which no
    /// name can hold. `scene<TAB>Name` first. A `room` record asks for the room block, followed
    /// by `mark`/`prop<TAB>Name<TAB>x<TAB>y`, `area<TAB>Prop<TAB>x<TAB>y<TAB>w<TAB>h`,
    /// `walkway<TAB>A<TAB>B`, and `exit<TAB>Mark<TAB>Scene<TAB>Mark`, written in that order
    /// (P47-03, D-200). A `grid<TAB>Name` record asks for the grid block, with
    /// `size<TAB>W<TAB>H`, `cell<TAB>N`, `origin<TAB>X<TAB>Y`, `rate<TAB>burn|spread|dissipate|flow<TAB>N`,
    /// `set<TAB>attribute<TAB>x<TAB>y` once per set cell, and `place<TAB>Mark<TAB>x<TAB>y`
    /// (P47-12, D-201). Plain records keep a JSON reader, about 45 KB, out of the module.
    const GRID_ATTRIBUTES = [_][]const u8{ "flammable", "liquid", "blocking", "burning", "smoke" };
    const RATES = [_][]const u8{ "burn", "spread", "dissipate", "flow" };

    const GridEdit = struct {
        name: []const u8,
        width: u32 = 0,
        height: u32 = 0,
        cell: u32 = 0,
        origin_x: i32 = 0,
        origin_y: i32 = 0,
        rates: [4]u32 = .{ 0, 0, 0, 0 },
        cells: std.ArrayList(struct { attribute: usize, x: u32, y: u32 }) = .empty,
        places: std.ArrayList([]const u8) = .empty,
    };

    const RoomEdit = struct {
        scene: []const u8 = "",
        room: bool = false,
        /// The room block's lines after its header, already in the language.
        lines: std.ArrayList([]const u8) = .empty,
        grid: ?GridEdit = null,
    };

    fn parse_room_edit(a: Allocator, text: []const u8) !?RoomEdit {
        var edit = RoomEdit{};
        var records = std.mem.splitScalar(u8, text, '\n');
        while (records.next()) |record| {
            if (record.len == 0) continue;
            // A walk area (D-282) brings up to 32 corners, two fields each, after its kind.
            var f: [1 + 2 * bespoke.image.MAX_WALK_POINTS][]const u8 = undefined;
            var n: usize = 0;
            var fields = std.mem.splitScalar(u8, record, '\t');
            while (fields.next()) |field| {
                if (n == f.len) return null;
                f[n] = field;
                n += 1;
            }
            const kind = f[0];
            const num = struct {
                fn of(t: []const u8) ?u32 {
                    return std.fmt.parseInt(u32, t, 10) catch null;
                }
            }.of;
            const is = struct {
                fn of(k: []const u8, want: []const u8) bool {
                    return std.mem.eql(u8, k, want);
                }
            }.of;
            if (is(kind, "scene") and n == 2) {
                edit.scene = f[1];
            } else if (is(kind, "room") and n == 1) {
                edit.room = true;
            } else if ((is(kind, "mark") or is(kind, "prop")) and n == 4) {
                const x = num(f[2]) orelse return null;
                const y = num(f[3]) orelse return null;
                edit.room = true;
                try edit.lines.append(a, try std.fmt.allocPrint(a, "  {s} {s} at {d} {d}", .{ kind, try room_name(a, f[1]), x, y }));
            } else if (is(kind, "area") and n == 6) {
                var v: [4]u32 = undefined;
                for (&v, f[2..6]) |*out, t| out.* = num(t) orelse return null;
                edit.room = true;
                try edit.lines.append(a, try std.fmt.allocPrint(a, "  area {s}: {d} {d} {d} {d}", .{ try room_name(a, f[1]), v[0], v[1], v[2], v[3] }));
            } else if (is(kind, "walkway") and n == 3) {
                edit.room = true;
                try edit.lines.append(a, try std.fmt.allocPrint(a, "  walkway {s} to {s}", .{ try room_name(a, f[1]), try room_name(a, f[2]) }));
            } else if (is(kind, "exit") and n == 4) {
                edit.room = true;
                try edit.lines.append(a, try std.fmt.allocPrint(a, "  exit {s} to {s} at {s}", .{ try room_name(a, f[1]), try room_name(a, f[2]), try room_name(a, f[3]) }));
            } else if (is(kind, "start") and n == 3) {
                edit.room = true;
                try edit.lines.append(a, try std.fmt.allocPrint(a, "  start {s} at {s}", .{ try room_name(a, f[1]), try room_name(a, f[2]) }));
            } else if (is(kind, "scale") and n == 5) {
                // The scaler (D-280), which the editor keeps as written.
                var v: [4]u32 = undefined;
                for (&v, f[1..5]) |*out, t| out.* = num(t) orelse return null;
                edit.room = true;
                try edit.lines.append(a, try std.fmt.allocPrint(a, "  scale {d} at {d} to {d} at {d}", .{ v[1], v[0], v[3], v[2] }));
            } else if (is(kind, "walk") and n >= 7 and n % 2 == 1) {
                // A walk area (D-282), which the editor keeps as written.
                var line: std.ArrayListUnmanaged(u8) = .empty;
                try line.appendSlice(a, "  walk area");
                var k: usize = 1;
                while (k < n) : (k += 2) {
                    const x = num(f[k]) orelse return null;
                    const y = num(f[k + 1]) orelse return null;
                    try line.print(a, "{s} {d} {d}", .{ if (k > 1) "," else "", x, y });
                }
                edit.room = true;
                try edit.lines.append(a, line.items);
            } else if (is(kind, "walkx") and (n == 3 or n == 7)) {
                // A walk area's name, facing, and scale (D-297), kept as written: it follows
                // the `walk` record it belongs to.
                const items = edit.lines.items;
                if (items.len == 0 or !std.mem.startsWith(u8, items[items.len - 1], "  walk area ")) return null;
                const last = items[items.len - 1];
                var line: std.ArrayListUnmanaged(u8) = .empty;
                if (f[1].len > 0) {
                    if (!is_image_word(f[1])) return null;
                    try line.print(a, "  walk area {s}:{s}", .{ f[1], last["  walk area".len..] });
                } else try line.appendSlice(a, last);
                if (f[2].len > 0) {
                    if (bespoke.image.Direction.from_entity_name(f[2]) == null) return null;
                    try line.print(a, " facing {s}", .{f[2]});
                }
                if (n == 7) {
                    var v: [4]u32 = undefined;
                    for (&v, f[3..7]) |*out, t| out.* = num(t) orelse return null;
                    try line.print(a, " scale {d} at {d} to {d} at {d}", .{ v[1], v[0], v[3], v[2] });
                }
                items[items.len - 1] = line.items;
            } else if (is(kind, "walkh") and n == 2) {
                // A walk area's height (D-309), kept as written: it follows the `walk` record it
                // belongs to and any `walkx` after it, since it ends the line.
                const items = edit.lines.items;
                if (items.len == 0 or !std.mem.startsWith(u8, items[items.len - 1], "  walk area ")) return null;
                const height = std.fmt.parseInt(i16, f[1], 10) catch return null;
                if (height < bespoke.height.MIN_HEIGHT or height > bespoke.height.MAX_HEIGHT) return null;
                items[items.len - 1] = try std.fmt.allocPrint(a, "{s} height {d}", .{ items[items.len - 1], height });
            } else if (is(kind, "walkto") and (n == 4 or n == 5)) {
                // A walk-to point (D-295), which the editor keeps as written.
                const x = num(f[2]) orelse return null;
                const y = num(f[3]) orelse return null;
                if (n == 5 and bespoke.image.Direction.from_entity_name(f[4]) == null) return null;
                edit.room = true;
                try edit.lines.append(a, if (n == 5)
                    try std.fmt.allocPrint(a, "  walk to {s} at {d} {d} facing {s}", .{ try room_name(a, f[1]), x, y, f[4] })
                else
                    try std.fmt.allocPrint(a, "  walk to {s} at {d} {d}", .{ try room_name(a, f[1]), x, y }));
            } else if ((is(kind, "behind") and n == 5) or (is(kind, "trigger") and n == 5) or (is(kind, "no-go") and n == 4)) {
                // Layer colour lines (D-279), which the editor keeps as written.
                var rgb: [3]u32 = undefined;
                for (&rgb, f[1..4]) |*out, t| {
                    out.* = num(t) orelse return null;
                    if (out.* > 255) return null;
                }
                edit.room = true;
                const line = if (is(kind, "behind"))
                    try std.fmt.allocPrint(a, "  behind {d} {d} {d} at {d}", .{ rgb[0], rgb[1], rgb[2], num(f[4]) orelse return null })
                else if (is(kind, "trigger"))
                    try std.fmt.allocPrint(a, "  trigger {d} {d} {d}: {s}", .{ rgb[0], rgb[1], rgb[2], try room_name(a, f[4]) })
                else
                    try std.fmt.allocPrint(a, "  no-go {d} {d} {d}", .{ rgb[0], rgb[1], rgb[2] });
                try edit.lines.append(a, line);
            } else if (is(kind, "grid") and n == 2) {
                if (edit.grid != null or !is_image_word(f[1])) return null;
                edit.grid = .{ .name = f[1] };
            } else if (edit.grid) |*g| {
                if (is(kind, "size") and n == 3) {
                    g.width = num(f[1]) orelse return null;
                    g.height = num(f[2]) orelse return null;
                } else if (is(kind, "cell") and n == 2) {
                    g.cell = num(f[1]) orelse return null;
                } else if (is(kind, "origin") and n == 3) {
                    g.origin_x = std.fmt.parseInt(i32, f[1], 10) catch return null;
                    g.origin_y = std.fmt.parseInt(i32, f[2], 10) catch return null;
                } else if (is(kind, "rate") and n == 3) {
                    const i = for (RATES, 0..) |r, k| {
                        if (is(f[1], r)) break k;
                    } else return null;
                    g.rates[i] = num(f[2]) orelse return null;
                } else if (is(kind, "set") and n == 4) {
                    const i = for (GRID_ATTRIBUTES, 0..) |r, k| {
                        if (is(f[1], r)) break k;
                    } else return null;
                    try g.cells.append(a, .{ .attribute = i, .x = num(f[2]) orelse return null, .y = num(f[3]) orelse return null });
                } else if (is(kind, "place") and n == 4) {
                    try g.places.append(a, try std.fmt.allocPrint(a, "  place {s} {d} {d}", .{ try atom_name(a, f[1]), num(f[2]) orelse return null, num(f[3]) orelse return null }));
                } else return null;
            } else return null;
        }
        if (edit.scene.len == 0 or (!edit.room and edit.grid == null)) return null;
        if (edit.grid) |g| if (g.width == 0 or g.height == 0 or g.cell == 0) return null;
        return edit;
    }

    /// The grid block's lines (D-201): geometry, the rates that are set, each attribute's cells
    /// as merged rectangles in a fixed order, then the `place` lines.
    fn grid_lines(a: Allocator, scene: []const u8, g: GridEdit) !std.ArrayList([]const u8) {
        var lines: std.ArrayList([]const u8) = .empty;
        try lines.append(a, try std.fmt.allocPrint(a, "grid {s} in {s}:", .{ g.name, try atom_name(a, scene) }));
        try lines.append(a, try std.fmt.allocPrint(a, "  size {d} {d}", .{ g.width, g.height }));
        try lines.append(a, try std.fmt.allocPrint(a, "  cell {d}", .{g.cell}));
        if (g.origin_x != 0 or g.origin_y != 0) try lines.append(a, try std.fmt.allocPrint(a, "  origin {d} {d}", .{ g.origin_x, g.origin_y }));
        for (RATES, g.rates) |name, v| if (v != 0) try lines.append(a, try std.fmt.allocPrint(a, "  {s} {d}", .{ name, v }));
        const count = @as(usize, g.width) * g.height;
        if (count > 4096) return error.GridTooLarge;
        const set = try a.alloc(bool, count);
        const used = try a.alloc(bool, count);
        for (GRID_ATTRIBUTES, 0..) |name, attribute| {
            @memset(set, false);
            @memset(used, false);
            for (g.cells.items) |c| if (c.attribute == attribute and c.x < g.width and c.y < g.height) {
                set[@as(usize, c.y) * g.width + c.x] = true;
            };
            for (merge_rects(g.width, g.height, set, used, a) catch return error.OutOfMemory) |r| {
                if (r.w == 1 and r.h == 1)
                    try lines.append(a, try std.fmt.allocPrint(a, "  {s} {d} {d}", .{ name, r.x, r.y }))
                else
                    try lines.append(a, try std.fmt.allocPrint(a, "  {s} {d} {d} {d} {d}", .{ name, r.x, r.y, r.w, r.h }));
            }
        }
        try lines.appendSlice(a, g.places.items);
        return lines;
    }

    /// One splice: replace lines `from` to `to`, or insert after line `from` (a blank line
    /// first when `blank`), in the script at table path `path`.
    const Edit = struct { path: []const u8, from: u32, to: u32 = 0, insert: bool, blank: bool = true, order: u8 = 0, lines: []const []const u8 };

    /// Applies `edits` and checks the project once (D-197 item 4): later lines first, so earlier
    /// line numbers still hold, and at one line in `order`. When the project does not check,
    /// every touched script is put back and the check's JSON is left in `result`; otherwise
    /// `result` names the scripts written.
    fn apply_edits(self: *Project, a: Allocator, main_path: []const u8, edits: []Edit) !bool {
        std.mem.sort(Edit, edits, {}, struct {
            fn before(_: void, x: Edit, y: Edit) bool {
                const c = std.mem.order(u8, x.path, y.path);
                if (c != .eq) return c == .lt;
                if (x.from != y.from) return x.from > y.from;
                return x.order < y.order;
            }
        }.before);
        var saved: std.ArrayList(struct { path: []const u8, bytes: []u8 }) = .empty;
        defer for (saved.items) |sv| self.allocator.free(sv.bytes);
        for (edits) |e| {
            const now = self.find(e.path) orelse {
                for (saved.items) |sv| try self.add(sv.path, sv.bytes);
                return self.refuse_room("the script is not in the project");
            };
            const seen = for (saved.items) |sv| {
                if (std.mem.eql(u8, sv.path, e.path)) break true;
            } else false;
            if (!seen) try saved.append(a, .{ .path = e.path, .bytes = try self.allocator.dupe(u8, now) });
            const spliced = if (!e.insert)
                try replace_lines(a, now, e.from, e.to, e.lines)
            else if (e.blank)
                try insert_block(a, now, e.from, e.lines)
            else
                try insert_lines(a, now, e.from, e.lines);
            try self.add(e.path, spliced.bytes);
        }
        if (!try self.check(main_path)) {
            for (saved.items) |sv| try self.add(sv.path, sv.bytes);
            return false;
        }
        self.result.clearRetainingCapacity();
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        try w.raw("{\"written\":true,\"scripts\":[");
        for (saved.items, 0..) |sv, i| {
            if (i > 0) try w.raw(",");
            try w.string(sv.path);
        }
        try w.raw("],\"script\":");
        try w.string(saved.items[0].path);
        try w.raw("}");
        return true;
    }

    /// Writes one scene's room block, grid block, or both from `request` (`RoomEdit`), P47-03,
    /// P47-12, D-200, D-201: each block is rewritten whole where it stands, or a first one goes
    /// after the scene's room block (a grid) or `scene` block, in that file's line endings.
    /// Both are checked together; when the project does not check, every touched script is put
    /// back. `result` holds `{"written":true,"script":..}` naming the last script written,
    /// `{"written":false,"refused":".."}` for a request refused before the check, or the
    /// check's JSON.
    pub fn write_room(self: *Project, main_path: []const u8, request: []const u8) !bool {
        self.result.clearRetainingCapacity();
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const edit = (try parse_room_edit(a, request)) orelse
            return self.refuse_room("the room edit is not one the Studio understands");
        const source = self.find(main_path) orelse return self.refuse_room("the project has no main script");
        const dir = "";
        var reader = Reader{ .project = self, .dir = dir };
        const scenes = compiler.room_sources(a, source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        const scene = for (scenes) |sc| {
            if (std.mem.eql(u8, sc.name, edit.scene)) break sc;
        } else return self.refuse_room("the script declares no such scene with 'scene <Name>:'");

        var buf: [1024]u8 = undefined;
        var edits: std.ArrayList(Edit) = .empty;
        if (edit.room) {
            const target = scene.block orelse scene.declared;
            const path = try a.dupe(u8, table_script(&buf, main_path, dir, target.script));
            var lines: std.ArrayList([]const u8) = .empty;
            // A block with no lines is no block: every mark is placed by the grid.
            if (edit.lines.items.len > 0) {
                try lines.append(a, try std.fmt.allocPrint(a, "room {s}:", .{try room_name(a, scene.name)}));
                try lines.appendSlice(a, edit.lines.items);
            }
            if (scene.block) |b| {
                try edits.append(a, .{ .path = path, .from = b.line, .to = b.end_line, .insert = false, .order = 1, .lines = lines.items });
            } else if (lines.items.len > 0) {
                try edits.append(a, .{ .path = path, .from = scene.declared.end_line, .to = 0, .insert = true, .order = 1, .lines = lines.items });
            }
        }
        if (edit.grid) |g| {
            const lines = grid_lines(a, scene.name, g) catch |err| switch (err) {
                error.GridTooLarge => return self.refuse_room("a grid holds at most 4096 cells"),
                else => return err,
            };
            if (scene.grids.len > 0) {
                const b = scene.grids[0].block;
                const path = try a.dupe(u8, table_script(&buf, main_path, dir, b.script));
                try edits.append(a, .{ .path = path, .from = b.line, .to = b.end_line, .insert = false, .order = 0, .lines = lines.items });
            } else {
                // After the room block as it stands, else after the scene block; a room block
                // added in this same edit goes in at that point too, so the grid is applied
                // first and the room block lands above it.
                const after = scene.block orelse scene.declared;
                const path = try a.dupe(u8, table_script(&buf, main_path, dir, after.script));
                try edits.append(a, .{ .path = path, .from = after.end_line, .to = 0, .insert = true, .order = 0, .lines = lines.items });
            }
        }
        if (edits.items.len == 0) return self.refuse_room("the edit changes nothing");
        return self.apply_edits(a, main_path, edits.items);
    }

    /// Lists what the cast editor edits (P47-05, D-202) as JSON in `result`: scenes with their
    /// lists, display names, axes, starting values, and each routine and cue handler, every one
    /// with its script and line. A script that does not parse gets the check's JSON and false.
    pub fn cast(self: *Project, main_path: []const u8) !bool {
        self.result.clearRetainingCapacity();
        const source = self.find(main_path) orelse {
            try self.write_missing(main_path);
            return false;
        };
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const dir = "";
        var reader = Reader{ .project = self, .dir = dir };
        const c = compiler.cast_sources(arena.allocator(), source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        var buf: [1024]u8 = undefined;
        const at = struct {
            fn write(p: *Project, jw: *Json, b: []u8, m: []const u8, d: []const u8, l: compiler.ScriptLines) !void {
                try p.json_lines(jw, b, m, d, l);
                try jw.raw("}");
            }
        }.write;
        const list = struct {
            fn write(jw: *Json, names: []const []const u8) !void {
                try jw.raw("[");
                for (names, 0..) |n, i| {
                    if (i > 0) try jw.raw(",");
                    try jw.string(n);
                }
                try jw.raw("]");
            }
        }.write;
        try w.raw("{\"valid\":true,\"scenes\":[");
        for (c.scenes, 0..) |sc, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"name\":");
            try w.string(sc.name);
            try w.raw(",\"declared\":");
            try at(self, &w, &buf, main_path, dir, sc.declared);
            try w.raw(",\"cast\":");
            try list(&w, sc.cast);
            try w.raw(",\"props\":");
            try list(&w, sc.props);
            try w.raw(",\"marks\":");
            try list(&w, sc.marks);
            try w.raw(if (sc.room_block != null) ",\"room_block\":true}" else ",\"room_block\":false}");
        }
        try w.raw("],\"names\":[");
        for (c.names, 0..) |n, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"entity\":");
            try w.string(n.entity);
            try w.raw(",\"text\":");
            try w.string(n.text);
            try w.raw(",\"at\":");
            try at(self, &w, &buf, main_path, dir, n.at);
            try w.raw("}");
        }
        try w.raw("],\"axes\":[");
        for (c.axes, 0..) |ax, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"name\":");
            try w.string(ax.name);
            try w.raw(",\"low\":");
            try w.string(ax.low);
            try w.raw(",\"high\":");
            try w.string(ax.high);
            try w.raw(",\"at\":");
            try at(self, &w, &buf, main_path, dir, ax.at);
            try w.raw("}");
        }
        try w.raw("],\"values\":[");
        for (c.values, 0..) |v, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"axis\":");
            try w.string(v.axis);
            try w.raw(",\"character\":");
            try w.string(v.character);
            try w.raw(",\"value\":");
            try w.number(v.value);
            try w.raw(",\"at\":");
            try at(self, &w, &buf, main_path, dir, v.at);
            try w.raw("}");
        }
        try w.raw("],\"code\":[");
        for (c.code, 0..) |k, i| {
            if (i > 0) try w.raw(",");
            try w.raw(if (k.handler) "{\"handler\":true,\"name\":" else "{\"handler\":false,\"name\":");
            try w.string(k.name);
            try w.raw(",\"actor\":");
            try w.string(k.actor);
            try w.raw(",\"at\":");
            try at(self, &w, &buf, main_path, dir, k.at);
            try w.raw("}");
        }
        try w.raw("],\"party\":");
        try list(&w, c.party);
        try w.raw(",\"verbsets\":[");
        for (c.verbsets, 0..) |vs, vi| {
            if (vi > 0) try w.raw(",");
            try w.raw("{\"name\":");
            try w.string(vs.name);
            try w.raw(",\"verbs\":[");
            for (vs.verbs, 0..) |v, j| {
                if (j > 0) try w.raw(",");
                try w.raw("{\"cue\":");
                try w.string(v.cue);
                try w.raw(",\"label\":");
                try w.string(v.label);
                try w.raw(",\"word\":");
                try w.string(v.word);
                try w.raw(if (v.at_range) ",\"at_range\":true}" else ",\"at_range\":false}");
            }
            try w.raw("]}");
        }
        try w.raw("]}");
        return true;
    }

    /// Writes one cast edit (P47-05, D-202), a single tab-separated record:
    /// `add<TAB>Scene<TAB>cast|props|marks<TAB>Name` adds a list line at the end of the scene's
    /// block (and the name's room-block line at its default spot when the scene has one),
    /// `name<TAB>Thing<TAB>Text` sets a display name (an empty text removes the line),
    /// `axis<TAB>Virtue<TAB>Low<TAB>High` declares an axis or changes its poles, and
    /// `value<TAB>Axis<TAB>Character<TAB>N` sets a starting value. Each changes or adds one line
    /// of a script (two for a placed name), and is checked before it is kept.
    pub fn write_cast(self: *Project, main_path: []const u8, record: []const u8) !bool {
        self.result.clearRetainingCapacity();
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        var f: [5][]const u8 = undefined;
        var n: usize = 0;
        var fields = std.mem.splitScalar(u8, std.mem.trimEnd(u8, record, "\n"), '\t');
        while (fields.next()) |field| {
            if (n == f.len) return self.refuse_room("the cast edit is not one the Studio understands");
            f[n] = field;
            n += 1;
        }
        const source = self.find(main_path) orelse return self.refuse_room("the project has no main script");
        const dir = "";
        var reader = Reader{ .project = self, .dir = dir };
        const c = compiler.cast_sources(a, source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        var buf: [1024]u8 = undefined;
        const path_of = struct {
            fn of(al: Allocator, b: []u8, m: []const u8, d: []const u8, script: []const u8) ![]const u8 {
                return al.dupe(u8, table_script(b, m, d, script));
            }
        }.of;
        var edits: std.ArrayList(Edit) = .empty;
        const kind = if (n > 0) f[0] else "";
        if (std.mem.eql(u8, kind, "add") and n == 4) {
            const sc = for (c.scenes) |x| {
                if (std.mem.eql(u8, x.name, f[1])) break x;
            } else return self.refuse_room("the script declares no such scene with 'scene <Name>:'");
            const list = f[2];
            if (!(std.mem.eql(u8, list, "cast") or std.mem.eql(u8, list, "props") or std.mem.eql(u8, list, "marks")))
                return self.refuse_room("a name goes in a scene's cast, props, or marks");
            const name = std.mem.trim(u8, f[3], " ");
            if (name.len == 0) return self.refuse_room("the name is empty");
            const line = try a.dupe(u8, try std.fmt.allocPrint(a, "  {s}: {s}", .{ list, try room_name(a, name) }));
            try edits.append(a, .{ .path = try path_of(a, &buf, main_path, dir, sc.declared.script), .from = sc.declared.end_line, .insert = true, .blank = false, .lines = try a.dupe([]const u8, &.{line}) });
            // A scene with a room block places everything it lists (D-199 item 4), so a new
            // mark or prop gets its line there, at the spot it would have had without one.
            if (sc.room_block) |rb| if (!std.mem.eql(u8, list, "cast")) {
                const prop = std.mem.eql(u8, list, "props");
                const count = (if (prop) sc.props.len else sc.marks.len) + 1;
                const idx = count - 1;
                const world: bespoke.spatial.Point2D = if (prop)
                    .{ .x = 10 + compiler.codegen.stage_x(idx, count), .y = -6 }
                else
                    .{ .x = compiler.codegen.stage_x(idx, count), .y = 0 };
                const spot = bespoke.spatial.world_to_art(world);
                const room_line = try std.fmt.allocPrint(a, "  {s} {s} at {d} {d}", .{ if (prop) "prop" else "mark", try room_name(a, name), spot.x, spot.y });
                try edits.append(a, .{ .path = try path_of(a, &buf, main_path, dir, rb.script), .from = rb.end_line, .insert = true, .blank = false, .order = 1, .lines = try a.dupe([]const u8, &.{room_line}) });
            };
        } else if (std.mem.eql(u8, kind, "name") and n == 3) {
            const thing = f[1];
            const text = f[2];
            if (std.mem.indexOfScalar(u8, text, '"') != null) return self.refuse_room("a display name cannot hold a double quote");
            const existing = for (c.names) |x| {
                if (std.mem.eql(u8, x.entity, thing)) break x;
            } else null;
            const line = try std.fmt.allocPrint(a, "name {s}: \"{s}\"", .{ try room_name(a, thing), text });
            if (existing) |x| {
                const path = try path_of(a, &buf, main_path, dir, x.at.script);
                if (x.in_header) {
                    // A scene's own name lives in its header (D-216): rewrite the quoted text in
                    // that line, or drop it, and keep the rest of the header.
                    const file = self.find(path) orelse return self.refuse_room("the scene's script is not open");
                    const header = text_of_line(file, x.at.line);
                    const close = std.mem.lastIndexOfScalar(u8, header, '"') orelse return self.refuse_room("the scene's header has no name to change");
                    const open = std.mem.lastIndexOfScalar(u8, header[0..close], '"') orelse return self.refuse_room("the scene's header has no name to change");
                    const kept = std.mem.trimEnd(u8, header[0..open], " ");
                    const rewritten = if (text.len == 0) try a.dupe(u8, kept) else try std.fmt.allocPrint(a, "{s} \"{s}\"", .{ kept, text });
                    try edits.append(a, .{ .path = path, .from = x.at.line, .to = x.at.line, .insert = false, .lines = try a.dupe([]const u8, &.{rewritten}) });
                } else {
                    const lines: []const []const u8 = if (text.len == 0) &.{} else try a.dupe([]const u8, &.{line});
                    try edits.append(a, .{ .path = path, .from = x.at.line, .to = x.at.line, .insert = false, .lines = lines });
                }
            } else {
                if (text.len == 0) return self.refuse_room("the thing has no display name to remove");
                // After the block of the first scene that lists it, else at the main script's end.
                const sc = for (c.scenes) |x| {
                    if (listed(x, thing)) break x;
                } else null;
                if (sc) |x| {
                    try edits.append(a, .{ .path = try path_of(a, &buf, main_path, dir, x.declared.script), .from = x.declared.end_line, .insert = true, .blank = false, .lines = try a.dupe([]const u8, &.{line}) });
                } else try edits.append(a, .{ .path = main_path, .from = line_count(source), .insert = true, .blank = false, .lines = try a.dupe([]const u8, &.{line}) });
            }
        } else if (std.mem.eql(u8, kind, "axis") and n == 4) {
            if (!is_image_word(f[1])) return self.refuse_room("an axis is one word: a letter, then letters, digits, or underscores");
            const line = try std.fmt.allocPrint(a, "axis {s} between {s} and {s}", .{ f[1], try pole_name(a, f[2]), try pole_name(a, f[3]) });
            const existing = for (c.axes) |x| {
                if (std.mem.eql(u8, x.name, f[1])) break x;
            } else null;
            if (existing) |x| {
                // Only the `axis` line: its `drift step` lines below stay as written.
                try edits.append(a, .{ .path = try path_of(a, &buf, main_path, dir, x.at.script), .from = x.at.line, .to = x.at.line, .insert = false, .lines = try a.dupe([]const u8, &.{line}) });
            } else if (c.axes.len > 0) {
                const last = c.axes[c.axes.len - 1];
                try edits.append(a, .{ .path = try path_of(a, &buf, main_path, dir, last.at.script), .from = last.at.end_line, .insert = true, .blank = false, .lines = try a.dupe([]const u8, &.{line}) });
            } else try edits.append(a, .{ .path = main_path, .from = line_count(source), .insert = true, .lines = try a.dupe([]const u8, &.{line}) });
        } else if (std.mem.eql(u8, kind, "value") and n == 4) {
            const v = std.fmt.parseInt(i32, f[3], 10) catch return self.refuse_room("a value is a whole number from -10 to 10");
            if (v < -10 or v > 10) return self.refuse_room("a value is a whole number from -10 to 10");
            const ax = for (c.axes) |x| {
                if (std.mem.eql(u8, x.name, f[1])) break x;
            } else return self.refuse_room("the script declares no such axis");
            const line = try std.fmt.allocPrint(a, "remember {s}({s}, {d})", .{ ax.name, try atom_name(a, f[2]), v });
            const existing = for (c.values) |x| {
                if (std.mem.eql(u8, x.axis, ax.name) and std.mem.eql(u8, x.character, f[2])) break x;
            } else null;
            if (existing) |x| {
                try edits.append(a, .{ .path = try path_of(a, &buf, main_path, dir, x.at.script), .from = x.at.line, .to = x.at.line, .insert = false, .lines = try a.dupe([]const u8, &.{line}) });
            } else try edits.append(a, .{ .path = try path_of(a, &buf, main_path, dir, ax.at.script), .from = ax.at.end_line, .insert = true, .blank = false, .lines = try a.dupe([]const u8, &.{line}) });
        } else return self.refuse_room("the cast edit is not one the Studio understands");
        return self.apply_edits(a, main_path, edits.items);
    }

    /// Lists dilemmas, decisions, and red lines for the dilemma editor (P47-13, D-203), as JSON
    /// in `result`: each dilemma with its preview data and its block's lines as written (the
    /// `dilemma` line left out, indentation trimmed), each decision's actor and options, and
    /// each `red lines` line. A script that does not parse gets the check's JSON and false.
    pub fn dilemmas(self: *Project, main_path: []const u8) !bool {
        self.result.clearRetainingCapacity();
        const source = self.find(main_path) orelse {
            try self.write_missing(main_path);
            return false;
        };
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const dir = "";
        var reader = Reader{ .project = self, .dir = dir };
        const d = compiler.dilemma_sources(arena.allocator(), source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        var buf: [1024]u8 = undefined;
        const strings = struct {
            fn write(jw: *Json, names: []const []const u8) !void {
                try jw.raw("[");
                for (names, 0..) |n, i| {
                    if (i > 0) try jw.raw(",");
                    try jw.string(n);
                }
                try jw.raw("]");
            }
        }.write;
        try w.raw("{\"valid\":true,\"dilemmas\":[");
        for (d.dilemmas, 0..) |x, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"name\":");
            try w.string(x.name);
            inline for (.{ "actor", "axis", "counter" }) |f| {
                try w.raw(",\"" ++ f ++ "\":");
                try w.string(@field(x, f));
            }
            try w.raw(",\"strong\":");
            try w.number(x.strong);
            try w.raw(",\"moderate\":");
            try w.number(x.moderate);
            try w.raw(",\"leans\":[");
            for (x.leans, 0..) |l, j| {
                if (j > 0) try w.raw(",");
                try w.raw("{\"points\":");
                try w.number(l.points);
                try w.raw(",\"toward\":");
                try w.string(l.toward);
                try w.raw(if (l.unless) ",\"unless\":true}" else ",\"unless\":false}");
            }
            try w.raw("],\"tiers\":[");
            for (x.tiers, 0..) |t, j| {
                if (j > 0) try w.raw(",");
                try w.raw("{\"text\":");
                try w.string(t.text);
                try w.raw(",\"action\":");
                try w.string(t.action);
                try w.raw("}");
            }
            try w.raw("],\"block\":");
            try self.json_lines(&w, &buf, main_path, dir, x.block);
            const path = table_script(&buf, main_path, dir, x.block.script);
            const text = self.find(path) orelse "";
            try w.raw(if (has_comment(text, x.block.line, x.block.end_line)) ",\"comments\":true}" else ",\"comments\":false}");
            try w.raw(",\"lines\":[");
            var first = true;
            var ln = x.block.line + 1;
            while (ln <= x.block.end_line) : (ln += 1) {
                const body = std.mem.trim(u8, text_of_line(text, ln), " \t\r");
                if (body.len == 0) continue;
                if (!first) try w.raw(",");
                first = false;
                try w.string(body);
            }
            try w.raw("]}");
        }
        try w.raw("],\"decisions\":[");
        for (d.decisions, 0..) |x, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"name\":");
            try w.string(x.name);
            try w.raw(",\"actor\":");
            try w.string(x.actor);
            try w.raw(",\"options\":");
            try strings(&w, x.options);
            try w.raw("}");
        }
        try w.raw("],\"red_lines\":[");
        for (d.red_lines, 0..) |x, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"actor\":");
            try w.string(x.actor);
            try w.raw(",\"options\":");
            try strings(&w, x.options);
            try w.raw("}");
        }
        try w.raw("]}");
        return true;
    }

    /// Writes a dilemma block or a `red lines` line (P47-13, D-203). `dilemma<TAB>Name` then one
    /// `line<TAB>text` record per line of the block rewrites the block whole where it stands, or
    /// adds it after the last dilemma, else the last axis, else at the main script's end;
    /// `redlines<TAB>Character<TAB>Option...` rewrites that character's line, adds one after the
    /// last decision, or removes it when no option is given. Checked before it is kept.
    pub fn write_dilemma(self: *Project, main_path: []const u8, request: []const u8) !bool {
        self.result.clearRetainingCapacity();
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const source = self.find(main_path) orelse return self.refuse_room("the project has no main script");
        const dir = "";
        var reader = Reader{ .project = self, .dir = dir };
        const d = compiler.dilemma_sources(a, source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        var buf: [1024]u8 = undefined;
        var records = std.mem.splitScalar(u8, request, '\n');
        const head = records.next() orelse "";
        var head_fields = std.mem.splitScalar(u8, head, '\t');
        const kind = head_fields.next() orelse "";
        var edits: std.ArrayList(Edit) = .empty;
        if (std.mem.eql(u8, kind, "dilemma")) {
            const name = head_fields.next() orelse "";
            if (!is_image_word(name)) return self.refuse_room("a dilemma's name is one word: a letter, then letters, digits, or underscores");
            var lines: std.ArrayList([]const u8) = .empty;
            try lines.append(a, try std.fmt.allocPrint(a, "dilemma {s}:", .{name}));
            while (records.next()) |record| {
                if (record.len == 0) continue;
                if (!std.mem.startsWith(u8, record, "line\t")) return self.refuse_room("the dilemma edit is not one the Studio understands");
                const text = std.mem.trim(u8, record["line\t".len..], " ");
                if (text.len == 0) continue;
                if (std.mem.indexOfAny(u8, text, "\t\r") != null) return self.refuse_room("a line cannot hold a tab");
                try lines.append(a, try std.fmt.allocPrint(a, "  {s}", .{text}));
            }
            if (lines.items.len == 1) return self.refuse_room("a dilemma needs its lines");
            const existing = for (d.dilemmas) |x| {
                if (std.mem.eql(u8, x.name, name)) break x;
            } else null;
            if (existing) |x| {
                try edits.append(a, .{ .path = try a.dupe(u8, table_script(&buf, main_path, dir, x.block.script)), .from = x.block.line, .to = x.block.end_line, .insert = false, .lines = lines.items });
            } else if (d.dilemmas.len > 0) {
                const last = d.dilemmas[d.dilemmas.len - 1].block;
                try edits.append(a, .{ .path = try a.dupe(u8, table_script(&buf, main_path, dir, last.script)), .from = last.end_line, .insert = true, .lines = lines.items });
            } else {
                const c = compiler.cast_sources(a, source, reader.source()) catch |err| {
                    if (err == error.OutOfMemory) return err;
                    return self.check(main_path);
                };
                if (c.axes.len > 0) {
                    const last = c.axes[c.axes.len - 1].at;
                    try edits.append(a, .{ .path = try a.dupe(u8, table_script(&buf, main_path, dir, last.script)), .from = last.end_line, .insert = true, .lines = lines.items });
                } else try edits.append(a, .{ .path = main_path, .from = line_count(source), .insert = true, .lines = lines.items });
            }
        } else if (std.mem.eql(u8, kind, "redlines")) {
            const actor = head_fields.next() orelse "";
            if (actor.len == 0) return self.refuse_room("red lines need a character");
            var options: std.ArrayList(u8) = .empty;
            var count: usize = 0;
            while (head_fields.next()) |opt| {
                if (opt.len == 0) continue;
                if (count > 0) try options.appendSlice(a, ", ");
                try options.appendSlice(a, try atom_name(a, opt));
                count += 1;
            }
            const line = try std.fmt.allocPrint(a, "red lines {s}: {s}", .{ try room_name(a, actor), options.items });
            const existing = for (d.red_lines) |x| {
                if (std.mem.eql(u8, x.actor, actor)) break x;
            } else null;
            const lines: []const []const u8 = if (count == 0) &.{} else try a.dupe([]const u8, &.{line});
            if (existing) |x| {
                try edits.append(a, .{ .path = try a.dupe(u8, table_script(&buf, main_path, dir, x.at.script)), .from = x.at.line, .to = x.at.line, .insert = false, .lines = lines });
            } else {
                if (count == 0) return self.refuse_room("the character has no red lines to remove");
                if (d.decisions.len == 0) return self.refuse_room("red lines name decision options, and the script declares no decision");
                const last = d.decisions[d.decisions.len - 1].block;
                try edits.append(a, .{ .path = try a.dupe(u8, table_script(&buf, main_path, dir, last.script)), .from = last.end_line, .insert = true, .lines = lines });
            }
        } else return self.refuse_room("the dilemma edit is not one the Studio understands");
        return self.apply_edits(a, main_path, edits.items);
    }

    /// The tier a dilemma lands in (P47-13, D-203) for the actor's values on its two axes and the
    /// `leans` lines that count (bit i of `counting` for line i), with the engine's own
    /// `dilemma.tier_in`, as `{"delta":N,"tier":T,"text":..,"action":..}` in `result`.
    pub fn preview_tier(self: *Project, main_path: []const u8, name: []const u8, axis_value: i32, counter_value: i32, counting: u32) !bool {
        self.result.clearRetainingCapacity();
        const source = self.find(main_path) orelse return self.refuse_room("the project has no main script");
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        var reader = Reader{ .project = self, .dir = "" };
        const d = compiler.dilemma_sources(arena.allocator(), source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        const x = for (d.dilemmas) |y| {
            if (std.mem.eql(u8, y.name, name)) break y;
        } else return self.refuse_room("the script declares no such dilemma");
        var delta: i32 = axis_value - counter_value;
        for (x.leans, 0..) |l, i| {
            if (i >= 32 or counting & (@as(u32, 1) << @intCast(i)) == 0) continue;
            const p: i32 = @intCast(l.points);
            delta += if (std.mem.eql(u8, l.toward, x.axis)) p else -p;
        }
        const tier = bespoke.dilemma.tier_in(delta, x.strong, x.moderate);
        const t = x.tiers[@intFromEnum(tier)];
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        try w.raw("{\"delta\":");
        try w.number(delta);
        try w.raw(",\"tier\":");
        try w.number(@intFromEnum(tier));
        try w.raw(",\"text\":");
        try w.string(t.text);
        try w.raw(",\"action\":");
        try w.string(t.action);
        try w.raw("}");
        return true;
    }

    /// Lists every conversation with choices for the dialogue map (P47-04, D-204), as JSON in
    /// `result`: its title, script and line, and its nodes in order (says and choices, with
    /// depth, guard, never-holding mark, and line). A script that does not parse gets the
    /// check's JSON and false.
    pub fn dialogue(self: *Project, main_path: []const u8) !bool {
        self.result.clearRetainingCapacity();
        const source = self.find(main_path) orelse {
            try self.write_missing(main_path);
            return false;
        };
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const dir = "";
        var reader = Reader{ .project = self, .dir = dir };
        const conv = compiler.dialogue_sources(arena.allocator(), source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        var buf: [1024]u8 = undefined;
        try w.raw("{\"valid\":true,\"conversations\":[");
        for (conv, 0..) |c, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"title\":");
            try w.string(c.title);
            try w.raw(",\"script\":");
            try w.string(table_script(&buf, main_path, dir, c.at.script));
            try w.raw(",\"line\":");
            try w.number(c.at.line);
            // A dialogue block's own lines as written, with each line's nesting depth, for the
            // dialogue editor (P47-14, D-206).
            try w.raw(",\"dialogue\":");
            try w.string(c.dialogue);
            if (c.block) |b| {
                try w.raw(",\"block\":");
                try self.json_lines(&w, &buf, main_path, dir, b);
                const text = self.find(table_script(&buf, main_path, dir, b.script)) orelse "";
                try w.raw(if (has_comment(text, b.line, b.end_line)) ",\"comments\":true}" else ",\"comments\":false}");
                try write_block_lines(&w, text, b.line + 1, b.end_line);
            }
            try w.raw(",\"nodes\":[");
            try write_dialogue_nodes(&w, c.nodes, true);
            try w.raw("]}");
        }
        try w.raw("]}");
        return true;
    }

    /// The lines that could have written the fact `relation(subject, object)` (P47-09, D-205), as
    /// JSON in `result`: every `remember` of that relation whose fixed names match (a variable
    /// or `_` matches anything; `object` is empty for a one-place fact), the engine system
    /// that writes the relation when it is one of the engine's, and the declaration that drove
    /// it when the fact names one (a decision's or dilemma's `Chose` and state).
    pub fn writers(self: *Project, main_path: []const u8, relation: []const u8, subject: []const u8, object: []const u8) !bool {
        self.result.clearRetainingCapacity();
        const source = self.find(main_path) orelse return self.refuse_room("the project has no main script");
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const dir = "";
        var reader = Reader{ .project = self, .dir = dir };
        const ws = compiler.writer_sources(arena.allocator(), source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        var buf: [1024]u8 = undefined;
        try w.raw("{\"candidates\":[");
        var n: usize = 0;
        for (ws.remembers) |r| {
            if (!std.mem.eql(u8, r.relation, relation)) continue;
            if (r.args.len == 0 or !arg_matches(r.args[0], subject)) continue;
            if (r.args.len >= 2 and object.len > 0 and !arg_matches(r.args[1], object)) continue;
            if (r.args.len >= 2 and object.len == 0) continue;
            if (n > 0) try w.raw(",");
            n += 1;
            try w.raw("{\"script\":");
            try w.string(table_script(&buf, main_path, dir, r.at.script));
            try w.raw(",\"line\":");
            try w.number(r.at.line);
            try w.raw("}");
        }
        try w.raw("],\"engine\":");
        try w.string(engine_system(relation));
        try w.raw(",\"declaration\":");
        const driven = std.mem.eql(u8, relation, "Chose") or std.mem.eql(u8, relation, "DecisionState") or std.mem.eql(u8, relation, "DilemmaState");
        const decl = if (driven) for (ws.declarations) |d| {
            if (std.mem.eql(u8, d.name, subject)) break d;
        } else null else null;
        if (decl) |d| {
            try w.raw("{\"kind\":");
            try w.string(d.kind);
            try w.raw(",\"name\":");
            try w.string(d.name);
            try w.raw(",\"script\":");
            try w.string(table_script(&buf, main_path, dir, d.at.script));
            try w.raw(",\"line\":");
            try w.number(d.at.line);
            try w.raw("}");
        } else try w.raw("null");
        try w.raw("}");
        return true;
    }

    /// Writes a dialogue block (P47-14, D-206) from `dialogue<TAB>Name` and one
    /// `line<TAB>depth<TAB>text` record per line, indented two spaces a level: rewritten whole
    /// where it stands, or added after the last dialogue block, else at the main script's end.
    /// Checked before it is kept.
    pub fn write_dialogue(self: *Project, main_path: []const u8, request: []const u8) !bool {
        self.result.clearRetainingCapacity();
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const source = self.find(main_path) orelse return self.refuse_room("the project has no main script");
        const block = (try dialogue_block(a, request)) orelse return self.refuse_room("the dialogue edit is not one the Studio understands: a one-word name, then lines that nest one level at a time");
        const dir = "";
        var reader = Reader{ .project = self, .dir = dir };
        const conv = compiler.dialogue_sources(a, source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        var buf: [1024]u8 = undefined;
        var edits: std.ArrayList(Edit) = .empty;
        var last: ?compiler.ScriptLines = null;
        var existing: ?compiler.ScriptLines = null;
        for (conv) |c| if (c.block) |b| {
            last = b;
            if (std.mem.eql(u8, c.dialogue, block.name)) {
                existing = b;
                // The editor writes only the name; a dialogue's parameters stay (D-344).
                if (c.params.len > 0) {
                    const params = try std.mem.join(a, ", ", c.params);
                    @constCast(block.lines)[0] = try std.fmt.allocPrint(a, "dialogue {s}({s}):", .{ block.name, params });
                }
            }
        };
        if (existing) |b| {
            try edits.append(a, .{ .path = try a.dupe(u8, table_script(&buf, main_path, dir, b.script)), .from = b.line, .to = b.end_line, .insert = false, .lines = block.lines });
        } else if (last) |b| {
            try edits.append(a, .{ .path = try a.dupe(u8, table_script(&buf, main_path, dir, b.script)), .from = b.end_line, .insert = true, .lines = block.lines });
        } else try edits.append(a, .{ .path = main_path, .from = line_count(source), .insert = true, .lines = block.lines });
        return self.apply_edits(a, main_path, edits.items);
    }

    /// Lists every `score Name:` block in the open project for the music tracker (P55-01, D-255),
    /// decoding 16th-note grid scores into sparse row cells or marking free-form MML `editable: false`.
    pub fn scores(self: *Project, main_path: []const u8) !bool {
        self.result.clearRetainingCapacity();
        const source = self.find(main_path) orelse {
            try self.write_missing(main_path);
            return false;
        };
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const dir = "";
        var reader = Reader{ .project = self, .dir = dir };
        const list = compiler.score_sources(a, source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        const insts = compiler.instrument_sources(a, source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        var buf: [1024]u8 = undefined;
        try w.raw("{\"scores\":[");
        for (list, 0..) |sc, idx| {
            if (idx > 0) try w.raw(",");
            const dec = try decode_score_grid(a, sc, insts);
            try w.raw("{\"name\":");
            try w.string(sc.name);
            try w.raw(",\"block\":");
            try self.json_lines(&w, &buf, main_path, dir, sc.block);
            try w.raw("},\"scenes\":[");
            for (sc.scenes, 0..) |scene_name, si| {
                if (si > 0) try w.raw(",");
                try w.string(scene_name);
            }
            try w.raw("],\"editable\":");
            try w.raw(if (dec.editable) "true" else "false");
            try w.raw(",\"reason\":");
            try w.string(dec.reason);
            try w.raw(",\"rows\":");
            try w.number(dec.rows);
            try w.raw(",\"tempo\":");
            try w.number(dec.tempo);
            try w.raw(",\"loop_row\":");
            if (dec.loop_row) |lr| try w.number(lr) else try w.raw("null");
            try w.raw(",\"parts\":[");
            if (dec.editable) {
                for (dec.parts, 0..) |part_cells, pi| {
                    if (pi > 0) try w.raw(",");
                    try w.raw("[");
                    var wrote_any = false;
                    for (part_cells, 0..) |c, r| {
                        if (c.kind == .rest and c.tempo == null) continue;
                        if (wrote_any) try w.raw(",");
                        wrote_any = true;
                        try w.raw("{\"row\":");
                        try w.number(r);
                        try w.raw(",\"kind\":");
                        try w.string(@tagName(c.kind));
                        if (c.kind == .note) {
                            try w.raw(",\"midi\":");
                            try w.number(c.midi);
                        } else if (c.kind == .drum) {
                            try w.raw(",\"drum\":");
                            try w.string(@tagName(c.drum));
                        }
                        if (c.vol) |v| {
                            try w.raw(",\"vol\":");
                            try w.number(v);
                        }
                        if (c.voice) |vs| {
                            try w.raw(",\"voice\":");
                            var vbuf: [80]u8 = undefined;
                            const vstr = switch (vs.kind) {
                                .chip => std.fmt.bufPrint(&vbuf, "@{d}", .{vs.index}) catch "@0",
                                .fm => std.fmt.bufPrint(&vbuf, "@f{d}", .{vs.index}) catch "@f0",
                                .sid => std.fmt.bufPrint(&vbuf, "@s{d}", .{vs.index}) catch "@s0",
                                .custom => std.fmt.bufPrint(&vbuf, "@({s})", .{vs.name}) catch "@()",
                            };
                            try w.string(vstr);
                        }
                        if (c.arp) |arp| {
                            try w.raw(",\"arp\":[");
                            try w.number(arp.len);
                            try w.raw(",");
                            try w.number(arp.offsets[1]);
                            try w.raw(",");
                            try w.number(arp.offsets[2]);
                            try w.raw("]");
                        }
                        if (c.tempo) |t| {
                            try w.raw(",\"tempo\":");
                            try w.number(t);
                        }
                        try w.raw("}");
                    }
                    try w.raw("]");
                }
            } else {
                try w.raw("[],[],[],[]");
            }
            try w.raw("],\"marks\":[");
            for (dec.marks, 0..) |mk, mi| {
                if (mi > 0) try w.raw(",");
                try w.raw("{\"row\":");
                try w.number(mk.row);
                try w.raw(",\"name\":");
                try w.string(mk.name);
                try w.raw("}");
            }
            try w.raw("],\"leave_at_mark\":");
            try w.raw(if (sc.leave_at_mark) "true" else "false");
            try w.raw(",\"layers\":[");
            for (sc.layers, 0..) |maybe_layer, li| {
                if (li > 0) try w.raw(",");
                if (maybe_layer) |layer| {
                    try w.raw("{");
                    try write_guard_json(&w, layer.negated, layer.relation, layer.args, false);
                    try w.raw(",\"fade\":");
                    try w.number(layer.fade);
                    try w.raw("}");
                } else {
                    try w.raw("null");
                }
            }
            try w.raw("],\"jumps\":[");
            for (sc.jumps, 0..) |jp, ji| {
                if (ji > 0) try w.raw(",");
                try w.raw("{\"from\":");
                try w.string(jp.from);
                try w.raw(",\"to\":");
                try w.string(jp.to);
                try w.raw(",\"score\":");
                if (jp.score) |js| try w.string(js) else try w.raw("null");
                try write_guard_json(&w, jp.negated, jp.relation, jp.args, true);
                try w.raw("}");
            }
            try w.raw("],\"fades\":[");
            for (sc.fades, 0..) |fd, fi| {
                if (fi > 0) try w.raw(",");
                try w.raw("{\"param\":");
                try w.string(@tagName(fd.param));
                try w.raw(",\"target\":");
                try w.number(fd.target);
                try w.raw(",\"beats\":");
                try w.number(fd.beats);
                try write_guard_json(&w, fd.negated, fd.relation, fd.args, true);
                try w.raw("}");
            }
            try w.raw("]}");
        }
        try w.raw("],\"instruments\":[");
        for (insts, 0..) |inst, idx| {
            if (idx > 0) try w.raw(",");
            try write_instrument_json(self, &w, &buf, main_path, dir, inst);
        }
        try w.raw("]}");
        return true;
    }

    /// Rewrites an existing `score Name:` block from JSON tracker grid data (P55-01, D-255),
    /// validates with the compiler, and rolls back on any refusal.
    pub fn write_score(self: *Project, main_path: []const u8, request: []const u8) !bool {
        self.result.clearRetainingCapacity();
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const source = self.find(main_path) orelse return self.refuse_room("the project has no main script");
        const parsed_req = std.json.parseFromSlice(ScoreWriteReq, a, request, .{ .ignore_unknown_fields = true }) catch
            return self.refuse_room("the score edit is not valid JSON");
        const req = parsed_req.value;
        if (req.name.len == 0 or req.rows == 0 or req.rows > MAX_TRACKER_ROWS) {
            return self.refuse_room("score rows must be between 1 and 1024");
        }
        if (req.loop_row) |lr| {
            if (lr >= req.rows) return self.refuse_room("loop row must be inside the score");
        }
        if (req.pat_rows) |pr| {
            if (pr == 0 or pr > MAX_TRACKER_ROWS or req.rows % pr != 0) {
                return self.refuse_room("score rows must be a multiple of pattern rows");
            }
        }

        const dir = "";
        var reader = Reader{ .project = self, .dir = dir };
        const existing_scores = compiler.score_sources(a, source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        var found_idx: ?usize = null;
        for (existing_scores, 0..) |sc, idx| {
            if (std.mem.eql(u8, sc.name, req.name)) {
                found_idx = idx;
                break;
            }
        }
        if (req.create) {
            if (found_idx != null) return self.refuse_room("score already exists in script");
        } else if (found_idx == null) {
            return self.refuse_room("score not found in script");
        }

        var mml_parts: [bespoke.mml.PART_COUNT][]const u8 = undefined;
        if (try serialize_score_req_parts(a, req, &mml_parts)) |err_msg| {
            return self.refuse_room(err_msg);
        }

        var lines: std.ArrayList([]const u8) = .empty;
        try lines.append(a, try std.fmt.allocPrint(a, "score {s}:", .{req.name}));
        var wrote_part = false;
        for (0..bespoke.mml.PART_COUNT) |pi| {
            const has_layer = req.layers[pi] != null;
            if (mml_parts[pi].len > 0 or has_layer) {
                var part_line: std.ArrayList(u8) = .empty;
                try part_line.print(a, "  {s} \"{s}\"", .{ bespoke.mml.PART_NAMES[pi], mml_parts[pi] });
                if (req.layers[pi]) |layer| {
                    if (layer.fade > bespoke.mml.MAX_LAYER_FADE) {
                        return self.refuse_room("layer fade takes at most 64 beats");
                    }
                    try part_line.append(a, ' ');
                    if (try append_music_guard(&part_line, a, .{
                        .negated = layer.negated,
                        .relation = layer.relation,
                        .args = layer.args,
                    })) |err_msg| return self.refuse_room(err_msg);
                    if (layer.fade != bespoke.mml.DEFAULT_LAYER_FADE) {
                        try part_line.print(a, " fade {d}", .{layer.fade});
                    }
                }
                try lines.append(a, try part_line.toOwnedSlice(a));
                wrote_part = true;
            }
        }
        if (!wrote_part) {
            try lines.append(a, try std.fmt.allocPrint(a, "  lead \"t{d} r1\"", .{req.tempo}));
        }
        for (req.scenes) |scene_name| {
            try lines.append(a, try std.fmt.allocPrint(a, "  scene {s}", .{scene_name}));
        }
        if (req.jumps.len > bespoke.mml.MAX_JUMPS) {
            return self.refuse_room("score has too many jumps");
        }
        for (req.jumps) |jp| {
            if (!valid_cap_ident(jp.from) or !valid_cap_ident(jp.to)) {
                return self.refuse_room("jump mark names must start with a capital letter");
            }
            var jline: std.ArrayList(u8) = .empty;
            if (jp.score) |js| {
                if (js.len > 0) {
                    if (!valid_cap_ident(js)) return self.refuse_room("jump target score must start with a capital letter");
                    try jline.print(a, "  jump {s} to {s} {s} ", .{ jp.from, js, jp.to });
                } else {
                    try jline.print(a, "  jump {s} to {s} ", .{ jp.from, jp.to });
                }
            } else {
                try jline.print(a, "  jump {s} to {s} ", .{ jp.from, jp.to });
            }
            if (try append_music_guard(&jline, a, .{
                .negated = jp.negated,
                .relation = jp.relation,
                .args = jp.args,
            })) |err_msg| return self.refuse_room(err_msg);
            try lines.append(a, try jline.toOwnedSlice(a));
        }
        if (req.fades.len > bespoke.mml.MAX_FADE_LINES) {
            return self.refuse_room("score has too many fade lines");
        }
        for (req.fades) |fd| {
            const param = bespoke.mml.FadeParam.from_word(fd.param) orelse
                return self.refuse_room("fade moves lead, bass, chords, drums, tempo, or transpose");
            const r = param.range();
            if (fd.target < r.min or fd.target > r.max) {
                return self.refuse_room("fade target is out of range");
            }
            if (fd.beats > bespoke.mml.MAX_LAYER_FADE) {
                return self.refuse_room("fade takes at most 64 beats");
            }
            var fline: std.ArrayList(u8) = .empty;
            try fline.print(a, "  fade {s} to {d} over {d} ", .{ fd.param, fd.target, fd.beats });
            if (try append_music_guard(&fline, a, .{
                .negated = fd.negated,
                .relation = fd.relation,
                .args = fd.args,
            })) |err_msg| return self.refuse_room(err_msg);
            try lines.append(a, try fline.toOwnedSlice(a));
        }
        if (req.leave_at_mark) {
            try lines.append(a, "  leave at mark");
        }

        if (req.create) {
            const end_line = line_count(source);
            var edits = [_]Edit{.{
                .path = main_path,
                .from = end_line,
                .to = end_line,
                .insert = true,
                .blank = true,
                .lines = lines.items,
            }};
            return self.apply_edits(a, main_path, &edits);
        }

        const target = existing_scores[found_idx.?];
        var buf: [1024]u8 = undefined;
        const path = try a.dupe(u8, table_script(&buf, main_path, dir, target.block.script));
        var edits = [_]Edit{.{
            .path = path,
            .from = target.block.line,
            .to = target.block.end_line,
            .insert = false,
            .lines = lines.items,
        }};
        return self.apply_edits(a, main_path, &edits);
    }

    /// Creates, updates, or deletes a custom `instrument <Name> fm:|sid:` declaration from JSON (P55-05, D-259),
    /// validating the whole project and rolling back on refusal.
    pub fn write_instrument(self: *Project, main_path: []const u8, request: []const u8) !bool {
        self.result.clearRetainingCapacity();
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const source = self.find(main_path) orelse return self.refuse_room("the project has no main script");
        const parsed_req = std.json.parseFromSlice(InstrumentWriteReq, a, request, .{ .ignore_unknown_fields = true }) catch
            return self.refuse_room("the instrument edit is not valid JSON");
        const req = parsed_req.value;
        if (!valid_inst_name(req.name)) {
            return self.refuse_room("instrument name must be 1 to 64 letters, digits, or '_'");
        }

        const dir = "";
        var reader = Reader{ .project = self, .dir = dir };
        const existing = compiler.instrument_sources(a, source, reader.source()) catch |err| {
            if (err == error.OutOfMemory) return err;
            return self.check(main_path);
        };
        var found_idx: ?usize = null;
        for (existing, 0..) |inst, idx| {
            if (std.mem.eql(u8, inst.name, req.name)) {
                found_idx = idx;
                break;
            }
        }
        if (req.create) {
            if (found_idx != null) return self.refuse_room("instrument already exists in script");
        } else if (found_idx == null) {
            return self.refuse_room("instrument not found in script");
        }

        var lines: std.ArrayList([]const u8) = .empty;
        if (!req.delete) {
            if (std.mem.eql(u8, req.kind, "fm")) {
                const fm = fm_req_to_patch(req.fm orelse FmPatchReq{}) catch |err|
                    return self.refuse_room(patch_err_message(err));
                try format_fm_instrument_lines(a, &lines, req.name, fm);
            } else if (std.mem.eql(u8, req.kind, "sid")) {
                const sid = sid_req_to_patch(req.sid orelse SidPatchReq{}) catch |err|
                    return self.refuse_room(patch_err_message(err));
                try format_sid_instrument_lines(a, &lines, req.name, sid);
            } else {
                return self.refuse_room("instrument kind must be 'fm' or 'sid'");
            }
        }

        if (req.create) {
            const end_line = line_count(source);
            var edits = [_]Edit{.{
                .path = main_path,
                .from = end_line,
                .to = end_line,
                .insert = true,
                .blank = true,
                .lines = lines.items,
            }};
            return self.apply_edits(a, main_path, &edits);
        }

        const target = existing[found_idx.?];
        var buf: [1024]u8 = undefined;
        const path = try a.dupe(u8, table_script(&buf, main_path, dir, target.block.script));
        var edits = [_]Edit{.{
            .path = path,
            .from = target.block.line,
            .to = target.block.end_line,
            .insert = false,
            .lines = lines.items,
        }};
        return self.apply_edits(a, main_path, &edits);
    }

    /// The tree a dialogue's typed lines would make, before they are written (P47-14): the
    /// block alone is read with the engine's parser and its nodes put in `result` as
    /// `{"nodes":[...]}`, or `{"error":"..","line":N}` (N counted within the block) when it does
    /// not read, so the map beside the form redraws from what is typed.
    pub fn preview_dialogue(self: *Project, request: []const u8) !bool {
        self.result.clearRetainingCapacity();
        var arena = std.heap.ArenaAllocator.init(self.allocator);
        defer arena.deinit();
        const a = arena.allocator();
        const block = (try dialogue_block(a, request)) orelse return self.refuse_room("the lines nest more than one level at a time");
        var text: std.ArrayList(u8) = .empty;
        for (block.lines) |l| {
            try text.appendSlice(a, l);
            try text.append(a, '\n');
        }
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        const conv = compiler.dialogue_sources(a, text.items, null) catch {
            const res = compiler.check_source(a, text.items);
            try w.raw("{\"error\":");
            try w.string(res.message());
            try w.raw(",\"line\":");
            try w.number(res.line);
            try w.raw("}");
            return false;
        };
        try w.raw("{\"nodes\":[");
        const nodes = if (conv.len > 0) conv[0].nodes else &.{};
        try write_dialogue_nodes(&w, nodes, false);
        try w.raw("]}");
        return true;
    }

    pub fn refuse_room(self: *Project, why: []const u8) !bool {
        self.result.clearRetainingCapacity();
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        try w.raw("{\"written\":false,\"refused\":");
        try w.string(why);
        try w.raw("}");
        return false;
    }

    fn refuse(self: *Project, why: []const u8) !bool {
        self.result.clearRetainingCapacity();
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        try w.raw("{\"added\":false,\"refused\":");
        try w.string(why);
        try w.raw("}");
        return false;
    }

    fn write_missing(self: *Project, main_path: []const u8) !void {
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        try w.raw("{\"valid\":false,\"main\":");
        try w.string(main_path);
        try w.raw(",\"line\":0,\"column\":0,\"file\":\"\",\"kind\":\"MainScriptMissing\",\"message\":");
        try w.string("the project has no script at this path");
        try w.raw(",\"suggestion\":\"\",\"warnings\":[]}");
    }

    /// Writes `res` as one JSON object. Diagnostic paths are already relative to the opened
    /// project root (D-256), so the page can open the file a diagnostic names directly.
    fn write_result(self: *Project, main_path: []const u8, res: *const compiler.CheckResult) !void {
        var w = Json{ .list = &self.result, .allocator = self.allocator };
        const dir = "";
        try w.raw("{\"valid\":");
        try w.raw(if (res.is_valid) "true" else "false");
        try w.raw(",\"main\":");
        try w.string(main_path);
        try w.raw(",\"line\":");
        try w.number(res.line);
        try w.raw(",\"column\":");
        try w.number(res.column);
        try w.raw(",\"file\":");
        try w.path_in(dir, if (res.is_valid) "" else res.file(), main_path);
        try w.raw(",\"kind\":");
        try w.string(res.kind());
        try w.raw(",\"message\":");
        try w.string(res.message());
        try w.raw(",\"suggestion\":");
        try w.string(res.suggestion() orelse "");
        try w.raw(",\"warnings\":[");
        for (res.warnings[0..res.warning_count], 0..) |*warn, i| {
            if (i > 0) try w.raw(",");
            try w.raw("{\"line\":");
            try w.number(warn.line);
            try w.raw(",\"column\":");
            try w.number(warn.column);
            try w.raw(",\"file\":");
            try w.path_in(dir, warn.file(), main_path);
            try w.raw(",\"message\":");
            try w.string(warn.message());
            try w.raw("}");
        }
        try w.raw("],\"dropped\":");
        try w.number(res.warnings_dropped);
        try w.raw(",\"scenes\":");
        try w.number(res.scene_count);
        try w.raw(",\"routines\":");
        try w.number(res.routine_count);
        try w.raw(",\"rules\":");
        try w.number(res.rule_count);
        try w.raw(",\"bytecode\":");
        try w.number(res.bytecode_len);
        try w.raw("}");
    }
};

/// Serves `include` and `image ... from` reads out of the project table. Paths resolve from the
/// opened project root (`dir`, empty for the project table root; D-256), using the same rules
/// as the command line (`runner.ScriptFiles`): relative, no `..`, no backslash.
const Reader = struct {
    project: *Project,
    dir: []const u8,

    fn source(self: *Reader) compiler.FileSource {
        return .{ .context = self, .read = read };
    }

    fn read(context: *anyopaque, allocator: Allocator, path: []const u8) anyerror![]const u8 {
        const self: *Reader = @ptrCast(@alignCast(context));
        if (!beside_script(path)) return error.PathOutsideScriptFolder;
        var buf: [1024]u8 = undefined;
        const full = join_clean(&buf, self.dir, path) orelse return error.NameTooLong;
        const bytes = self.project.find(full) orelse return error.FileNotFound;
        if (bytes.len > bespoke.png.MAX_FILE) return error.StreamTooLong;
        return allocator.dupe(u8, bytes);
    }
};

/// The table path of a script a diagnostic or listing names: the main script for an empty
/// name, else the name joined to the project root.
fn table_script(buf: []u8, main_path: []const u8, dir: []const u8, script: []const u8) []const u8 {
    if (script.len == 0) return main_path;
    return join_clean(buf, dir, script) orelse main_path;
}

/// A name as a room line must write it (D-199): bare when the lexer reads it back as the same
/// words with no `to` or `at` among them, quoted otherwise. A name holding a double quote
/// cannot be written at all; the scene could not have declared one.
fn room_name(a: Allocator, name: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, name, '"') != null) return error.UnwritableName;
    var bare = name.len > 0;
    var words = std.mem.splitScalar(u8, name, ' ');
    var first = true;
    while (words.next()) |word| {
        if (word.len == 0 or std.mem.eql(u8, word, "to") or std.mem.eql(u8, word, "at")) bare = false;
        var lex = compiler.lexer.Lexer.init(a, word);
        const tok = lex.next() catch {
            bare = false;
            break;
        };
        const ok = tok.tag == .identifier or (!first and tok.tag == .number);
        if (!ok or tok.slice.len != word.len) bare = false;
        first = false;
    }
    if (bare) return name;
    return std.fmt.allocPrint(a, "\"{s}\"", .{name});
}

/// A name as a grid line takes it (`take_atom`): one word bare, anything else quoted.
fn atom_name(a: Allocator, name: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, name, '"') != null) return error.UnwritableName;
    if (is_image_word(name) and !std.mem.eql(u8, name, "to") and !std.mem.eql(u8, name, "at")) return name;
    return std.fmt.allocPrint(a, "\"{s}\"", .{name});
}

const Rect = struct { x: u32, y: u32, w: u32, h: u32 };

/// The rectangles covering every `set` cell (D-201 item 2): from each unused set cell in row
/// order, as wide as the row allows, then as tall as full rows of that width allow.
fn merge_rects(width: u32, height: u32, set: []const bool, used: []bool, a: Allocator) ![]Rect {
    var out: std.ArrayList(Rect) = .empty;
    for (0..height) |yy| for (0..width) |xx| {
        const at = yy * width + xx;
        if (!set[at] or used[at]) continue;
        var w: usize = 1;
        while (xx + w < width and set[at + w] and !used[at + w]) w += 1;
        var h: usize = 1;
        grow: while (yy + h < height) : (h += 1) {
            for (0..w) |k| {
                const c = (yy + h) * width + xx + k;
                if (!set[c] or used[c]) break :grow;
            }
        }
        for (0..h) |r| for (0..w) |k| {
            used[(yy + r) * width + xx + k] = true;
        };
        try out.append(a, .{ .x = @intCast(xx), .y = @intCast(yy), .w = @intCast(w), .h = @intCast(h) });
    };
    return out.items;
}

/// Line `n` of `text`, without its line ending.
fn text_of_line(text: []const u8, n: u32) []const u8 {
    const start = line_start(text, n);
    const end = std.mem.indexOfScalarPos(u8, text, start, '\n') orelse text.len;
    return std.mem.trimEnd(u8, text[start..end], "\r");
}

/// Whether a `remember` argument as written can stand for `value` in a fact (D-205): a variable
/// (lowercase first letter, D-161) or `_` matches anything, a fixed name or number only itself.
fn arg_matches(arg: []const u8, value: []const u8) bool {
    if (std.mem.eql(u8, arg, "_") or (arg.len > 0 and std.ascii.isLower(arg[0]))) return true;
    return std.mem.eql(u8, arg, value);
}

/// The engine system that writes `relation`, for a fact no script line may have written (D-205
/// item 3); empty for a relation only scripts write.
fn engine_system(relation: []const u8) []const u8 {
    const table = [_]struct { []const u8, []const u8 }{
        .{ "AgendaState", "agendas" },        .{ "Pursuing", "agendas" },
        .{ "DecisionState", "decisions" },    .{ "DilemmaState", "dilemmas" },
        .{ "Chose", "decisions and dilemmas" }, .{ "Appealed", "persuasion" },
        .{ "Knows", "knowledge, from watching dilemmas and from appeals" }, .{ "Believes", "knowledge" },
        .{ "Rejects", "knowledge" },          .{ "Presented", "presenting evidence" },
        .{ "PathActive", "paths" },           .{ "ConvergenceReady", "branch worlds" },
        .{ "LoopClosed", "branch worlds" },   .{ "Looks", "looks" },
    };
    for (table) |entry| if (std.mem.eql(u8, entry[0], relation)) return entry[1];
    if (std.mem.startsWith(u8, relation, "Cell") or (std.mem.startsWith(u8, relation, "In") and std.mem.endsWith(u8, relation, "Cell"))) return "grids";
    return "";
}

/// Writes `"lines":[{"depth":D,"text":".."}]` for lines `from` to `to` of `text`: each
/// non-blank line's nesting depth, counted from the distinct indents in order, and its text
/// with the indent trimmed (P47-14).
fn write_dialogue_nodes(w: *Json, nodes: []const compiler.DialogueNode, include_never: bool) !void {
    for (nodes, 0..) |n, j| {
        if (j > 0) try w.raw(",");
        try w.raw(if (n.choice) "{\"choice\":true" else "{\"choice\":false");
        try w.raw(if (n.stage) ",\"stage\":true" else ",\"stage\":false");
        try w.raw(",\"depth\":");
        try w.number(n.depth);
        try w.raw(",\"speaker\":");
        try w.string(n.speaker);
        try w.raw(",\"text\":");
        try w.string(n.text);
        try w.raw(",\"guard\":");
        try w.string(n.guard);
        try w.raw(",\"never\":");
        try w.number(if (include_never) n.never else 0);
        try w.raw(",\"line\":");
        try w.number(n.line);
        try w.raw("}");
    }
}

fn write_block_lines(w: *Json, text: []const u8, from: u32, to: u32) !void {
    var indents: [64]usize = undefined;
    var count: usize = 0;
    var ln = from;
    while (ln <= to) : (ln += 1) {
        const line = text_of_line(text, ln);
        const body = std.mem.trimStart(u8, line, " \t");
        if (body.len == 0) continue;
        const indent = line.len - body.len;
        const seen = for (indents[0..count]) |i| {
            if (i == indent) break true;
        } else false;
        if (!seen and count < indents.len) {
            indents[count] = indent;
            count += 1;
        }
    }
    std.mem.sort(usize, indents[0..count], {}, std.sort.asc(usize));
    try w.raw(",\"lines\":[");
    var first = true;
    ln = from;
    while (ln <= to) : (ln += 1) {
        const line = text_of_line(text, ln);
        const body = std.mem.trim(u8, line, " \t");
        if (body.len == 0) continue;
        const indent = line.len - std.mem.trimStart(u8, line, " \t").len;
        const depth = std.mem.indexOfScalar(usize, indents[0..count], indent) orelse 0;
        if (!first) try w.raw(",");
        first = false;
        try w.raw("{\"depth\":");
        try w.number(depth);
        try w.raw(",\"text\":");
        try w.string(body);
        try w.raw("}");
    }
    try w.raw("]");
}

/// A dialogue edit's block text: its name and lines, indented two spaces a level under the
/// `dialogue` line. Null when the name is not one word, a line holds a tab or is empty, or a
/// line nests more than one level below the line before it.
fn dialogue_block(a: Allocator, request: []const u8) !?struct { name: []const u8, lines: []const []const u8 } {
    var records = std.mem.splitScalar(u8, request, '\n');
    const head = records.next() orelse return null;
    if (!std.mem.startsWith(u8, head, "dialogue\t")) return null;
    const name = head["dialogue\t".len..];
    if (!is_image_word(name)) return null;
    var lines: std.ArrayList([]const u8) = .empty;
    try lines.append(a, try std.fmt.allocPrint(a, "dialogue {s}:", .{name}));
    var prev: usize = 0;
    while (records.next()) |record| {
        if (record.len == 0) continue;
        var fields = std.mem.splitScalar(u8, record, '\t');
        if (!std.mem.eql(u8, fields.next() orelse "", "line")) return null;
        const depth = std.fmt.parseInt(usize, fields.next() orelse "", 10) catch return null;
        const text = std.mem.trim(u8, fields.rest(), " ");
        if (text.len == 0) continue;
        if (std.mem.indexOfAny(u8, text, "\t\r") != null) return null;
        if (lines.items.len == 1 and depth != 0) return null;
        if (depth > prev + 1) return null;
        prev = depth;
        const pad = try a.alloc(u8, 2 * (depth + 1));
        @memset(pad, ' ');
        try lines.append(a, try std.fmt.allocPrint(a, "{s}{s}", .{ pad, text }));
    }
    if (lines.items.len == 1) return null;
    return .{ .name = name, .lines = lines.items };
}

fn listed(sc: compiler.CastScene, thing: []const u8) bool {
    for ([_][]const []const u8{ sc.cast, sc.props, sc.marks }) |names| {
        for (names) |name| if (std.mem.eql(u8, name, thing)) return true;
    }
    return false;
}

fn line_count(text: []const u8) u32 {
    if (text.len == 0) return 0;
    const n: u32 = @intCast(std.mem.count(u8, text, "\n"));
    return if (text[text.len - 1] == '\n') n else n + 1;
}

/// A pole as an `axis` line takes it: bare when it is one word the lexer reads back, quoted
/// otherwise, so a pole of several words never runs into `and`.
fn pole_name(a: Allocator, name: []const u8) ![]const u8 {
    if (std.mem.indexOfScalar(u8, name, '"') != null) return error.UnwritableName;
    if (std.mem.indexOfScalar(u8, name, ' ') == null) {
        const bare = try room_name(a, name);
        if (bare.ptr == name.ptr) return name;
    }
    return std.fmt.allocPrint(a, "\"{s}\"", .{name});
}

/// `text` with `lines` inserted after line `after`, with no blank line, in the file's own line
/// ending; a file that ends without a newline still does (D-202 item 5).
fn insert_lines(a: Allocator, text: []const u8, after: u32, lines: []const []const u8) !Spliced {
    const eol = line_ending(text);
    const at = line_start(text, after + 1);
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, text[0..at]);
    const open_end = at == text.len and text.len > 0 and text[text.len - 1] != '\n';
    if (open_end) try out.appendSlice(a, eol);
    for (lines, 0..) |l, i| {
        try out.appendSlice(a, l);
        if (!open_end or i + 1 < lines.len) try out.appendSlice(a, eol);
    }
    try out.appendSlice(a, text[at..]);
    return .{ .bytes = out.items, .line = after + 1 };
}

/// The file's line ending: CRLF when its first line ends so, else LF (D-197 item 1).
fn line_ending(text: []const u8) []const u8 {
    const nl = std.mem.indexOfScalar(u8, text, '\n') orelse return "\n";
    return if (nl > 0 and text[nl - 1] == '\r') "\r\n" else "\n";
}

/// Byte offset where 1-based line `n` starts; `text.len` past the last line.
fn line_start(text: []const u8, n: u32) usize {
    if (n <= 1) return 0;
    var count: u32 = 1;
    for (text, 0..) |c, i| if (c == '\n') {
        count += 1;
        if (count == n) return i + 1;
    };
    return text.len;
}

const Spliced = struct { bytes: []u8, line: u32 };

/// `text` with lines `from` to `to` replaced by `lines`, in the file's own line ending; a last
/// line without a newline stays without one.
fn replace_lines(a: Allocator, text: []const u8, from: u32, to: u32, lines: []const []const u8) !Spliced {
    const eol = line_ending(text);
    const start = line_start(text, from);
    const end = line_start(text, to + 1);
    const open_end = end == text.len and text.len > 0 and text[text.len - 1] != '\n';
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, text[0..start]);
    for (lines, 0..) |l, i| {
        try out.appendSlice(a, l);
        if (i + 1 < lines.len or !open_end) try out.appendSlice(a, eol);
    }
    try out.appendSlice(a, text[end..]);
    return .{ .bytes = out.items, .line = from };
}

/// `text` with a blank line and `lines` inserted after line `after`, in the file's own line
/// ending (D-200 item 1).
fn insert_block(a: Allocator, text: []const u8, after: u32, lines: []const []const u8) !Spliced {
    const eol = line_ending(text);
    const at = line_start(text, after + 1);
    var out: std.ArrayList(u8) = .empty;
    try out.appendSlice(a, text[0..at]);
    if (at == text.len and text.len > 0 and text[text.len - 1] != '\n') try out.appendSlice(a, eol);
    try out.appendSlice(a, eol);
    for (lines) |l| {
        try out.appendSlice(a, l);
        try out.appendSlice(a, eol);
    }
    // A blank line after the block too, unless the next line is already blank.
    const rest = text[at..];
    if (rest.len > 0 and rest[0] != '\n' and !std.mem.startsWith(u8, rest, "\r\n")) try out.appendSlice(a, eol);
    try out.appendSlice(a, rest);
    return .{ .bytes = out.items, .line = after + 2 };
}

/// Whether lines `from` to `to` of `text` hold a `#` comment outside a quoted string.
fn has_comment(text: []const u8, from: u32, to: u32) bool {
    const body = text[line_start(text, from)..line_start(text, to + 1)];
    var quoted = false;
    for (body) |c| switch (c) {
        '"' => quoted = !quoted,
        '\n' => quoted = false,
        '#' => if (!quoted) return true,
        else => {},
    };
    return false;
}

fn is_image_word(name: []const u8) bool {
    if (name.len == 0 or name.len > bespoke.image.MAX_NAME or !std.ascii.isAlphabetic(name[0])) return false;
    for (name) |c| if (!std.ascii.isAlphanumeric(c) and c != '_') return false;
    return true;
}

/// `text` with `line` inserted after its line `after` (1-based), or at its end when `after`
/// is 0 or past the end. Every other byte stays: the new line takes the file's own line
/// ending (CRLF when its first line ends so), a byte-order mark stays first, and a file that
/// does not end with a newline still does not (D-197 item 1). Returns the new text and the
/// new line's number.
fn insert_line(allocator: Allocator, text: []const u8, after: u32, line: []const u8) !struct { bytes: []u8, line: u32 } {
    const first_nl = std.mem.indexOfScalar(u8, text, '\n');
    const eol: []const u8 = if (first_nl) |i| (if (i > 0 and text[i - 1] == '\r') "\r\n" else "\n") else "\n";
    // Byte offset where line `after + 1` starts.
    var at: ?usize = null;
    var count: u32 = 1;
    if (after > 0) {
        var i: usize = 0;
        while (i < text.len) : (i += 1) {
            if (text[i] != '\n') continue;
            if (count == after) {
                at = i + 1;
                break;
            }
            count += 1;
        }
    }
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    if (at) |pos| {
        try out.appendSlice(allocator, text[0..pos]);
        try out.appendSlice(allocator, line);
        try out.appendSlice(allocator, eol);
        try out.appendSlice(allocator, text[pos..]);
        return .{ .bytes = try out.toOwnedSlice(allocator), .line = after + 1 };
    }
    // At the end: after the last newline, or after a last line that has none.
    try out.appendSlice(allocator, text);
    const ends_open = text.len > 0 and text[text.len - 1] != '\n';
    if (ends_open) try out.appendSlice(allocator, eol);
    try out.appendSlice(allocator, line);
    if (!ends_open) try out.appendSlice(allocator, eol);
    const lines: u32 = @intCast(std.mem.count(u8, out.items, "\n") + @intFromBool(ends_open));
    return .{ .bytes = try out.toOwnedSlice(allocator), .line = lines };
}

/// Rewrites only the `frames WxH` values on 1-based line `line_no` of `text` (or appends
/// ` frames WxH` before any trailing whitespace or `#` comment if absent), preserving every
/// other byte of the script (D-240).
fn rewrite_image_frames_line(a: Allocator, text: []const u8, line_no: u32, fw: u32, fh: u32) ![]u8 {
    if (line_no == 0) return error.InvalidLine;
    const start = line_start(text, line_no);
    if (start >= text.len) return error.InvalidLine;
    const raw_end = std.mem.indexOfScalarPos(u8, text, start, '\n') orelse text.len;
    const line_end = if (raw_end > start and text[raw_end - 1] == '\r') raw_end - 1 else raw_end;
    const line = text[start..line_end];

    var code_end: usize = line.len;
    var in_quote = false;
    for (line, 0..) |c, idx| {
        if (c == '"') {
            in_quote = !in_quote;
        } else if (c == '#' and !in_quote) {
            code_end = idx;
            break;
        }
    }

    const code = line[0..code_end];
    var i: usize = 0;
    while (i < code.len) {
        while (i < code.len and (code[i] == ' ' or code[i] == '\t')) : (i += 1) {}
        if (i >= code.len) break;
        if (code[i] == '"') {
            i += 1;
            while (i < code.len and code[i] != '"') : (i += 1) {}
            if (i < code.len) i += 1;
            continue;
        }
        const tok_start = i;
        while (i < code.len and code[i] != ' ' and code[i] != '\t' and code[i] != '"') : (i += 1) {}
        if (std.mem.eql(u8, code[tok_start..i], "frames")) {
            var p = i;
            while (p < code.len and (code[p] == ' ' or code[p] == '\t')) : (p += 1) {}
            const val_start = p;
            while (p < code.len and std.ascii.isDigit(code[p])) : (p += 1) {}
            if (p == val_start) return error.InvalidLine;
            while (p < code.len and (code[p] == ' ' or code[p] == '\t')) : (p += 1) {}
            if (p >= code.len or code[p] != 'x') return error.InvalidLine;
            p += 1;
            while (p < code.len and (code[p] == ' ' or code[p] == '\t')) : (p += 1) {}
            const h_start = p;
            while (p < code.len and std.ascii.isDigit(code[p])) : (p += 1) {}
            if (p == h_start) return error.InvalidLine;
            const val_end = p;
            return std.fmt.allocPrint(a, "{s}{d}x{d}{s}", .{
                text[0 .. start + val_start],
                fw,
                fh,
                text[start + val_end ..],
            });
        }
    }

    var trim_end = code_end;
    while (trim_end > 0 and (line[trim_end - 1] == ' ' or line[trim_end - 1] == '\t')) : (trim_end -= 1) {}
    return std.fmt.allocPrint(a, "{s} frames {d}x{d}{s}", .{
        text[0 .. start + trim_end],
        fw,
        fh,
        text[start + trim_end ..],
    });
}

fn beside_script(path: []const u8) bool {
    if (path.len == 0 or path[0] == '/' or std.mem.indexOfScalar(u8, path, '\\') != null) return false;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| if (std.mem.eql(u8, part, "..")) return false;
    return true;
}

/// A table path: relative, `/`-separated, no empty, `.`, or `..` part. The page builds paths
/// from directory handles, so anything else is a page bug, refused rather than guessed at.
fn is_clean_path(path: []const u8) bool {
    if (path.len == 0 or std.mem.indexOfScalar(u8, path, '\\') != null) return false;
    var parts = std.mem.splitScalar(u8, path, '/');
    while (parts.next()) |part| {
        if (part.len == 0 or std.mem.eql(u8, part, ".") or std.mem.eql(u8, part, "..")) return false;
    }
    return true;
}

/// `dir` joined with `path`, dropping empty and `.` parts, into `buf`.
fn join_clean(buf: []u8, dir: []const u8, path: []const u8) ?[]const u8 {
    var len: usize = 0;
    for ([_][]const u8{ dir, path }) |piece| {
        var parts = std.mem.splitScalar(u8, piece, '/');
        while (parts.next()) |part| {
            if (part.len == 0 or std.mem.eql(u8, part, ".")) continue;
            const need = part.len + @as(usize, if (len > 0) 1 else 0);
            if (len + need > buf.len) return null;
            if (len > 0) {
                buf[len] = '/';
                len += 1;
            }
            @memcpy(buf[len .. len + part.len], part);
            len += part.len;
        }
    }
    return buf[0..len];
}

pub const TRACKER_STEP_TICKS: u32 = bespoke.mml.TICKS_PER_WHOLE / 16;
pub const MAX_TRACKER_ROWS: usize = 1024;

const VoiceKind = enum { chip, fm, sid, custom };
const VoiceSpec = struct {
    kind: VoiceKind = .chip,
    index: u8 = 0,
    name: []const u8 = "",
};

const CellKind = enum { rest, note, drum, hold };
const GridCell = struct {
    kind: CellKind = .rest,
    midi: u8 = 0,
    drum: bespoke.mml.Drum = .kick,
    vol: ?u8 = null,
    voice: ?VoiceSpec = null,
    arp: ?bespoke.mml.Arp = null,
    tempo: ?u16 = null,
};

const DecodedMark = struct {
    row: usize,
    name: []const u8,

    fn before(_: void, a: DecodedMark, b: DecodedMark) bool {
        if (a.row != b.row) return a.row < b.row;
        return std.mem.lessThan(u8, a.name, b.name);
    }
};

const DecodedScore = struct {
    editable: bool = true,
    reason: []const u8 = "",
    rows: usize = 0,
    loop_row: ?usize = null,
    tempo: u16 = bespoke.mml.DEFAULT_TEMPO,
    parts: [bespoke.mml.PART_COUNT][]GridCell = .{ &.{}, &.{}, &.{}, &.{} },
    marks: []const DecodedMark = &.{},
};

fn decode_score_grid(a: Allocator, sc: compiler.ScoreInfo, insts: []const compiler.InstrumentInfo) !DecodedScore {
    var out = DecodedScore{};
    var part_lens: [bespoke.mml.PART_COUNT]usize = .{ 0, 0, 0, 0 };
    var part_bufs: [bespoke.mml.PART_COUNT][]GridCell = undefined;
    var marks_list: std.ArrayList(DecodedMark) = .empty;
    for (0..bespoke.mml.PART_COUNT) |i| {
        part_bufs[i] = try a.alloc(GridCell, MAX_TRACKER_ROWS);
        @memset(part_bufs[i], GridCell{});
    }

    var fm_names_list: std.ArrayList([]const u8) = .empty;
    var sid_names_list: std.ArrayList([]const u8) = .empty;
    for (insts) |inst| {
        switch (inst.kind) {
            .fm => try fm_names_list.append(a, inst.name),
            .sid => try sid_names_list.append(a, inst.name),
        }
    }
    const fm_names = fm_names_list.items;
    const sid_names = sid_names_list.items;
    const resolver = bespoke.mml.InstrumentResolver{ .fm_names = fm_names, .sid_names = sid_names };

    var first_tempo: ?u16 = null;
    for (0..bespoke.mml.PART_COUNT) |i| {
        var diag = bespoke.mml.Diagnostic{};
        var parsed = bespoke.mml.parse_with(a, sc.parts[i], bespoke.mml.part_kind(i), resolver, &diag) catch {
            return .{ .editable = false, .reason = diag.message };
        };
        defer parsed.deinit();

        var row: usize = 0;
        var pending_vol: ?u8 = null;
        var pending_voice: ?VoiceSpec = null;
        var pending_arp: ?bespoke.mml.Arp = null;
        var pending_tempo: ?u16 = null;

        for (parsed.events, 0..) |ev, idx| {
            if (parsed.loop_start) |ls| {
                if (ls == idx) {
                    if (out.loop_row) |prior| {
                        if (prior != row) {
                            return .{ .editable = false, .reason = "parts have different loop L positions" };
                        }
                    } else {
                        out.loop_row = row;
                    }
                }
            }
            switch (ev) {
                .tempo => |bpm| {
                    if (first_tempo == null) first_tempo = bpm;
                    pending_tempo = bpm;
                },
                .volume => |v| pending_vol = v,
                .envelope => |n| pending_voice = .{ .kind = .chip, .index = n },
                .fm_preset => |n| pending_voice = .{ .kind = .fm, .index = n },
                .fm_custom => |n| {
                    if (n >= fm_names.len) return .{ .editable = false, .reason = "unknown custom FM instrument" };
                    pending_voice = .{ .kind = .custom, .name = try a.dupe(u8, fm_names[n]) };
                },
                .sid_preset => |n| pending_voice = .{ .kind = .sid, .index = n },
                .sid_custom => |n| {
                    if (n >= sid_names.len) return .{ .editable = false, .reason = "unknown custom SID instrument" };
                    pending_voice = .{ .kind = .custom, .name = try a.dupe(u8, sid_names[n]) };
                },
                .arp => |arp| pending_arp = arp,
                .mark => |mk| {
                    if (row >= MAX_TRACKER_ROWS) {
                        return .{ .editable = false, .reason = "score exceeds 1024 tracker rows" };
                    }
                    const mname = mk.name(sc.parts[i]);
                    const seen_row = for (marks_list.items) |existing| {
                        if (std.mem.eql(u8, existing.name, mname)) break existing.row;
                    } else null;
                    if (seen_row) |prior_row| {
                        if (prior_row != row) return .{ .editable = false, .reason = "parts place the same mark on different rows" };
                    } else {
                        if (marks_list.items.len >= bespoke.mml.MAX_MARKS) {
                            return .{ .editable = false, .reason = "score exceeds 64 marks" };
                        }
                        try marks_list.append(a, .{ .row = row, .name = try a.dupe(u8, mname) });
                    }
                },
                .note, .rest, .hit => {
                    const ticks = ev.ticks();
                    if (ticks == 0 or ticks % TRACKER_STEP_TICKS != 0) {
                        return .{ .editable = false, .reason = "score uses note lengths finer than 16th notes (12 ticks)" };
                    }
                    const steps: usize = @intCast(ticks / TRACKER_STEP_TICKS);
                    if (row + steps > MAX_TRACKER_ROWS) {
                        return .{ .editable = false, .reason = "score exceeds 1024 tracker rows" };
                    }
                    switch (ev) {
                        .note => |n| {
                            part_bufs[i][row] = .{
                                .kind = .note,
                                .midi = n.midi,
                                .vol = pending_vol,
                                .voice = pending_voice,
                                .arp = pending_arp,
                                .tempo = pending_tempo,
                            };
                            for (1..steps) |s| part_bufs[i][row + s].kind = .hold;
                            pending_vol = null;
                            pending_voice = null;
                            pending_arp = null;
                            pending_tempo = null;
                        },
                        .hit => |h| {
                            part_bufs[i][row] = .{
                                .kind = .drum,
                                .drum = h.drum,
                                .vol = pending_vol,
                                .tempo = pending_tempo,
                            };
                            for (1..steps) |s| part_bufs[i][row + s].kind = .hold;
                            pending_vol = null;
                            pending_tempo = null;
                        },
                        .rest => {
                            if (pending_tempo) |t| {
                                part_bufs[i][row].tempo = t;
                                pending_tempo = null;
                            }
                        },
                        else => unreachable,
                    }
                    row += steps;
                },
            }
        }
        part_lens[i] = row;
        if (row > out.rows) out.rows = row;
    }

    if (first_tempo) |t| out.tempo = t;
    for (marks_list.items) |mk| {
        if (mk.row >= out.rows) return .{ .editable = false, .reason = "score has a mark after its last row" };
    }
    std.sort.block(DecodedMark, marks_list.items, {}, DecodedMark.before);
    out.marks = try marks_list.toOwnedSlice(a);
    for (0..bespoke.mml.PART_COUNT) |i| {
        out.parts[i] = part_bufs[i][0..part_lens[i]];
    }
    return out;
}

fn valid_inst_name(name: []const u8) bool {
    if (name.len == 0 or name.len > bespoke.mml.MAX_INSTRUMENT_NAME) return false;
    for (name) |c| {
        const ok = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_';
        if (!ok) return false;
    }
    return true;
}

fn parse_voice_spec(text: []const u8) ?VoiceSpec {
    if (text.len < 2 or text[0] != '@') return null;
    if (text[1] == '(') {
        if (text.len < 4 or text[text.len - 1] != ')') return null;
        const inner = text[2 .. text.len - 1];
        if (!valid_inst_name(inner)) return null;
        return .{ .kind = .custom, .name = inner };
    }
    if (text[1] == 'f') {
        if (text.len != 3 or text[2] < '0' or text[2] > '7') return null;
        return .{ .kind = .fm, .index = text[2] - '0' };
    }
    if (text[1] == 's') {
        if (text.len != 3 or text[2] < '0' or text[2] > '7') return null;
        return .{ .kind = .sid, .index = text[2] - '0' };
    }
    if (text.len != 2 or text[1] < '0' or text[1] > '7') return null;
    return .{ .kind = .chip, .index = text[1] - '0' };
}

fn emit_steps_mml(out: *std.ArrayList(u8), a: Allocator, symbol: []const u8, total_steps: usize) !void {
    const Durations = [_]struct { steps: usize, suffix: []const u8 }{
        .{ .steps = 16, .suffix = "1" },
        .{ .steps = 12, .suffix = "2." },
        .{ .steps = 8, .suffix = "2" },
        .{ .steps = 6, .suffix = "4." },
        .{ .steps = 4, .suffix = "4" },
        .{ .steps = 3, .suffix = "8." },
        .{ .steps = 2, .suffix = "8" },
        .{ .steps = 1, .suffix = "16" },
    };
    var rem = total_steps;
    var first = true;
    while (rem > 0) {
        for (Durations) |d| {
            if (rem >= d.steps) {
                if (!first) try out.append(a, '&');
                try out.appendSlice(a, symbol);
                try out.appendSlice(a, d.suffix);
                rem -= d.steps;
                first = false;
                break;
            }
        }
    }
}

fn serialize_grid_to_mml(
    a: Allocator,
    cells: []const GridCell,
    rows: usize,
    loop_row: ?usize,
    is_percussion: bool,
    base_tempo: ?u16,
    marks: []const DecodedMark,
) ![]const u8 {
    return serialize_grid_to_mml_opts(a, cells, rows, loop_row, is_percussion, base_tempo, false, false, marks);
}

fn row_has_mark(marks: []const DecodedMark, row: usize) bool {
    for (marks) |mk| if (mk.row == row) return true;
    return false;
}

fn serialize_grid_to_mml_opts(
    a: Allocator,
    cells: []const GridCell,
    rows: usize,
    loop_row: ?usize,
    is_percussion: bool,
    base_tempo: ?u16,
    force_first_oct: bool,
    emit_empty_rests: bool,
    marks: []const DecodedMark,
) ![]const u8 {
    var has_content = emit_empty_rests or loop_row != null or base_tempo != null or marks.len > 0;
    if (!has_content) {
        for (cells[0..rows]) |c| {
            if (c.kind != .rest or c.vol != null or c.voice != null or c.arp != null or c.tempo != null) {
                has_content = true;
                break;
            }
        }
    }
    if (!has_content or rows == 0) return "";

    var out: std.ArrayList(u8) = .empty;
    var cur_oct: i32 = @intCast(bespoke.mml.DEFAULT_OCTAVE);
    var first_note = force_first_oct;
    var started_tokens = false;
    var last_midi: ?u8 = null;
    var last_drum: ?bespoke.mml.Drum = null;

    const note_names = [12][]const u8{ "c", "c+", "d", "d+", "e", "f", "f+", "g", "g+", "a", "a+", "b" };

    var r: usize = 0;
    while (r < rows) {
        if (loop_row) |lr| {
            if (lr == r) {
                if (started_tokens) try out.append(a, ' ');
                try out.append(a, 'L');
                started_tokens = true;
            }
        }
        for (marks) |mk| {
            if (mk.row == r) {
                if (started_tokens) try out.append(a, ' ');
                try out.print(a, "!{s}", .{mk.name});
                started_tokens = true;
            }
        }
        const c = cells[r];
        const t_val: ?u16 = if (r == 0 and c.tempo == null) base_tempo else c.tempo;
        if (t_val) |bpm| {
            if (started_tokens) try out.append(a, ' ');
            try out.print(a, "t{d}", .{bpm});
            started_tokens = true;
        }
        if (c.vol) |v| {
            if (started_tokens) try out.append(a, ' ');
            try out.print(a, "v{d}", .{v});
            started_tokens = true;
        }
        if (!is_percussion) {
            if (c.voice) |vs| {
                if (started_tokens) try out.append(a, ' ');
                switch (vs.kind) {
                    .chip => try out.print(a, "@{d}", .{vs.index}),
                    .fm => try out.print(a, "@f{d}", .{vs.index}),
                    .sid => try out.print(a, "@s{d}", .{vs.index}),
                    .custom => try out.print(a, "@({s})", .{vs.name}),
                }
                started_tokens = true;
            }
            if (c.arp) |arp| {
                if (started_tokens) try out.append(a, ' ');
                if (arp.len <= 1) {
                    try out.appendSlice(a, "A0");
                } else {
                    try out.print(a, "A{d},{d}", .{ arp.offsets[1], arp.offsets[2] });
                }
                started_tokens = true;
            }
        }

        const effective_note: ?u8 = if (c.kind == .note) c.midi else if (c.kind == .hold) last_midi else null;
        const effective_drum: ?bespoke.mml.Drum = if (c.kind == .drum) c.drum else if (c.kind == .hold) last_drum else null;
        if (effective_note != null and !is_percussion) {
            const midi = effective_note.?;
            last_midi = midi;
            last_drum = null;
            var steps: usize = 1;
            while (r + steps < rows and cells[r + steps].kind == .hold) : (steps += 1) {
                if (loop_row) |lr| {
                    if (r + steps == lr) break;
                }
                if (row_has_mark(marks, r + steps)) break;
            }
            const oct: i32 = @divFloor(@as(i32, midi), 12) - 1;
            const semi: usize = @intCast(@mod(@as(i32, midi), 12));
            if (oct != cur_oct or first_note) {
                if (started_tokens) try out.append(a, ' ');
                try out.print(a, "o{d}", .{oct});
                cur_oct = oct;
                started_tokens = true;
            }
            first_note = false;
            if (started_tokens) try out.append(a, ' ');
            try emit_steps_mml(&out, a, note_names[semi], steps);
            started_tokens = true;
            r += steps;
        } else if (effective_drum != null and is_percussion) {
            const drm = effective_drum.?;
            last_drum = drm;
            last_midi = null;
            var steps: usize = 1;
            while (r + steps < rows and cells[r + steps].kind == .hold) : (steps += 1) {
                if (loop_row) |lr| {
                    if (r + steps == lr) break;
                }
                if (row_has_mark(marks, r + steps)) break;
            }
            const sym = switch (drm) {
                .kick => "k",
                .snare => "s",
                .hat => "h",
            };
            if (started_tokens) try out.append(a, ' ');
            try emit_steps_mml(&out, a, sym, steps);
            started_tokens = true;
            r += steps;
        } else {
            last_midi = null;
            last_drum = null;
            var steps: usize = 1;
            while (r + steps < rows) : (steps += 1) {
                if (loop_row) |lr| {
                    if (r + steps == lr) break;
                }
                if (row_has_mark(marks, r + steps)) break;
                const next = cells[r + steps];
                if (next.kind != .rest and next.kind != .hold) break;
                if (next.vol != null or next.voice != null or next.arp != null or next.tempo != null) break;
            }
            if (started_tokens) try out.append(a, ' ');
            try emit_steps_mml(&out, a, "r", steps);
            started_tokens = true;
            r += steps;
        }
    }
    return out.toOwnedSlice(a);
}

fn serialize_score_with_patterns(
    a: Allocator,
    cells: []const GridCell,
    rows: usize,
    pat_rows: usize,
    loop_row: ?usize,
    is_percussion: bool,
    base_tempo: ?u16,
    marks: []const DecodedMark,
) ![]const u8 {
    var has_content = loop_row != null or base_tempo != null or marks.len > 0;
    if (!has_content) {
        for (cells[0..rows]) |c| {
            if (c.kind != .rest or c.vol != null or c.voice != null or c.arp != null or c.tempo != null) {
                has_content = true;
                break;
            }
        }
    }
    if (!has_content or rows == 0) return "";

    const num_pats = rows / pat_rows;
    const segs = try a.alloc([]const u8, num_pats);
    const seg_has_inner_loop = try a.alloc(bool, num_pats);
    const seg_loop_before = try a.alloc(bool, num_pats);
    const seg_has_mark = try a.alloc(bool, num_pats);

    for (0..num_pats) |k| {
        const start = k * pat_rows;
        const end = start + pat_rows;
        const loop_before = if (loop_row) |lr| lr == start else false;
        const local_lr: ?usize = if (loop_row) |lr| (if (lr > start and lr < end) lr - start else null) else null;
        var local_marks: std.ArrayList(DecodedMark) = .empty;
        for (marks) |mk| {
            if (mk.row >= start and mk.row < end) {
                try local_marks.append(a, .{ .row = mk.row - start, .name = mk.name });
            }
        }
        seg_loop_before[k] = loop_before;
        seg_has_inner_loop[k] = local_lr != null;
        seg_has_mark[k] = local_marks.items.len > 0;
        segs[k] = try serialize_grid_to_mml_opts(a, cells[start..end], pat_rows, local_lr, is_percussion, null, true, true, local_marks.items);
    }

    var out: std.ArrayList(u8) = .empty;
    var started = false;
    if (base_tempo) |bpm| {
        try out.print(a, "t{d}", .{bpm});
        started = true;
    }

    var k: usize = 0;
    while (k < num_pats) {
        if (seg_loop_before[k]) {
            if (started) try out.append(a, ' ');
            try out.append(a, 'L');
            started = true;
        }
        var count: usize = 1;
        if (!seg_has_inner_loop[k] and !seg_has_mark[k]) {
            while (k + count < num_pats) : (count += 1) {
                if (seg_loop_before[k + count] or seg_has_inner_loop[k + count] or seg_has_mark[k + count]) break;
                if (!std.mem.eql(u8, segs[k + count], segs[k])) break;
            }
        }
        if (started) try out.append(a, ' ');
        if (count >= 2) {
            try out.print(a, "[ {s} ]{d}", .{ segs[k], count });
        } else {
            try out.appendSlice(a, segs[k]);
        }
        started = true;
        k += count;
    }
    return out.toOwnedSlice(a);
}

const MusicGuardReq = struct {
    negated: bool = false,
    relation: []const u8 = "",
    args: []const []const u8 = &.{},
};

const ScoreMarkReq = struct {
    row: usize,
    name: []const u8,
};

const ScoreJumpReq = struct {
    from: []const u8,
    to: []const u8,
    score: ?[]const u8 = null,
    negated: bool = false,
    relation: []const u8 = "",
    args: []const []const u8 = &.{},
};

const ScoreLayerReq = struct {
    negated: bool = false,
    relation: []const u8 = "",
    args: []const []const u8 = &.{},
    fade: u8 = bespoke.mml.DEFAULT_LAYER_FADE,
};

const ScoreFadeReq = struct {
    param: []const u8 = "",
    target: i32 = 100,
    beats: u8 = bespoke.mml.DEFAULT_LAYER_FADE,
    negated: bool = false,
    relation: []const u8 = "",
    args: []const []const u8 = &.{},
};

const ScoreCellReq = struct {
    row: usize,
    kind: []const u8,
    midi: ?u8 = null,
    drum: ?[]const u8 = null,
    vol: ?u8 = null,
    voice: ?[]const u8 = null,
    arp: ?[]const i8 = null,
    tempo: ?u16 = null,
};

const ScoreWriteReq = struct {
    name: []const u8,
    create: bool = false,
    scenes: []const []const u8 = &.{},
    rows: usize,
    pat_rows: ?usize = null,
    tempo: u16 = bespoke.mml.DEFAULT_TEMPO,
    loop_row: ?usize = null,
    parts: [bespoke.mml.PART_COUNT][]const ScoreCellReq = .{ &.{}, &.{}, &.{}, &.{} },
    marks: []const ScoreMarkReq = &.{},
    layers: [bespoke.mml.PART_COUNT]?ScoreLayerReq = .{ null, null, null, null },
    jumps: []const ScoreJumpReq = &.{},
    fades: []const ScoreFadeReq = &.{},
    leave_at_mark: bool = false,
};

fn valid_cap_ident(name: []const u8) bool {
    if (name.len == 0 or name.len > bespoke.mml.MAX_MARK_NAME) return false;
    if (name[0] < 'A' or name[0] > 'Z') return false;
    for (name[1..]) |c| {
        const ok = (c >= 'a' and c <= 'z') or (c >= 'A' and c <= 'Z') or (c >= '0' and c <= '9') or c == '_';
        if (!ok) return false;
    }
    return true;
}

fn valid_guard_arg(arg: []const u8) bool {
    if (arg.len == 0 or arg.len > bespoke.mml.MAX_MARK_NAME) return false;
    if (arg[0] >= '0' and arg[0] <= '9') {
        for (arg[1..]) |c| if (c < '0' or c > '9') return false;
        return true;
    }
    return valid_cap_ident(arg);
}

fn write_guard_json(w: *Json, negated: bool, relation: []const u8, args: []const []const u8, leading_comma: bool) !void {
    if (leading_comma) try w.raw(",");
    try w.raw("\"negated\":");
    try w.raw(if (negated) "true" else "false");
    try w.raw(",\"relation\":");
    try w.string(relation);
    try w.raw(",\"args\":[");
    for (args, 0..) |arg, ai| {
        if (ai > 0) try w.raw(",");
        try w.string(arg);
    }
    try w.raw("]");
}

fn append_music_guard(out: *std.ArrayList(u8), a: Allocator, g: MusicGuardReq) !?[]const u8 {
    if (!valid_cap_ident(g.relation)) return "music guard relation must start with a capital letter";
    if (g.args.len == 0 or g.args.len > 2) return "music guard needs 1 or 2 arguments";
    for (g.args) |arg| {
        if (!valid_guard_arg(arg)) return "music guard arguments must be capitalized names or numbers";
    }
    try out.appendSlice(a, if (g.negated) "while not " else "while ");
    try out.appendSlice(a, g.relation);
    try out.append(a, '(');
    for (g.args, 0..) |arg, i| {
        if (i > 0) try out.appendSlice(a, ", ");
        try out.appendSlice(a, arg);
    }
    try out.append(a, ')');
    return null;
}

fn serialize_score_req_parts(a: Allocator, req: ScoreWriteReq, out_parts: *[bespoke.mml.PART_COUNT][]const u8) !?[]const u8 {
    if (req.marks.len > bespoke.mml.MAX_MARKS) return "a score holds at most 64 marks";
    const sorted_marks = try a.alloc(DecodedMark, req.marks.len);
    for (req.marks, 0..) |mk, i| {
        if (mk.row >= req.rows) return "mark row out of bounds";
        if (!valid_cap_ident(mk.name)) return "a mark is ! and a capitalized name";
        for (req.marks[0..i]) |prior| {
            if (std.mem.eql(u8, prior.name, mk.name)) return "a score names each mark once";
        }
        sorted_marks[i] = .{ .row = mk.row, .name = mk.name };
    }
    std.sort.block(DecodedMark, sorted_marks, {}, DecodedMark.before);

    var grid: [bespoke.mml.PART_COUNT][]GridCell = undefined;
    for (0..bespoke.mml.PART_COUNT) |pi| {
        grid[pi] = try a.alloc(GridCell, req.rows);
        @memset(grid[pi], GridCell{});
        for (req.parts[pi]) |cr| {
            if (cr.row >= req.rows) return "cell row out of bounds";
            var cell = GridCell{};
            if (std.mem.eql(u8, cr.kind, "note")) {
                cell.kind = .note;
                cell.midi = cr.midi orelse return "note cell missing midi";
            } else if (std.mem.eql(u8, cr.kind, "drum")) {
                cell.kind = .drum;
                const dname = cr.drum orelse return "drum cell missing drum";
                cell.drum = std.meta.stringToEnum(bespoke.mml.Drum, dname) orelse return "unknown drum";
            } else if (std.mem.eql(u8, cr.kind, "hold")) {
                cell.kind = .hold;
            } else if (std.mem.eql(u8, cr.kind, "rest")) {
                cell.kind = .rest;
            } else {
                return "unknown cell kind";
            }
            cell.vol = cr.vol;
            cell.tempo = cr.tempo;
            if (cr.voice) |vstr| {
                cell.voice = parse_voice_spec(vstr) orelse return "invalid voice preset";
            }
            if (cr.arp) |arr| {
                if (arr.len != 3) return "arp must have 3 elements";
                cell.arp = .{ .offsets = .{ arr[0], arr[1], arr[2] }, .len = 3 };
            }
            grid[pi][cr.row] = cell;
        }
    }
    for (0..bespoke.mml.PART_COUNT) |pi| {
        const base_tempo: ?u16 = if (pi == 0) req.tempo else null;
        const part_marks: []const DecodedMark = if (pi == 0) sorted_marks else &.{};
        out_parts[pi] = if (req.pat_rows) |pr|
            try serialize_score_with_patterns(a, grid[pi], req.rows, pr, req.loop_row, pi == 3, base_tempo, part_marks)
        else
            try serialize_grid_to_mml(a, grid[pi], req.rows, req.loop_row, pi == 3, base_tempo, part_marks);
    }
    return null;
}

const FmOpReq = struct {
    mult: u8 = 2,
    detune: i32 = 0,
    wave: []const u8 = "sine",
    level: u8 = 255,
    attack: u16 = 0,
    decay: u16 = 0,
    sustain: u16 = 256,
    release: u16 = 40,
};

const FmPatchReq = struct {
    algorithm: []const u8 = "fm",
    feedback: u8 = 0,
    modulator: FmOpReq = .{},
    carrier: FmOpReq = .{},
};

const SidWaveReq = struct {
    triangle: bool = false,
    saw: bool = false,
    pulse: bool = true,
    noise: bool = false,
};

const SidPatchReq = struct {
    wave: SidWaveReq = .{},
    duty: u16 = 0x8000,
    pwm_rate: u32 = 0,
    pwm_depth: u16 = 0,
    hard_sync: bool = false,
    ring_mod: bool = false,
    sync_semitones: i8 = 0,
    sync_detune: i32 = 0,
    filter_mode: []const u8 = "off",
    cutoff: u16 = 12000,
    cutoff_sweep: i16 = 0,
    resonance: u8 = 0,
    attack: u16 = 0,
    decay: u16 = 0,
    sustain: u16 = 256,
    release: u16 = 40,
    arp_len: u8 = 1,
    arp_offsets: [3]i8 = .{ 0, 0, 0 },
    arp_samples: u16 = 882,
};

const InstrumentWriteReq = struct {
    name: []const u8 = "",
    kind: []const u8 = "fm",
    create: bool = false,
    delete: bool = false,
    fm: ?FmPatchReq = null,
    sid: ?SidPatchReq = null,
};

const PatchError = error{
    InvalidAlgorithm,
    InvalidFeedback,
    InvalidFmMult,
    InvalidFmWave,
    InvalidSustain,
    EmptySidWave,
    InvalidSidDuty,
    InvalidSidSyncSemitones,
    InvalidSidFilterMode,
    InvalidSidCutoff,
    InvalidSidArp,
    InvalidKind,
};

fn patch_err_message(err: PatchError) []const u8 {
    return switch (err) {
        error.InvalidAlgorithm => "algorithm must be 'fm' or 'additive'",
        error.InvalidFeedback => "feedback must be 0 to 7",
        error.InvalidFmMult => "operator mult must be 1 to 255",
        error.InvalidFmWave => "operator wave must be sine, half_sine, abs_sine, or quarter_sine",
        error.InvalidSustain => "sustain must be 0 to 256",
        error.EmptySidWave => "SID instrument needs at least one waveform (triangle, saw, pulse, or noise)",
        error.InvalidSidDuty => "SID duty must be 2048 to 63488",
        error.InvalidSidSyncSemitones => "SID sync semitones must be -24 to 24",
        error.InvalidSidFilterMode => "SID filter mode must be off, low_pass, band_pass, or high_pass",
        error.InvalidSidCutoff => "SID cutoff must be 128 to 16384",
        error.InvalidSidArp => "SID arp offsets must be -24 to 24 and samples 1 to 65535",
        error.InvalidKind => "instrument kind must be 'fm' or 'sid'",
    };
}

fn op_req_to_op(req: FmOpReq) PatchError!bespoke.mml.FmOp {
    if (req.mult == 0) return error.InvalidFmMult;
    if (req.sustain > 256) return error.InvalidSustain;
    const wave: bespoke.mml.FmWave = if (std.mem.eql(u8, req.wave, "sine"))
        .sine
    else if (std.mem.eql(u8, req.wave, "half_sine"))
        .half_sine
    else if (std.mem.eql(u8, req.wave, "abs_sine"))
        .abs_sine
    else if (std.mem.eql(u8, req.wave, "quarter_sine"))
        .quarter_sine
    else
        return error.InvalidFmWave;
    return .{
        .mult = req.mult,
        .detune = req.detune,
        .wave = wave,
        .level = req.level,
        .attack = req.attack,
        .decay = req.decay,
        .sustain = req.sustain,
        .release = req.release,
    };
}

fn fm_req_to_patch(req: FmPatchReq) PatchError!bespoke.mml.FmPatch {
    const algo: bespoke.mml.FmAlgorithm = if (std.mem.eql(u8, req.algorithm, "fm"))
        .fm
    else if (std.mem.eql(u8, req.algorithm, "additive"))
        .additive
    else
        return error.InvalidAlgorithm;
    if (req.feedback > 7) return error.InvalidFeedback;
    return .{
        .algorithm = algo,
        .feedback = @intCast(req.feedback),
        .modulator = try op_req_to_op(req.modulator),
        .carrier = try op_req_to_op(req.carrier),
    };
}

fn sid_req_to_patch(req: SidPatchReq) PatchError!bespoke.mml.SidPatch {
    if (!req.wave.triangle and !req.wave.saw and !req.wave.pulse and !req.wave.noise) return error.EmptySidWave;
    if (req.duty < 2048 or req.duty > 63488) return error.InvalidSidDuty;
    if (req.sync_semitones < -24 or req.sync_semitones > 24) return error.InvalidSidSyncSemitones;
    const mode: bespoke.mml.SidFilterMode = if (std.mem.eql(u8, req.filter_mode, "off"))
        .off
    else if (std.mem.eql(u8, req.filter_mode, "low_pass"))
        .low_pass
    else if (std.mem.eql(u8, req.filter_mode, "band_pass"))
        .band_pass
    else if (std.mem.eql(u8, req.filter_mode, "high_pass"))
        .high_pass
    else
        return error.InvalidSidFilterMode;
    if (req.cutoff < 128 or req.cutoff > 16384) return error.InvalidSidCutoff;
    if (req.sustain > 256) return error.InvalidSustain;
    if (req.arp_len < 1 or req.arp_len > 3 or req.arp_samples == 0) return error.InvalidSidArp;
    for (req.arp_offsets) |o| {
        if (o < -24 or o > 24) return error.InvalidSidArp;
    }
    return .{
        .wave = .{
            .triangle = req.wave.triangle,
            .saw = req.wave.saw,
            .pulse = req.wave.pulse,
            .noise = req.wave.noise,
        },
        .duty = req.duty,
        .pwm_rate = req.pwm_rate,
        .pwm_depth = req.pwm_depth,
        .hard_sync = req.hard_sync,
        .ring_mod = req.ring_mod,
        .sync_semitones = req.sync_semitones,
        .sync_detune = req.sync_detune,
        .filter_mode = mode,
        .cutoff = req.cutoff,
        .cutoff_sweep = req.cutoff_sweep,
        .resonance = req.resonance,
        .attack = req.attack,
        .decay = req.decay,
        .sustain = req.sustain,
        .release = req.release,
        .arp_offsets = .{ 0, req.arp_offsets[1], req.arp_offsets[2] },
        .arp_len = req.arp_len,
        .arp_samples = req.arp_samples,
    };
}

fn format_fm_op_line(a: Allocator, role: []const u8, op: bespoke.mml.FmOp) ![]const u8 {
    return std.fmt.allocPrint(
        a,
        "  {s} mult {d}, detune {d}, wave {s}, level {d}, attack {d}, decay {d}, sustain {d}, release {d}",
        .{ role, op.mult, op.detune, @tagName(op.wave), op.level, op.attack, op.decay, op.sustain, op.release },
    );
}

fn format_fm_instrument_lines(a: Allocator, lines: *std.ArrayList([]const u8), name: []const u8, p: bespoke.mml.FmPatch) !void {
    try lines.append(a, try std.fmt.allocPrint(a, "instrument {s} fm:", .{name}));
    try lines.append(a, try std.fmt.allocPrint(a, "  algorithm {s}", .{@tagName(p.algorithm)}));
    try lines.append(a, try std.fmt.allocPrint(a, "  feedback {d}", .{p.feedback}));
    try lines.append(a, try format_fm_op_line(a, "modulator", p.modulator));
    try lines.append(a, try format_fm_op_line(a, "carrier", p.carrier));
}

fn format_sid_instrument_lines(a: Allocator, lines: *std.ArrayList([]const u8), name: []const u8, p: bespoke.mml.SidPatch) !void {
    try lines.append(a, try std.fmt.allocPrint(a, "instrument {s} sid:", .{name}));
    var wave_buf: std.ArrayList(u8) = .empty;
    try wave_buf.appendSlice(a, "  wave ");
    var any_w = false;
    inline for (.{
        .{ p.wave.triangle, "triangle" },
        .{ p.wave.saw, "saw" },
        .{ p.wave.pulse, "pulse" },
        .{ p.wave.noise, "noise" },
    }) |entry| {
        if (entry[0]) {
            if (any_w) try wave_buf.appendSlice(a, ", ");
            try wave_buf.appendSlice(a, entry[1]);
            any_w = true;
        }
    }
    try lines.append(a, try wave_buf.toOwnedSlice(a));
    try lines.append(a, try std.fmt.allocPrint(a, "  duty {d}", .{p.duty}));
    try lines.append(a, try std.fmt.allocPrint(a, "  pwm rate {d}, depth {d}", .{ p.pwm_rate, p.pwm_depth }));
    try lines.append(a, try std.fmt.allocPrint(
        a,
        "  sync hard {s}, ring {s}, semitones {d}, detune {d}",
        .{ if (p.hard_sync) "true" else "false", if (p.ring_mod) "true" else "false", p.sync_semitones, p.sync_detune },
    ));
    try lines.append(a, try std.fmt.allocPrint(
        a,
        "  filter mode {s}, cutoff {d}, sweep {d}, resonance {d}",
        .{ @tagName(p.filter_mode), p.cutoff, p.cutoff_sweep, p.resonance },
    ));
    try lines.append(a, try std.fmt.allocPrint(
        a,
        "  envelope attack {d}, decay {d}, sustain {d}, release {d}",
        .{ p.attack, p.decay, p.sustain, p.release },
    ));
    if (p.arp_len <= 1) {
        try lines.append(a, try std.fmt.allocPrint(a, "  arp off, samples {d}", .{p.arp_samples}));
    } else {
        try lines.append(a, try std.fmt.allocPrint(a, "  arp offsets {d} {d}, samples {d}", .{ p.arp_offsets[1], p.arp_offsets[2], p.arp_samples }));
    }
}

fn write_fm_op_json(w: *Json, op: bespoke.mml.FmOp) !void {
    try w.raw("{\"mult\":");
    try w.number(op.mult);
    try w.raw(",\"detune\":");
    try w.number(op.detune);
    try w.raw(",\"wave\":");
    try w.string(@tagName(op.wave));
    try w.raw(",\"level\":");
    try w.number(op.level);
    try w.raw(",\"attack\":");
    try w.number(op.attack);
    try w.raw(",\"decay\":");
    try w.number(op.decay);
    try w.raw(",\"sustain\":");
    try w.number(op.sustain);
    try w.raw(",\"release\":");
    try w.number(op.release);
    try w.raw("}");
}

fn write_instrument_json(
    p: *Project,
    w: *Json,
    buf: *[1024]u8,
    main_path: []const u8,
    dir: []const u8,
    inst: compiler.InstrumentInfo,
) !void {
    try w.raw("{\"name\":");
    try w.string(inst.name);
    try w.raw(",\"kind\":");
    try w.string(@tagName(inst.kind));
    try w.raw(",\"block\":");
    try p.json_lines(w, buf, main_path, dir, inst.block);
    try w.raw("}");
    if (inst.fm) |fm| {
        try w.raw(",\"fm\":{\"algorithm\":");
        try w.string(@tagName(fm.algorithm));
        try w.raw(",\"feedback\":");
        try w.number(fm.feedback);
        try w.raw(",\"modulator\":");
        try write_fm_op_json(w, fm.modulator);
        try w.raw(",\"carrier\":");
        try write_fm_op_json(w, fm.carrier);
        try w.raw("}");
    }
    if (inst.sid) |sid| {
        try w.raw(",\"sid\":{\"wave\":{\"triangle\":");
        try w.raw(if (sid.wave.triangle) "true" else "false");
        try w.raw(",\"saw\":");
        try w.raw(if (sid.wave.saw) "true" else "false");
        try w.raw(",\"pulse\":");
        try w.raw(if (sid.wave.pulse) "true" else "false");
        try w.raw(",\"noise\":");
        try w.raw(if (sid.wave.noise) "true" else "false");
        try w.raw("},\"duty\":");
        try w.number(sid.duty);
        try w.raw(",\"pwm_rate\":");
        try w.number(sid.pwm_rate);
        try w.raw(",\"pwm_depth\":");
        try w.number(sid.pwm_depth);
        try w.raw(",\"hard_sync\":");
        try w.raw(if (sid.hard_sync) "true" else "false");
        try w.raw(",\"ring_mod\":");
        try w.raw(if (sid.ring_mod) "true" else "false");
        try w.raw(",\"sync_semitones\":");
        try w.number(sid.sync_semitones);
        try w.raw(",\"sync_detune\":");
        try w.number(sid.sync_detune);
        try w.raw(",\"filter_mode\":");
        try w.string(@tagName(sid.filter_mode));
        try w.raw(",\"cutoff\":");
        try w.number(sid.cutoff);
        try w.raw(",\"cutoff_sweep\":");
        try w.number(sid.cutoff_sweep);
        try w.raw(",\"resonance\":");
        try w.number(sid.resonance);
        try w.raw(",\"attack\":");
        try w.number(sid.attack);
        try w.raw(",\"decay\":");
        try w.number(sid.decay);
        try w.raw(",\"sustain\":");
        try w.number(sid.sustain);
        try w.raw(",\"release\":");
        try w.number(sid.release);
        try w.raw(",\"arp_len\":");
        try w.number(sid.arp_len);
        try w.raw(",\"arp_offsets\":[");
        try w.number(sid.arp_offsets[0]);
        try w.raw(",");
        try w.number(sid.arp_offsets[1]);
        try w.raw(",");
        try w.number(sid.arp_offsets[2]);
        try w.raw("],\"arp_samples\":");
        try w.number(sid.arp_samples);
        try w.raw("}");
    }
    try w.raw("}");
}

/// Real-time audio preview and transport synthesizer for the Studio Music Tracker (P55-04, P55-05).
/// Runs the engine's `ChiptuneSynth` (chiptune `@0..@7`, FM `@f0..@f7`, SID `@s0..@s7`, custom `@(Name)`, drums)
/// so preview audio matches desktop and browser runtime output identically.
pub const TrackerAudio = struct {
    backing_allocator: Allocator,
    play_arena: std.heap.ArenaAllocator,
    aud_arena: std.heap.ArenaAllocator,
    inst_arena: std.heap.ArenaAllocator,
    fm_patches: []const bespoke.audio.FmPatch = &.{},
    sid_patches: []const bespoke.audio.SidPatch = &.{},
    fm_names: []const []const u8 = &.{},
    sid_names: []const []const u8 = &.{},
    aud_fm: [1]bespoke.audio.FmPatch = undefined,
    aud_sid: [1]bespoke.audio.SidPatch = undefined,
    synth: bespoke.audio.ChiptuneSynth = .{},
    audition: bespoke.audio.ChiptuneSynth = .{},
    pcm: [2048]i16 = @splat(0),
    aud_pcm: [2048]i16 = @splat(0),
    parsed: [bespoke.mml.PART_COUNT]bespoke.mml.Score = undefined,
    mml_score: bespoke.audio.MmlScore = .{},
    music: [1]bespoke.audio.Music = .{.{ .name = "tracker" }},
    soundtrack: bespoke.audio.Soundtrack = .{},
    aud_parsed: [bespoke.mml.PART_COUNT]bespoke.mml.Score = undefined,
    aud_score: bespoke.audio.MmlScore = .{},
    aud_music: [1]bespoke.audio.Music = .{.{ .name = "audition" }},
    aud_soundtrack: bespoke.audio.Soundtrack = .{},
    total_rows: usize = 0,
    loop_row: ?usize = null,
    playing: bool = false,
    auditioning: bool = false,

    pub fn init(allocator: Allocator) TrackerAudio {
        return .{
            .backing_allocator = allocator,
            .play_arena = std.heap.ArenaAllocator.init(allocator),
            .aud_arena = std.heap.ArenaAllocator.init(allocator),
            .inst_arena = std.heap.ArenaAllocator.init(allocator),
        };
    }

    pub fn deinit(self: *TrackerAudio) void {
        self.synth.set_soundtrack(null);
        self.audition.set_soundtrack(null);
        self.play_arena.deinit();
        self.aud_arena.deinit();
        self.inst_arena.deinit();
    }

    pub fn sync_from_project(self: *TrackerAudio, proj: *Project, main_path: []const u8) !void {
        const source = proj.find(main_path) orelse return;
        var tmp = std.heap.ArenaAllocator.init(self.backing_allocator);
        defer tmp.deinit();
        var reader = Reader{ .project = proj, .dir = "" };
        const insts = compiler.instrument_sources(tmp.allocator(), source, reader.source()) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return,
        };
        try self.sync_instruments(insts);
    }

    pub fn sync_instruments(self: *TrackerAudio, insts: []const compiler.InstrumentInfo) !void {
        // Stop playback first so audio threads/synths never reference freed patch slices.
        self.stop();
        self.auditioning = false;
        self.audition.set_track(null);
        self.mml_score.fm_patches = &.{};
        self.mml_score.sid_patches = &.{};
        self.aud_score.fm_patches = &.{};
        self.aud_score.sid_patches = &.{};
        _ = self.inst_arena.reset(.retain_capacity);
        const a = self.inst_arena.allocator();

        var fm_p: std.ArrayList(bespoke.audio.FmPatch) = .empty;
        var sid_p: std.ArrayList(bespoke.audio.SidPatch) = .empty;
        var fm_n: std.ArrayList([]const u8) = .empty;
        var sid_n: std.ArrayList([]const u8) = .empty;
        for (insts) |inst| {
            switch (inst.kind) {
                .fm => {
                    try fm_p.append(a, inst.fm.?);
                    try fm_n.append(a, try a.dupe(u8, inst.name));
                },
                .sid => {
                    try sid_p.append(a, inst.sid.?);
                    try sid_n.append(a, try a.dupe(u8, inst.name));
                },
            }
        }
        self.fm_patches = fm_p.items;
        self.sid_patches = sid_p.items;
        self.fm_names = fm_n.items;
        self.sid_names = sid_n.items;
    }

    fn resolver(self: *const TrackerAudio) bespoke.mml.InstrumentResolver {
        return .{ .fm_names = self.fm_names, .sid_names = self.sid_names };
    }

    pub fn stop(self: *TrackerAudio) void {
        self.playing = false;
        self.synth.set_track(null);
    }

    pub fn set_mute_mask(self: *TrackerAudio, mask: u8) void {
        self.synth.part_mute_mask = mask & 0x0F;
    }

    pub fn play(self: *TrackerAudio, json_req: []const u8, mute_mask: u8) !bool {
        _ = self.play_arena.reset(.retain_capacity);
        const a = self.play_arena.allocator();
        const parsed_req = std.json.parseFromSlice(ScoreWriteReq, a, json_req, .{ .ignore_unknown_fields = true }) catch
            return false;
        const req = parsed_req.value;
        if (req.rows == 0 or req.rows > MAX_TRACKER_ROWS) return false;
        if (req.loop_row) |lr| if (lr >= req.rows) return false;
        if (req.pat_rows) |pr| if (pr == 0 or pr > MAX_TRACKER_ROWS or req.rows % pr != 0) return false;

        var mml_parts: [bespoke.mml.PART_COUNT][]const u8 = undefined;
        if ((try serialize_score_req_parts(a, req, &mml_parts)) != null) return false;

        const res = self.resolver();
        self.mml_score = .{ .fm_patches = self.fm_patches, .sid_patches = self.sid_patches };
        var diag: bespoke.mml.Diagnostic = .{};
        for (0..bespoke.mml.PART_COUNT) |pi| {
            const kind: bespoke.mml.TrackKind = if (pi == 3) .percussion else .melodic;
            if (mml_parts[pi].len == 0) {
                self.parsed[pi] = .{
                    .kind = kind,
                    .events = &.{},
                    .loop_start = null,
                    .total_ticks = 0,
                    .allocator = a,
                };
            } else {
                self.parsed[pi] = bespoke.mml.parse_with(a, mml_parts[pi], kind, res, &diag) catch return false;
            }
            self.mml_score.parts[pi] = bespoke.audio.MmlTrack.of(&self.parsed[pi]);
        }

        self.music[0] = .{ .name = "tracker", .score = &self.mml_score };
        self.soundtrack = .{ .tracks = &self.music };
        self.synth.set_soundtrack(&self.soundtrack);
        self.synth.part_mute_mask = mute_mask & 0x0F;
        self.synth.set_track(0);
        self.total_rows = req.rows;
        self.loop_row = req.loop_row;
        self.playing = true;
        return true;
    }

    pub fn audition_note(self: *TrackerAudio, ch: u8, midi_or_drum: u8, vol: u8, preset: []const u8) !bool {
        if (ch >= bespoke.mml.PART_COUNT) return false;
        _ = self.aud_arena.reset(.retain_capacity);
        const a = self.aud_arena.allocator();
        const clamped_vol = @min(vol, @as(u8, bespoke.mml.MAX_VOLUME));

        const mml_text: []const u8 = if (ch == 3) blk: {
            const sym: []const u8 = switch (midi_or_drum) {
                0 => "k",
                1 => "s",
                2 => "h",
                else => return false,
            };
            break :blk try std.fmt.allocPrint(a, "t120 l16 v{d} {s}4", .{ clamped_vol, sym });
        } else blk: {
            if (midi_or_drum > 127) return false;
            const voice = if (preset.len == 0) parse_voice_spec("@0").? else (parse_voice_spec(preset) orelse return false);
            const note_names = [12][]const u8{ "c", "c+", "d", "d+", "e", "f", "f+", "g", "g+", "a", "a+", "b" };
            const oct: i32 = @divFloor(@as(i32, midi_or_drum), 12) - 1;
            const semi: usize = @intCast(@mod(@as(i32, midi_or_drum), 12));
            const vtok = switch (voice.kind) {
                .chip => try std.fmt.allocPrint(a, "@{d}", .{voice.index}),
                .fm => try std.fmt.allocPrint(a, "@f{d}", .{voice.index}),
                .sid => try std.fmt.allocPrint(a, "@s{d}", .{voice.index}),
                .custom => try std.fmt.allocPrint(a, "@({s})", .{voice.name}),
            };
            break :blk try std.fmt.allocPrint(a, "t120 o{d} l16 v{d} {s} {s}4", .{ oct, clamped_vol, vtok, note_names[semi] });
        };

        const res = self.resolver();
        self.aud_score = .{ .fm_patches = self.fm_patches, .sid_patches = self.sid_patches };
        var diag: bespoke.mml.Diagnostic = .{};
        for (0..bespoke.mml.PART_COUNT) |pi| {
            const kind: bespoke.mml.TrackKind = if (pi == 3) .percussion else .melodic;
            if (pi == ch) {
                self.aud_parsed[pi] = bespoke.mml.parse_with(a, mml_text, kind, res, &diag) catch return false;
            } else {
                self.aud_parsed[pi] = .{
                    .kind = kind,
                    .events = &.{},
                    .loop_start = null,
                    .total_ticks = 0,
                    .allocator = a,
                };
            }
            self.aud_score.parts[pi] = bespoke.audio.MmlTrack.of(&self.aud_parsed[pi]);
        }

        self.aud_music[0] = .{ .name = "audition", .score = &self.aud_score };
        self.aud_soundtrack = .{ .tracks = &self.aud_music };
        self.audition.set_soundtrack(&self.aud_soundtrack);
        self.audition.part_mute_mask = 0;
        self.audition.set_track(0);
        self.auditioning = true;
        return true;
    }

    /// Auditions an unsaved custom FM or SID patch JSON payload live on C-4 (or chosen MIDI note) (P55-05, D-259).
    pub fn audition_patch(self: *TrackerAudio, json_req: []const u8, midi: u8, vol: u8) !bool {
        if (midi > 127) return false;
        _ = self.aud_arena.reset(.retain_capacity);
        const a = self.aud_arena.allocator();
        const parsed_req = std.json.parseFromSlice(InstrumentWriteReq, a, json_req, .{ .ignore_unknown_fields = true }) catch
            return false;
        const req = parsed_req.value;
        const clamped_vol = @min(vol, @as(u8, bespoke.mml.MAX_VOLUME));

        self.aud_score = .{};
        var evs: []bespoke.mml.Event = &.{};
        if (std.mem.eql(u8, req.kind, "fm")) {
            self.aud_fm[0] = fm_req_to_patch(req.fm orelse FmPatchReq{}) catch return false;
            self.aud_score.fm_patches = &self.aud_fm;
            const list = try a.alloc(bespoke.mml.Event, 4);
            list[0] = .{ .tempo = 120 };
            list[1] = .{ .volume = clamped_vol };
            list[2] = .{ .fm_custom = 0 };
            list[3] = .{ .note = .{ .midi = midi, .ticks = 48 } };
            evs = list;
        } else if (std.mem.eql(u8, req.kind, "sid")) {
            self.aud_sid[0] = sid_req_to_patch(req.sid orelse SidPatchReq{}) catch return false;
            self.aud_score.sid_patches = &self.aud_sid;
            const list = try a.alloc(bespoke.mml.Event, 4);
            list[0] = .{ .tempo = 120 };
            list[1] = .{ .volume = clamped_vol };
            list[2] = .{ .sid_custom = 0 };
            list[3] = .{ .note = .{ .midi = midi, .ticks = 48 } };
            evs = list;
        } else {
            return false;
        }

        for (0..bespoke.mml.PART_COUNT) |pi| {
            const kind: bespoke.mml.TrackKind = if (pi == 3) .percussion else .melodic;
            self.aud_parsed[pi] = .{
                .kind = kind,
                .events = if (pi == 0) evs else &.{},
                .loop_start = null,
                .total_ticks = if (pi == 0) 48 else 0,
                .allocator = a,
            };
            self.aud_score.parts[pi] = bespoke.audio.MmlTrack.of(&self.aud_parsed[pi]);
        }

        self.aud_music[0] = .{ .name = "audition", .score = &self.aud_score };
        self.aud_soundtrack = .{ .tracks = &self.aud_music };
        self.audition.set_soundtrack(&self.aud_soundtrack);
        self.audition.part_mute_mask = 0;
        self.audition.set_track(0);
        self.auditioning = true;
        return true;
    }

    fn synth_idle(s: *const bespoke.audio.ChiptuneSynth) bool {
        if (s.mml.score != null) {
            for (s.mml.parts) |p| if (!p.finished) return false;
        }
        if (s.lead_env > 0 or s.bass_env > 0 or s.chord_env > 0 or s.kick_env > 0 or s.snare_env > 0 or s.hat_env > 0) return false;
        for (s.fm_voices) |fv| if (fv.is_active()) return false;
        for (s.sid_voices) |sv| if (sv.is_active()) return false;
        return true;
    }

    pub fn render(self: *TrackerAudio, frames: usize) [*]const i16 {
        const n: usize = if (frames > 1024) 1024 else frames;
        const out = self.pcm[0 .. n * 2];
        @memset(out, 0);
        if (self.playing) {
            self.synth.render_stereo(out, 80, 85, 75);
            if (self.loop_row == null and synth_idle(&self.synth)) {
                self.playing = false;
                self.synth.set_track(null);
            }
        }
        if (self.auditioning) {
            const aud = self.aud_pcm[0 .. n * 2];
            @memset(aud, 0);
            self.audition.render_stereo(aud, 80, 85, 75);
            for (0..n * 2) |i| {
                const sum: i32 = @as(i32, out[i]) + @as(i32, aud[i]);
                out[i] = @intCast(std.math.clamp(sum, std.math.minInt(i16), std.math.maxInt(i16)));
            }
            if (synth_idle(&self.audition)) {
                self.auditioning = false;
                self.audition.set_track(null);
            }
        }
        return &self.pcm;
    }

    pub fn current_row(self: *const TrackerAudio) i32 {
        if (!self.playing or self.total_rows == 0) return -1;
        const step: usize = @intCast(self.synth.mml.ticks / TRACKER_STEP_TICKS);
        if (step < self.total_rows) return @intCast(step);
        if (self.loop_row) |lr| {
            if (lr < self.total_rows) {
                const span = self.total_rows - lr;
                return @intCast(lr + ((step - self.total_rows) % span));
            }
        }
        return @intCast(self.total_rows - 1);
    }
};

const Json = struct {
    list: *std.ArrayList(u8),
    allocator: Allocator,

    fn raw(self: *Json, text: []const u8) !void {
        try self.list.appendSlice(self.allocator, text);
    }

    fn number(self: *Json, n: anytype) !void {
        var buf: [24]u8 = undefined;
        try self.raw(try std.fmt.bufPrint(&buf, "{d}", .{n}));
    }

    fn rgb(self: *Json, c: bespoke.image.Colour) !void {
        try self.raw("[");
        try self.number(c.r);
        try self.raw(",");
        try self.number(c.g);
        try self.raw(",");
        try self.number(c.b);
        try self.raw("]");
    }

    /// A JSON string. Control bytes are escaped; other bytes pass through, and the page decodes
    /// the whole result as UTF-8 with replacement, so a stray byte from a script shows as one
    /// replacement mark instead of breaking the parse.
    fn string(self: *Json, text: []const u8) !void {
        try self.raw("\"");
        for (text) |c| switch (c) {
            '"' => try self.raw("\\\""),
            '\\' => try self.raw("\\\\"),
            '\n' => try self.raw("\\n"),
            '\r' => try self.raw("\\r"),
            '\t' => try self.raw("\\t"),
            0...8, 11, 12, 14...31, 127 => {
                var buf: [6]u8 = undefined;
                try self.raw(try std.fmt.bufPrint(&buf, "\\u{x:0>4}", .{c}));
            },
            else => try self.list.append(self.allocator, c),
        };
        try self.raw("\"");
    }

    /// A diagnostic's file as a table path: the main script when `file` is empty, otherwise
    /// `file` joined to the main script's folder.
    fn path_in(self: *Json, dir: []const u8, file: []const u8, main_path: []const u8) !void {
        if (file.len == 0) return self.string(if (main_path.len > 0) main_path else "");
        var buf: [1024]u8 = undefined;
        try self.string(join_clean(&buf, dir, file) orelse file);
    }
};

// =============================================================================
// Tests
// =============================================================================

const testing = std.testing;

fn result_has(p: *const Project, needle: []const u8) bool {
    return std.mem.indexOf(u8, p.result.items, needle) != null;
}

test "a valid project checks and reports its counts" {
    var p = Project.init(testing.allocator);
    defer p.deinit();
    try p.add("scripts/main.bespoke",
        \\scene Yard:
        \\  cast: Walker
        \\  marks: Gate, Well
        \\
        \\routine Stroll(Walker):
        \\  walk Walker to Well
        \\
    );
    try testing.expect(try p.check("scripts/main.bespoke"));
    try testing.expect(result_has(&p, "\"valid\":true"));
    try testing.expect(result_has(&p, "\"scenes\":1"));
    try testing.expect(result_has(&p, "\"routines\":1"));
}

test "a broken script reports its line, kind, and main file" {
    var p = Project.init(testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke", "scene Yard:\n  cast: Walker\n\nroutine Stroll(Walker):\n  walk Walker to\n");
    try testing.expect(!try p.check("main.bespoke"));
    try testing.expect(result_has(&p, "\"valid\":false"));
    try testing.expect(result_has(&p, "\"file\":\"main.bespoke\""));
    try testing.expect(!result_has(&p, "\"kind\":\"\""));
    try testing.expect(!result_has(&p, "\"line\":0"));
}

test "includes resolve from the project root and name the included file" {
    var p = Project.init(testing.allocator);
    defer p.deinit();
    try p.add("scripts/main.bespoke", "include \"scripts/rooms/yard.bespoke\"\n");
    try p.add("scripts/rooms/yard.bespoke", "scene Yard:\n  cast: Walker\n\nroutine Stroll(Walker):\n  walk Walker to\n");
    try testing.expect(!try p.check("scripts/main.bespoke"));
    try testing.expect(result_has(&p, "\"file\":\"scripts/rooms/yard.bespoke\""));

    try p.add("scripts/rooms/yard.bespoke", "scene Yard:\n  cast: Walker\n  marks: Gate\n");
    try testing.expect(try p.check("scripts/main.bespoke"));
}

test "a script cannot read outside its folder, as on the command line" {
    var p = Project.init(testing.allocator);
    defer p.deinit();
    try p.add("scripts/main.bespoke", "include \"../secret.bespoke\"\n");
    try p.add("secret.bespoke", "scene Vault:\n  cast: Thief\n");
    try testing.expect(!try p.check("scripts/main.bespoke"));
    try testing.expect(result_has(&p, "\"valid\":false"));
}

test "a missing main script is a diagnostic, not a failure" {
    var p = Project.init(testing.allocator);
    defer p.deinit();
    try testing.expect(!try p.check("scripts/main.bespoke"));
    try testing.expect(result_has(&p, "\"kind\":\"MainScriptMissing\""));
}

test "bytes are kept exactly and a re-add replaces" {
    var p = Project.init(testing.allocator);
    defer p.deinit();
    const odd = "\xef\xbb\xbfscene A:\r\n  cast: B\r\n\xff";
    try p.add("main.bespoke", odd);
    try testing.expectEqualSlices(u8, odd, p.find("main.bespoke").?);
    try p.add("main.bespoke", "x");
    try testing.expectEqual(@as(usize, 1), p.files.items.len);
    try testing.expectEqualSlices(u8, "x", p.find("main.bespoke").?);
}

test "table paths must be clean" {
    var p = Project.init(testing.allocator);
    defer p.deinit();
    for ([_][]const u8{ "", "/abs", "a//b", "./a", "a/../b", "a\\b", "a/" }) |bad| {
        try testing.expectError(error.BadPath, p.add(bad, "x"));
    }
}

test "json strings escape quotes and control bytes" {
    var list: std.ArrayList(u8) = .empty;
    defer list.deinit(testing.allocator);
    var w = Json{ .list = &list, .allocator = testing.allocator };
    try w.string("a\"b\\c\n\x01");
    try testing.expectEqualStrings("\"a\\\"b\\\\c\\n\\u0001\"", list.items);
}

test "a valid project builds to a package the runtime loader reads back" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("game/main.bespoke", "include \"game/rooms.bespoke\"\n\nroutine Walk(Hero):\n  walk Hero to Pier\n");
    try p.add("game/rooms.bespoke", "scene Quay:\n  cast: Hero\n  marks: Steps, Pier\n");
    try std.testing.expect(try p.build("game/main.bespoke"));
    try std.testing.expect(std.mem.startsWith(u8, p.package.items, &bespoke.package.PACKAGE_MAGIC));

    var world = try bespoke.World.init(std.testing.allocator, 256 * 1024);
    defer world.deinit();
    var spatial = bespoke.SpatialSystem.init(std.testing.allocator);
    defer spatial.deinit();
    var stream: std.Io.Reader = .fixed(p.package.items);
    var loaded = try bespoke.package.load_package(std.testing.allocator, &stream, &world, &spatial);
    defer loaded.deinit();
    try std.testing.expect(world.lookup_entity("Pier") != null);
}

test "a broken project builds nothing and reports the check's diagnostic" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke", "scene Yard:\n  cast: Walker\n\nroutine Stroll(Walker):\n  walk Walker to\n");
    try std.testing.expect(!try p.build("main.bespoke"));
    try std.testing.expectEqual(@as(usize, 0), p.package.items.len);
    try std.testing.expect(result_has(&p, "\"valid\":false"));
}

test {
    _ = @import("png_write.zig");
}

test "the art listing names each PNG by its table path, and an edit round-trips through it" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    // A 2x1 sheet written by the Studio's own encoder, resolved from project root while scripts live under game/.
    try p.encode(2, 1, &.{ 200, 10, 10, 255, 0, 0, 0, 0 });
    const sheet = try std.testing.allocator.dupe(u8, p.blob.items);
    defer std.testing.allocator.free(sheet);
    try p.add("art/lamp.png", sheet);
    try p.add("game/main.bespoke", "scene Room:\n  props: Lantern\n  marks: Door\n\ninclude \"game/art.bespoke\"\n");
    try p.add("game/art.bespoke", "image Lamp from \"art/lamp.png\" frames 1x1\n\nsprite Lantern: Lamp\n  idle: 0 for 10, 1 for 20\n");
    try std.testing.expect(try p.art("game/main.bespoke"));
    try std.testing.expect(result_has(&p, "\"file\":\"art/lamp.png\""));
    try std.testing.expect(result_has(&p, "\"script\":\"game/art.bespoke\""));
    try std.testing.expect(result_has(&p, "\"line\":1"));
    try std.testing.expect(result_has(&p, "\"frame_width\":1"));
    try std.testing.expect(result_has(&p, "\"anim\":\"idle\",\"mirror\":false,\"steps\":[[0,10],[1,20]]"));
    try std.testing.expect(result_has(&p, "\"palette\":[]"));

    // The editor reads the pixels the compiler reads, paints one, and the project still builds.
    try std.testing.expect(try p.pixels("art/lamp.png"));
    try std.testing.expectEqual(@as(u32, 2), p.blob_width);
    var edited = try std.testing.allocator.dupe(u8, p.blob.items);
    defer std.testing.allocator.free(edited);
    edited[4..8].* = .{ 1, 2, 3, 255 };
    try p.encode(2, 1, edited);
    const written = try std.testing.allocator.dupe(u8, p.blob.items);
    defer std.testing.allocator.free(written);
    try p.add("art/lamp.png", written);
    try std.testing.expect(try p.build("game/main.bespoke"));
    try std.testing.expect(try p.pixels("art/lamp.png"));
    try std.testing.expectEqualSlices(u8, &.{ 1, 2, 3, 255 }, p.blob.items[4..8]);
}

test "P70-01 / D-299: art lists declared shades and palettes for room lighting preview" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke",
        \\scene Yard:
        \\  marks: Gate
        \\
        \\palette:
        \\  "." transparent
        \\  "a" 100 120 140
        \\  "b" 200 180 80
        \\
        \\shade LanternDim: "b" to 40
        \\
        \\palette Dusk over 30:
        \\  "a" 20 30 60
        \\
    );
    try std.testing.expect(try p.art("main.bespoke"));
    try std.testing.expect(result_has(&p, "\"shades\":[{\"name\":\"LanternDim\",\"percent\":40,\"colours\":[[200,180,80]]}]"));
    try std.testing.expect(result_has(&p, "\"palettes\":[{\"name\":\"Dusk\",\"over\":30,\"recolours\":[{\"from\":[100,120,140],\"to\":[20,30,60]}]}]"));
}

test "a script that does not parse lists no art and reports the check" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke", "scene Yard:\n  cast: Walker\n\nroutine Stroll(Walker):\n  walk Walker to\n");
    try std.testing.expect(!try p.art("main.bespoke"));
    try std.testing.expect(result_has(&p, "\"valid\":false"));
    try std.testing.expect(!try p.pixels("nope.png"));
}

test "a new image line goes after the script's last image, in the file's own line endings" {
    const a = std.testing.allocator;
    const r1 = try insert_line(a, "\xef\xbb\xbfone\r\ntwo\r\nthree\r\n", 2, "NEW");
    defer a.free(r1.bytes);
    try std.testing.expectEqualStrings("\xef\xbb\xbfone\r\ntwo\r\nNEW\r\nthree\r\n", r1.bytes);
    try std.testing.expectEqual(@as(u32, 3), r1.line);
    const r2 = try insert_line(a, "one\ntwo", 0, "NEW");
    defer a.free(r2.bytes);
    try std.testing.expectEqualStrings("one\ntwo\nNEW", r2.bytes);
    try std.testing.expectEqual(@as(u32, 3), r2.line);
    const r3 = try insert_line(a, "one\n", 0, "NEW");
    defer a.free(r3.bytes);
    try std.testing.expectEqualStrings("one\nNEW\n", r3.bytes);
    try std.testing.expectEqual(@as(u32, 2), r3.line);
}

test "add_image declares a new sheet after the last image and checks the project" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.encode(2, 1, &.{ 200, 10, 10, 255, 0, 0, 0, 0 });
    const lamp = try std.testing.allocator.dupe(u8, p.blob.items);
    defer std.testing.allocator.free(lamp);
    try p.add("art/lamp.png", lamp);
    try p.add("scripts/main.bespoke", "scene Room:\n  props: Lantern\n  marks: Door\n\ninclude \"scripts/art.bespoke\"\n");
    const art_before = "image Lamp from \"art/lamp.png\"\n\nsprite Lantern: Lamp\n";
    try p.add("scripts/art.bespoke", art_before);
    const zeros: [32]u8 = @splat(0);
    try p.encode(4, 2, &zeros);
    const blank = try std.testing.allocator.dupe(u8, p.blob.items);
    defer std.testing.allocator.free(blank);

    try std.testing.expect(try p.add_image("scripts/main.bespoke", .{ .script = "scripts/art.bespoke", .name = "Door", .file = "art/door.png", .frame_width = 2, .frame_height = 2, .png = blank }));
    try std.testing.expect(result_has(&p, "\"line\":2"));
    try std.testing.expectEqualStrings("image Lamp from \"art/lamp.png\"\nimage Door from \"art/door.png\" frames 2x2\n\nsprite Lantern: Lamp\n", p.find("scripts/art.bespoke").?);
    try std.testing.expectEqualSlices(u8, blank, p.find("art/door.png").?);

    // Refused before the check: a taken name, a taken file, an outside path.
    try std.testing.expect(!try p.add_image("scripts/main.bespoke", .{ .script = "scripts/art.bespoke", .name = "Door", .file = "art/x.png", .png = blank }));
    try std.testing.expect(result_has(&p, "already declares"));
    try std.testing.expect(!try p.add_image("scripts/main.bespoke", .{ .script = "scripts/art.bespoke", .name = "Gate", .file = "art/door.png", .png = blank }));
    try std.testing.expect(result_has(&p, "already in the project"));
    try std.testing.expect(!try p.add_image("scripts/main.bespoke", .{ .script = "scripts/art.bespoke", .name = "Gate", .file = "../gate.png", .png = blank }));

    // Refused by the compiler: frames that do not tile. Both changes are undone.
    const script_now = try std.testing.allocator.dupe(u8, p.find("scripts/art.bespoke").?);
    defer std.testing.allocator.free(script_now);
    try std.testing.expect(!try p.add_image("scripts/main.bespoke", .{ .script = "scripts/art.bespoke", .name = "Gate", .file = "art/gate.png", .frame_width = 3, .frame_height = 2, .png = blank }));
    try std.testing.expect(result_has(&p, "\"valid\":false"));
    try std.testing.expect(result_has(&p, "do not tile"));
    try std.testing.expectEqualStrings(script_now, p.find("scripts/art.bespoke").?);
    try std.testing.expect(p.find("art/gate.png") == null);
}

test "an import the compiler would refuse adds nothing" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke", "scene Room:\n  marks: Door\n\npalette:\n  \".\" transparent\n  \"b\" 176 128 56\n");
    try p.encode(1, 1, &.{ 1, 2, 3, 255 });
    const off = try std.testing.allocator.dupe(u8, p.blob.items);
    defer std.testing.allocator.free(off);
    try std.testing.expect(!try p.add_image("main.bespoke", .{ .script = "main.bespoke", .name = "Odd", .file = "art/odd.png", .png = off }));
    try std.testing.expect(result_has(&p, "palette"));
    try std.testing.expect(result_has(&p, "(0, 0)"));
    try std.testing.expect(p.find("art/odd.png") == null);
    try std.testing.expect(std.mem.indexOf(u8, p.find("main.bespoke").?, "Odd") == null);
}

test "the room editor writes a first room block after its scene, then rewrites it in place" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    const before = "scene Yard:\r\n  cast: Hero\r\n  marks: Gate, Well\r\n\r\nscene Hall:\r\n  marks: Door\r\n\r\nroutine Stroll(Hero):\r\n  walk Hero to Well\r\n";
    try p.add("main.bespoke", before);
    try std.testing.expect(try p.rooms("main.bespoke"));
    const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, p.result.items, .{});
    parsed.deinit();
    try std.testing.expect(result_has(&p, "\"name\":\"Yard\""));
    try std.testing.expect(result_has(&p, "\"block\":null"));
    try std.testing.expect(result_has(&p, "\"placed\":false"));

    const first = "scene\tYard\nmark\tGate\t40\t120\nmark\tWell\t200\t132\nwalkway\tGate\tWell\nexit\tWell\tHall\tDoor\n";
    try std.testing.expect(try p.write_room("main.bespoke", first));
    try std.testing.expectEqualStrings("scene Yard:\r\n  cast: Hero\r\n  marks: Gate, Well\r\n\r\nroom Yard:\r\n  mark Gate at 40 120\r\n  mark Well at 200 132\r\n  walkway Gate to Well\r\n  exit Well to Hall at Door\r\n\r\nscene Hall:\r\n  marks: Door\r\n\r\nroutine Stroll(Hero):\r\n  walk Hero to Well\r\n", p.find("main.bespoke").?);

    // A second edit replaces the block where it stands and nothing else.
    const second = "scene\tYard\nmark\tGate\t41\t121\nmark\tWell\t200\t132\n";
    try std.testing.expect(try p.write_room("main.bespoke", second));
    try std.testing.expectEqualStrings("scene Yard:\r\n  cast: Hero\r\n  marks: Gate, Well\r\n\r\nroom Yard:\r\n  mark Gate at 41 121\r\n  mark Well at 200 132\r\n\r\nscene Hall:\r\n  marks: Door\r\n\r\nroutine Stroll(Hero):\r\n  walk Hero to Well\r\n", p.find("main.bespoke").?);
    try std.testing.expect(try p.rooms("main.bespoke"));
    const again = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, p.result.items, .{});
    again.deinit();
    try std.testing.expect(result_has(&p, "\"comments\":false"));
}

test "D-279: the room editor lists a room's layer colour lines and writes them back" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    // A layer with one red and one black pixel, the rest clear.
    const rgba = try std.testing.allocator.alloc(u8, 320 * 180 * 4);
    defer std.testing.allocator.free(rgba);
    @memset(rgba, 0);
    rgba[0..4].* = .{ 200, 40, 40, 255 };
    rgba[4..8].* = .{ 0, 0, 0, 255 };
    try p.encode(320, 180, rgba);
    try p.add("yard.png", p.blob.items);
    try p.add("main.bespoke", "scene Yard:\n  props: Puddle\n  marks: Gate\n  layers: Ground\n\nimage Ground from \"yard.png\"\n\nroom Yard:\n  mark Gate at 40 120\n  prop Puddle at 50 120\n  trigger 200 40 40: Puddle\n  no-go 0 0 0\n");
    try std.testing.expect(try p.rooms("main.bespoke"));
    try std.testing.expect(result_has(&p, "\"layers\":[{\"kind\":\"trigger\",\"r\":200,\"g\":40,\"b\":40,\"y\":0,\"prop\":\"Puddle\"},{\"kind\":\"no-go\""));
    const records = "scene\tYard\nmark\tGate\t41\t121\nprop\tPuddle\t50\t120\ntrigger\t200\t40\t40\tPuddle\nno-go\t0\t0\t0\n";
    try std.testing.expect(try p.write_room("main.bespoke", records));
    try std.testing.expect(std.mem.indexOf(u8, p.find("main.bespoke").?, "  mark Gate at 41 121\n  prop Puddle at 50 120\n  trigger 200 40 40: Puddle\n  no-go 0 0 0\n") != null);
}

test "D-280: the room editor lists a room's scale line and writes it back" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke", "scene Yard:\n  marks: Gate\n\nroom Yard:\n  mark Gate at 40 120\n  scale 100 at 160 to 50 at 60\n");
    try std.testing.expect(try p.rooms("main.bespoke"));
    try std.testing.expect(result_has(&p, "\"scale\":{\"far_y\":60,\"far_pct\":50,\"near_y\":160,\"near_pct\":100}"));
    try std.testing.expect(try p.write_room("main.bespoke", "scene\tYard\nmark\tGate\t41\t121\nscale\t60\t50\t160\t100\n"));
    try std.testing.expect(std.mem.indexOf(u8, p.find("main.bespoke").?, "  mark Gate at 41 121\n  scale 50 at 60 to 100 at 160\n") != null);
}

test "D-297: the room editor lists walk areas' names, facings, and scales and writes them back" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke", "scene Yard:\n  marks: Gate\n\nroom Yard:\n  mark Gate at 40 120\n  walk area 10 100, 150 100, 150 170\n  walk area Stairs: 150 100, 300 100, 300 170 facing Up scale 90 at 170 to 60 at 100\n");
    try std.testing.expect(try p.rooms("main.bespoke"));
    try std.testing.expect(result_has(&p, "\"walk_rules\":[{\"name\":\"\",\"facing\":\"\",\"scale\":null,\"height\":0},{\"name\":\"Stairs\",\"facing\":\"Up\",\"scale\":{\"far_y\":100,\"far_pct\":60,\"near_y\":170,\"near_pct\":90},\"height\":0}]"));
    try std.testing.expect(try p.write_room("main.bespoke", "scene\tYard\nmark\tGate\t41\t121\nwalk\t10\t100\t150\t100\t150\t170\nwalk\t150\t100\t300\t100\t300\t170\nwalkx\tStairs\tUp\t100\t60\t170\t90\n"));
    try std.testing.expect(std.mem.indexOf(u8, p.find("main.bespoke").?, "  walk area 10 100, 150 100, 150 170\n  walk area Stairs: 150 100, 300 100, 300 170 facing Up scale 60 at 100 to 90 at 170\n") != null);
    // A rule with no walk area before it, or a facing that names no direction, is refused.
    try std.testing.expect(!try p.write_room("main.bespoke", "scene\tYard\nmark\tGate\t41\t121\nwalkx\tStairs\t\n"));
    try std.testing.expect(!try p.write_room("main.bespoke", "scene\tYard\nmark\tGate\t41\t121\nwalk\t10\t100\t150\t100\t150\t170\nwalkx\t\tNorth\n"));
}

test "D-309: the room editor lists walk areas' heights and writes them back after the other rules" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke", "scene Yard:\n  marks: Gate\n\nroom Yard:\n  mark Gate at 40 120\n  walk area 10 100, 150 100, 150 170\n  walk area Pond: 150 100, 300 100, 300 170 facing Up height -12\n");
    try std.testing.expect(try p.rooms("main.bespoke"));
    try std.testing.expect(result_has(&p, "\"walk_rules\":[{\"name\":\"\",\"facing\":\"\",\"scale\":null,\"height\":0},{\"name\":\"Pond\",\"facing\":\"Up\",\"scale\":null,\"height\":-12}]"));
    try std.testing.expect(try p.write_room("main.bespoke", "scene\tYard\nmark\tGate\t41\t121\nwalk\t10\t100\t150\t100\t150\t170\nwalk\t150\t100\t300\t100\t300\t170\nwalkx\tPond\tUp\nwalkh\t-12\n"));
    try std.testing.expect(std.mem.indexOf(u8, p.find("main.bespoke").?, "  walk area Pond: 150 100, 300 100, 300 170 facing Up height -12\n") != null);
    // A height past the range, or with no walk area before it, is refused.
    try std.testing.expect(!try p.write_room("main.bespoke", "scene\tYard\nmark\tGate\t41\t121\nwalk\t10\t100\t150\t100\t150\t170\nwalkh\t121\n"));
    try std.testing.expect(!try p.write_room("main.bespoke", "scene\tYard\nmark\tGate\t41\t121\nwalkh\t4\n"));
}

test "D-282: the room editor lists a room's walk areas and writes them back" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke", "scene Yard:\n  marks: Gate\n\nroom Yard:\n  mark Gate at 40 120\n  walk area 10 100, 300 100, 300 170, 10 170\n");
    try std.testing.expect(try p.rooms("main.bespoke"));
    try std.testing.expect(result_has(&p, "\"walk_areas\":[[10,100,300,100,300,170,10,170]]"));
    try std.testing.expect(try p.write_room("main.bespoke", "scene\tYard\nmark\tGate\t41\t121\nwalk\t10\t100\t300\t100\t300\t170\t10\t170\n"));
    try std.testing.expect(std.mem.indexOf(u8, p.find("main.bespoke").?, "  mark Gate at 41 121\n  walk area 10 100, 300 100, 300 170, 10 170\n") != null);
}

test "D-295: the room editor lists a room's walk-to points and writes them back" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke", "scene Yard:\n  props: Well, Gate Post\n  marks: Gate\n\nroom Yard:\n  mark Gate at 40 120\n  prop Well at 60 110\n  prop Gate Post at 90 110\n  walk area 10 100, 300 100, 300 170, 10 170\n  walk to Well at 60 130 facing Up\n  walk to Gate Post at 90 140\n");
    try std.testing.expect(try p.rooms("main.bespoke"));
    try std.testing.expect(result_has(&p, "\"walk_tos\":[{\"prop\":\"Well\",\"x\":60,\"y\":130,\"facing\":\"Up\"},{\"prop\":\"Gate Post\",\"x\":90,\"y\":140,\"facing\":\"\"}]"));
    try std.testing.expect(try p.write_room("main.bespoke", "scene\tYard\nmark\tGate\t41\t121\nprop\tWell\t60\t110\nprop\tGate Post\t90\t110\nwalk\t10\t100\t300\t100\t300\t170\t10\t170\nwalkto\tWell\t60\t130\tUp\nwalkto\tGate Post\t90\t140\n"));
    try std.testing.expect(std.mem.indexOf(u8, p.find("main.bespoke").?, "  walk to Well at 60 130 facing Up\n  walk to Gate Post at 90 140\n") != null);
}

test "a room edit the compiler refuses puts the script back" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    const before = "scene Yard:\n  marks: Gate, Well\n";
    try p.add("main.bespoke", before);
    // Well is not placed.
    try std.testing.expect(!try p.write_room("main.bespoke", "scene\tYard\nmark\tGate\t1\t1\n"));
    try std.testing.expect(result_has(&p, "does not place mark 'Well'"));
    try std.testing.expectEqualStrings(before, p.find("main.bespoke").?);
    try std.testing.expect(!try p.write_room("main.bespoke", "scene\tCellar\nroom\n"));
    try std.testing.expect(result_has(&p, "no such scene"));
    try std.testing.expect(!try p.write_room("main.bespoke", "scene\tYard\nmark\tGate\tx\t1\n"));
    try std.testing.expect(result_has(&p, "not one the Studio understands"));
}

test "room names are written bare when the lexer reads them back, quoted otherwise" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    try std.testing.expectEqualStrings("Old Gate", try room_name(a, "Old Gate"));
    try std.testing.expectEqualStrings("\"Way to Town\"", try room_name(a, "Way to Town"));
    try std.testing.expectEqualStrings("\"Keeper's Lodge\"", try room_name(a, "Keeper's Lodge"));
    try std.testing.expect(has_comment("a\n  # note\nb\n", 1, 3));
    try std.testing.expect(!has_comment("a \"#1\"\nb\n", 1, 2));
}

test "the grid editor writes merged rectangles and places, beside the room block, checked together" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    const before = "scene Yard:\n  marks: Gate, Well\n\nroom Yard:\n  mark Gate at 40 120\n  mark Well at 200 132\n\nroutine Idle(Gate):\n  wait 1 ticks\n";
    try p.add("main.bespoke", before);
    // Moving Well onto the grid takes it out of the room block in the same edit.
    const edit = "scene\tYard\nroom\nmark\tGate\t40\t120\ngrid\tFloor\nsize\t4\t3\ncell\t10\norigin\t-10\t-20\nrate\tburn\t6\n" ++
        "set\tflammable\t0\t0\nset\tflammable\t1\t0\nset\tflammable\t0\t1\nset\tflammable\t1\t1\nset\tblocking\t3\t2\nplace\tWell\t2\t1\n";
    try std.testing.expect(try p.write_room("main.bespoke", edit));
    try std.testing.expectEqualStrings("scene Yard:\n  marks: Gate, Well\n\nroom Yard:\n  mark Gate at 40 120\n\ngrid Floor in Yard:\n  size 4 3\n  cell 10\n  origin -10 -20\n  burn 6\n  flammable 0 0 2 2\n  blocking 3 2\n  place Well 2 1\n\nroutine Idle(Gate):\n  wait 1 ticks\n", p.find("main.bespoke").?);
    try std.testing.expect(try p.rooms("main.bespoke"));
    try std.testing.expect(result_has(&p, "\"by_grid\":true"));
    try std.testing.expect(result_has(&p, "\"places\":[{\"mark\":\"Well\",\"x\":2,\"y\":1}]"));
    const grid_json = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, p.result.items, .{});
    grid_json.deinit();

    // Rewritten in place; a mark in both the room block and the grid is refused, and put back.
    const now = try std.testing.allocator.dupe(u8, p.find("main.bespoke").?);
    defer std.testing.allocator.free(now);
    try std.testing.expect(!try p.write_room("main.bespoke", "scene\tYard\nroom\nmark\tGate\t40\t120\nmark\tWell\t1\t1\n"));
    try std.testing.expect(result_has(&p, "placed twice"));
    try std.testing.expectEqualStrings(now, p.find("main.bespoke").?);
}

test "a first room and grid block in one edit land in order after the scene" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke", "scene Yard:\n  marks: Gate\n");
    try std.testing.expect(try p.write_room("main.bespoke", "scene\tYard\nroom\nmark\tGate\t40\t120\ngrid\tFloor\nsize\t2\t2\ncell\t10\n"));
    try std.testing.expectEqualStrings("scene Yard:\n  marks: Gate\n\nroom Yard:\n  mark Gate at 40 120\n\ngrid Floor in Yard:\n  size 2 2\n  cell 10\n", p.find("main.bespoke").?);
}

test "the cast editor adds a name, sets a display name, an axis, and a starting value as single lines" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    const before = "scene Court:\r\n  cast: Valerius\r\n  marks: Bench\r\n\r\nroom Court:\r\n  mark Bench at 100 120\r\n\r\naxis Mercy between Vengeance and \"Condoning Harm\"\r\n  drift step 4\r\nremember Mercy(Valerius, -3)\r\n\r\nroutine Sit(Valerius):\r\n  wait 1 ticks\r\n";
    try p.add("main.bespoke", before);
    try std.testing.expect(try p.cast("main.bespoke"));
    const cast_json = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, p.result.items, .{});
    cast_json.deinit();
    try std.testing.expect(result_has(&p, "\"room_block\":true"));

    // A mark in a scene with a room block: the list line and its room line, in one edit.
    try std.testing.expect(try p.write_cast("main.bespoke", "add\tCourt\tmarks\tDock"));
    try std.testing.expect(try p.write_cast("main.bespoke", "value\tMercy\tValerius\t5"));
    try std.testing.expect(try p.write_cast("main.bespoke", "name\tValerius\tJudge Valerius"));
    try std.testing.expect(try p.write_cast("main.bespoke", "axis\tJustice\tCruelty\tLeniency"));
    try std.testing.expect(try p.write_cast("main.bespoke", "value\tJustice\tValerius\t8"));
    try std.testing.expectEqualStrings("scene Court:\r\n  cast: Valerius\r\n  marks: Bench\r\n  marks: Dock\r\nname Valerius: \"Judge Valerius\"\r\n\r\nroom Court:\r\n  mark Bench at 100 120\r\n  mark Dock at 159 94\r\n\r\naxis Mercy between Vengeance and \"Condoning Harm\"\r\n  drift step 4\r\naxis Justice between Cruelty and Leniency\r\nremember Justice(Valerius, 8)\r\nremember Mercy(Valerius, 5)\r\n\r\nroutine Sit(Valerius):\r\n  wait 1 ticks\r\n", p.find("main.bespoke").?);

    // Refusals leave the script alone.
    const now = try std.testing.allocator.dupe(u8, p.find("main.bespoke").?);
    defer std.testing.allocator.free(now);
    try std.testing.expect(!try p.write_cast("main.bespoke", "value\tMercy\tValerius\t11"));
    try std.testing.expect(!try p.write_cast("main.bespoke", "value\tPride\tValerius\t1"));
    try std.testing.expect(!try p.write_cast("main.bespoke", "add\tCourt\tmarks\tBench"));
    try std.testing.expectEqualStrings(now, p.find("main.bespoke").?);
}

test "a scene's name in its header is rewritten inside the header, never replaced (D-216)" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke", "scene Reliquary: \"Sunken Reliquary\"\n  cast: Hero\n  marks: Altar\n");
    try std.testing.expect(try p.write_cast("main.bespoke", "name\tReliquary\tThe Drowned Reliquary"));
    try std.testing.expectEqualStrings("scene Reliquary: \"The Drowned Reliquary\"\n  cast: Hero\n  marks: Altar\n", p.find("main.bespoke").?);
    try std.testing.expect(try p.write_cast("main.bespoke", "name\tReliquary\t"));
    try std.testing.expectEqualStrings("scene Reliquary:\n  cast: Hero\n  marks: Altar\n", p.find("main.bespoke").?);
}

test "the dilemma editor writes a block and red lines, and previews tiers with the engine's arithmetic" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    const before =
        \\scene Court:
        \\  cast: Valerius, Thief
        \\
        \\relation Accused(who)
        \\relation Criminal(who)
        \\axis Justice between Cruelty and Leniency
        \\axis Mercy between Vengeance and "Condoning Harm"
        \\remember Justice(Valerius, 4)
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
    ;
    try p.add("main.bespoke", before);
    const block = "dilemma\tStolenBread\nline\tactor Valerius\nline\tfires Judged\nline\trequires Accused(Thief)\nline\tweighs Justice against Mercy\n" ++
        "line\tleans 3 toward Justice when Criminal(Thief)\nline\tstrong Justice: \"The law is the law.\" -> Hang\nline\tmoderate Justice: \"A night in the cells.\" -> Jail\n" ++
        "line\tneutral: \"Show me why.\" -> Wait\nline\tmoderate Mercy: \"Pay for the loaf.\" -> Fine\nline\tstrong Mercy: \"Let him go.\" -> Free\n";
    try std.testing.expect(try p.write_dilemma("main.bespoke", block));
    try std.testing.expect(std.mem.indexOf(u8, p.find("main.bespoke").?, "axis Mercy between Vengeance and \"Condoning Harm\"\n\ndilemma StolenBread:\n  actor Valerius\n  fires Judged\n  requires Accused(Thief)\n  weighs Justice against Mercy\n  leans 3 toward Justice when Criminal(Thief)\n  strong Justice: \"The law is the law.\" -> Hang\n  moderate Justice: \"A night in the cells.\" -> Jail\n  neutral: \"Show me why.\" -> Wait\n  moderate Mercy: \"Pay for the loaf.\" -> Fine\n  strong Mercy: \"Let him go.\" -> Free\n\nremember Justice(Valerius, 4)\n") != null);
    try std.testing.expect(try p.dilemmas("main.bespoke"));
    const listing = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, p.result.items, .{});
    listing.deinit();
    try std.testing.expect(result_has(&p, "\"lines\":[\"actor Valerius\""));

    // The preview: 4 - 0 + 3 = 7 is strong toward Justice; without the lean, 4 is moderate.
    const engine = bespoke.dilemma;
    for ([_]struct { lean: u32, delta: i32 }{ .{ .lean = 1, .delta = 7 }, .{ .lean = 0, .delta = 4 } }) |case| {
        try std.testing.expect(try p.preview_tier("main.bespoke", "StolenBread", 4, 0, case.lean));
        var want_buf: [32]u8 = undefined;
        const want = try std.fmt.bufPrint(&want_buf, "\"tier\":{d}", .{@intFromEnum(engine.tier_in(case.delta, engine.DEFAULT_STRONG_AT, engine.DEFAULT_MODERATE_AT))});
        try std.testing.expect(result_has(&p, want));
    }

    // Red lines: added after the last decision, rewritten, then removed; Free is a tier action,
    // so marking Pardon is fine, and a decision left with no option is refused.
    try std.testing.expect(try p.write_dilemma("main.bespoke", "redlines\tValerius\tExecute"));
    try std.testing.expect(std.mem.endsWith(u8, p.find("main.bespoke").?, "    picks 1 when Accused(Thief)\n\nred lines Valerius: Execute\n"));
    try std.testing.expect(!try p.write_dilemma("main.bespoke", "redlines\tValerius\tExecute\tPardon"));
    try std.testing.expect(try p.write_dilemma("main.bespoke", "redlines\tValerius"));
    try std.testing.expect(std.mem.endsWith(u8, p.find("main.bespoke").?, "    picks 1 when Accused(Thief)\n\n"));
}

test "the dialogue listing gives each conversation's nodes, with never-holding guards marked" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke", "scene Quay:\n  cast: Hero, Guide\n\nrelation Sigil(who)\n\non cue TalksTo(Hero, Guide):\n  choice \"Hello.\":\n    say Guide: \"Hello.\"\n  choice \"Show it.\" if Sigil(Hero):\n    say Guide: \"Pass.\"\n");
    try std.testing.expect(try p.dialogue("main.bespoke"));
    const parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, p.result.items, .{});
    parsed.deinit();
    try std.testing.expect(result_has(&p, "\"title\":\"on cue TalksTo(Hero, Guide)\""));
    try std.testing.expect(result_has(&p, "\"guard\":\"Sigil(Hero)\",\"never\":1,\"line\":9"));
}

test "a fact's writers are the remember lines whose fixed names match, and engine facts name their system" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke", "scene Quay:\n  cast: Hero, Guide\n\nrelation Paid(who)\nrelation Owes(who, whom)\nremember Paid(Guide)\n\non cue TalksTo(Hero, Guide):\n  remember Paid(Hero)\n  remember Owes(Hero, Guide)\n\nroutine Idle(who):\n  remember Paid(who)\n");
    try std.testing.expect(try p.writers("main.bespoke", "Paid", "Hero", ""));
    // Line 9 names Hero; line 13's `who` could be anyone; line 6 names Guide, so not it.
    try std.testing.expect(result_has(&p, "\"candidates\":[{\"script\":\"main.bespoke\",\"line\":13},{\"script\":\"main.bespoke\",\"line\":9}]"));
    try std.testing.expect(result_has(&p, "\"engine\":\"\""));
    try std.testing.expect(try p.writers("main.bespoke", "Owes", "Hero", "Guide"));
    try std.testing.expect(result_has(&p, "\"line\":10}]"));
    try std.testing.expect(try p.writers("main.bespoke", "Owes", "Hero", "Hero"));
    try std.testing.expect(result_has(&p, "\"candidates\":[]"));
    try std.testing.expect(try p.writers("main.bespoke", "CellFlammable", "Floor", "3"));
    try std.testing.expect(result_has(&p, "\"engine\":\"grids\""));
}

test "the dialogue editor lists a block's lines with depths, writes one, and previews typed lines" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    const before = "scene Quay:\n  cast: Hero, Guide\n\nrelation Paid(who)\n\ndialogue AskGuide:\n    speaker Guide\n    say \"Well?\"\n    choice \"Goodbye.\":\n        say \"Bye.\"\n\non cue TalksTo(Hero, Guide):\n  talk AskGuide\n";
    try p.add("main.bespoke", before);
    try std.testing.expect(try p.dialogue("main.bespoke"));
    const listing = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, p.result.items, .{});
    listing.deinit();
    // Four-space indents read as depths 0 and 1.
    try std.testing.expect(result_has(&p, "\"lines\":[{\"depth\":0,\"text\":\"speaker Guide\"},{\"depth\":0,\"text\":\"say \\\"Well?\\\"\"},{\"depth\":0,\"text\":\"choice \\\"Goodbye.\\\":\"},{\"depth\":1,\"text\":\"say \\\"Bye.\\\"\"}]"));

    const edit = "dialogue\tAskGuide\nline\t0\tspeaker Guide\nline\t0\tsay \"Well, traveller?\"\nline\t0\tchoice \"Pay.\" if not Paid(Hero):\nline\t1\tremember Paid(Hero)\nline\t1\tsay \"Thanks.\"\nline\t0\tchoice \"Goodbye.\":\nline\t1\tsay \"Bye.\"\n";
    try std.testing.expect(try p.preview_dialogue(edit));
    try std.testing.expect(result_has(&p, "\"text\":\"Pay.\",\"guard\":\"not Paid(Hero)\""));
    try std.testing.expect(try p.write_dialogue("main.bespoke", edit));
    try std.testing.expectEqualStrings("scene Quay:\n  cast: Hero, Guide\n\nrelation Paid(who)\n\ndialogue AskGuide:\n  speaker Guide\n  say \"Well, traveller?\"\n  choice \"Pay.\" if not Paid(Hero):\n    remember Paid(Hero)\n    say \"Thanks.\"\n  choice \"Goodbye.\":\n    say \"Bye.\"\n\non cue TalksTo(Hero, Guide):\n  talk AskGuide\n", p.find("main.bespoke").?);

    // A typo previews as an error, and is refused by the compiler on write; a jump of two
    // levels is refused before either.
    try std.testing.expect(!try p.preview_dialogue("dialogue\tAskGuide\nline\t0\tspeaker Guide\nline\t0\twalk Hero to Quay\n"));
    try std.testing.expect(result_has(&p, "belongs in a handler"));
    try std.testing.expect(!try p.write_dialogue("main.bespoke", "dialogue\tAskGuide\nline\t0\tspeaker Guide\nline\t2\tsay \"x\"\n"));
    try std.testing.expect(!try p.write_dialogue("main.bespoke", "dialogue\tFarewell\nline\t0\tspeaker Nobody\nline\t0\ttalk Nowhere\n"));
    try std.testing.expect(result_has(&p, "no dialogue 'Nowhere'"));
}

test "D-344: the dialogue editor keeps a dialogue's parameters" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    const before = "scene Quay:\n  cast: Hero, Guide, Tellwright\n\ndialogue Ledger(who):\n  speaker Guide\n  say \"{who}?\"\n\non cue TalksTo(Hero, Guide):\n  talk Ledger(Tellwright)\n";
    try p.add("main.bespoke", before);
    try std.testing.expect(try p.write_dialogue("main.bespoke", "dialogue\tLedger\nline\t0\tspeaker Guide\nline\t0\tsay \"Next, {who}.\"\n"));
    try std.testing.expectEqualStrings("scene Quay:\n  cast: Hero, Guide, Tellwright\n\ndialogue Ledger(who):\n  speaker Guide\n  say \"Next, {who}.\"\n\non cue TalksTo(Hero, Guide):\n  talk Ledger(Tellwright)\n", p.find("main.bespoke").?);
}

test "P68-05: the dialogue editor round-trips staging lines inside a dialogue block" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    const before =
        "scene Quay:\n  cast: Hero, Guide\n\n" ++
        "on cue Chime(who):\n  say Hero: \"Ding.\"\n\n" ++
        "on cue Greets(a, b):\n  say Guide: \"Well met.\"\n\n" ++
        "dialogue AskGuide:\n  speaker Guide\n  say \"Watch.\"\n  choice \"Goodbye.\":\n    say \"Bye.\"\n\n" ++
        "on cue TalksTo(Hero, Guide):\n  talk AskGuide\n";
    try p.add("main.bespoke", before);

    const edit =
        "dialogue\tAskGuide\n" ++
        "line\t0\tspeaker Guide\n" ++
        "line\t0\tsay \"Watch.\"\n" ++
        "line\t0\tanimate(Guide, Nod)\n" ++
        "line\t0\tshake screen for 2 ticks\n" ++
        "line\t0\tfire Chime(Guide)\n" ++
        "line\t0\tact Greets(Hero, Guide)\n" ++
        "line\t0\twait 2 ticks\n" ++
        "line\t0\tchoice \"Goodbye.\":\n" ++
        "line\t1\twait 1 ticks\n" ++
        "line\t1\tsay \"Bye.\"\n";
    try std.testing.expect(try p.preview_dialogue(edit));
    try std.testing.expect(result_has(&p, "\"choice\":false,\"stage\":true"));
    try std.testing.expect(result_has(&p, "\"text\":\"shake screen for 2 ticks\""));
    try std.testing.expect(try p.write_dialogue("main.bespoke", edit));
    try std.testing.expectEqualStrings(
        "scene Quay:\n  cast: Hero, Guide\n\n" ++
            "on cue Chime(who):\n  say Hero: \"Ding.\"\n\n" ++
            "on cue Greets(a, b):\n  say Guide: \"Well met.\"\n\n" ++
            "dialogue AskGuide:\n  speaker Guide\n  say \"Watch.\"\n  animate(Guide, Nod)\n  shake screen for 2 ticks\n  fire Chime(Guide)\n  act Greets(Hero, Guide)\n  wait 2 ticks\n  choice \"Goodbye.\":\n    wait 1 ticks\n    say \"Bye.\"\n\n" ++
            "on cue TalksTo(Hero, Guide):\n  talk AskGuide\n",
        p.find("main.bespoke").?,
    );
    try std.testing.expect(try p.dialogue("main.bespoke"));
    var parsed_dlg = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, p.result.items, .{});
    parsed_dlg.deinit();
    try std.testing.expect(result_has(&p, "\"text\":\"wait 2 ticks\""));
    try std.testing.expect(result_has(&p, "\"stage\":true,\"depth\":1,\"speaker\":\"\",\"text\":\"wait 1 ticks\""));
    try std.testing.expect(!try p.preview_dialogue("dialogue\tAskGuide\nline\t0\tspeaker Guide\nline\t0\twalk Hero to Quay\n"));
}

test "set_image_frames rewrites only frames WxH, checks with the compiler, and rolls back on refusal" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();

    const w: u32 = 12;
    const h: u32 = 8;
    const pixels = try std.testing.allocator.alloc(u8, w * h * 4);
    defer std.testing.allocator.free(pixels);
    @memset(pixels, 255);
    const png_bytes = try png_write.encode_checked(std.testing.allocator, w, h, pixels);
    defer std.testing.allocator.free(png_bytes);

    // UTF-8 BOM, CRLF endings, trailing comment, and no final newline must all survive unchanged.
    const bom = "\xEF\xBB\xBF";
    const before = bom ++
        "scene Quay:\r\n  cast: Hero\r\n  props: Lamp\r\n\r\n" ++
        "image LampSheet from \"art/lamp.png\" frames 6x8 # two frames\r\n\r\n" ++
        "sprite Lamp: LampSheet\r\n  idle: 0 for 12, 1 for 12";
    try p.add("main.bespoke", before);
    try p.add("art/lamp.png", png_bytes);

    // Accepted rewrite: 6x8 -> 4x8 (3 frames).
    try std.testing.expect(try p.set_image_frames("main.bespoke", .{
        .name = "LampSheet",
        .frame_width = 4,
        .frame_height = 8,
        .png = png_bytes,
    }));
    const want_after = bom ++
        "scene Quay:\r\n  cast: Hero\r\n  props: Lamp\r\n\r\n" ++
        "image LampSheet from \"art/lamp.png\" frames 4x8 # two frames\r\n\r\n" ++
        "sprite Lamp: LampSheet\r\n  idle: 0 for 12, 1 for 12";
    try std.testing.expectEqualStrings(want_after, p.find("main.bespoke").?);
    try std.testing.expectEqualStrings(png_bytes, p.find("art/lamp.png").?);

    // Compiler refusal: 12x8 (1 frame) leaves idle referencing frame 1, so both files roll back.
    const alt_pixels = try std.testing.allocator.alloc(u8, w * h * 4);
    defer std.testing.allocator.free(alt_pixels);
    @memset(alt_pixels, 0);
    const alt_png = try png_write.encode_checked(std.testing.allocator, w, h, alt_pixels);
    defer std.testing.allocator.free(alt_png);
    try std.testing.expect(!try p.set_image_frames("main.bespoke", .{
        .name = "LampSheet",
        .frame_width = 12,
        .frame_height = 8,
        .png = alt_png,
    }));
    try std.testing.expectEqualStrings(want_after, p.find("main.bespoke").?);
    try std.testing.expectEqualStrings(png_bytes, p.find("art/lamp.png").?);

    // Refused before edit: side > 2048 and non-dividing frame width.
    try std.testing.expect(!try p.set_image_frames("main.bespoke", .{
        .name = "LampSheet",
        .frame_width = 2049,
        .frame_height = 8,
        .png = alt_png,
    }));
    try std.testing.expect(result_has(&p, "\"written\":false"));
    try std.testing.expect(!try p.set_image_frames("main.bespoke", .{
        .name = "LampSheet",
        .frame_width = 5,
        .frame_height = 8,
        .png = alt_png,
    }));
    try std.testing.expectEqualStrings(want_after, p.find("main.bespoke").?);
    try std.testing.expectEqualStrings(png_bytes, p.find("art/lamp.png").?);

    // Refused: changing sheet pixel size (D-240 item 4).
    const big_pixels = try std.testing.allocator.alloc(u8, 16 * 8 * 4);
    defer std.testing.allocator.free(big_pixels);
    @memset(big_pixels, 255);
    const big_png = try png_write.encode_checked(std.testing.allocator, 16, 8, big_pixels);
    defer std.testing.allocator.free(big_png);
    try std.testing.expect(!try p.set_image_frames("main.bespoke", .{
        .name = "LampSheet",
        .frame_width = 4,
        .frame_height = 8,
        .png = big_png,
    }));
    try std.testing.expectEqualStrings(want_after, p.find("main.bespoke").?);

    // Appending `frames WxH` when the line had none.
    const no_frames = "scene Quay:\n  cast: Hero\n\nimage LampSheet from \"art/lamp.png\" # single\n";
    try p.add("main.bespoke", no_frames);
    try std.testing.expect(try p.set_image_frames("main.bespoke", .{
        .name = "LampSheet",
        .frame_width = 6,
        .frame_height = 8,
        .png = png_bytes,
    }));
    try std.testing.expectEqualStrings("scene Quay:\n  cast: Hero\n\nimage LampSheet from \"art/lamp.png\" frames 6x8 # single\n", p.find("main.bespoke").?);
}

test "P55-01: scores decodes 16th-note scores, refuses free-form MML, and write_score round-trips cleanly" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();

    const before =
        \\# header comment
        \\scene Hall:
        \\  cast: Bard
        \\  marks: Stage
        \\
        \\score Theme:
        \\  lead "t124 o4 l16 v10 @f0 c4 e8 L @s2 A4,7 g4"
        \\  bass "o3 l8 v9 @s1 c r c L g r"
        \\  drums "l16 v8 k8 s8 h8 L h8 k8"
        \\  scene Hall
        \\
        \\score Freeform: "t120 o4 l3 c d e"
        \\
        \\routine Sing(Bard):
        \\  say Bard: "Unchanged!"
        \\
    ;
    try p.add("main.bespoke", before);

    try std.testing.expect(try p.scores("main.bespoke"));
    try std.testing.expect(result_has(&p, "\"name\":\"Theme\""));
    try std.testing.expect(result_has(&p, "\"editable\":true"));
    try std.testing.expect(result_has(&p, "\"loop_row\":6"));
    try std.testing.expect(result_has(&p, "\"voice\":\"@f0\""));
    try std.testing.expect(result_has(&p, "\"voice\":\"@s2\""));
    try std.testing.expect(result_has(&p, "\"arp\":[3,4,7]"));
    try std.testing.expect(result_has(&p, "\"name\":\"Freeform\""));
    try std.testing.expect(result_has(&p, "\"editable\":false"));
    try std.testing.expect(result_has(&p, "12 ticks"));

    // Write back an edited Theme: preserves header, Freeform, Sing routine, and scene Hall.
    const edit_req =
        \\{"name":"Theme","scenes":["Hall"],"rows":8,"tempo":132,"loop_row":4,"parts":[
        \\  [{"row":0,"kind":"note","midi":60,"vol":11,"voice":"@f0"},{"row":1,"kind":"hold"},{"row":4,"kind":"note","midi":67,"vol":12,"voice":"@s2","arp":[3,4,7]},{"row":5,"kind":"hold"}],
        \\  [{"row":0,"kind":"note","midi":48,"vol":9,"voice":"@s1"},{"row":4,"kind":"note","midi":55}],
        \\  [],
        \\  [{"row":0,"kind":"drum","drum":"kick","vol":8},{"row":4,"kind":"drum","drum":"snare"}]
        \\]}
    ;
    try std.testing.expect(try p.write_score("main.bespoke", edit_req));
    try std.testing.expect(result_has(&p, "\"written\":true"));
    try std.testing.expect(try p.check("main.bespoke"));

    const after = try std.testing.allocator.dupe(u8, p.find("main.bespoke").?);
    defer std.testing.allocator.free(after);
    try std.testing.expect(std.mem.startsWith(u8, after, "# header comment\nscene Hall:\n"));
    try std.testing.expect(std.mem.indexOf(u8, after, "score Freeform: \"t120 o4 l3 c d e\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, after, "routine Sing(Bard):\n  say Bard: \"Unchanged!\"") != null);
    try std.testing.expect(std.mem.indexOf(u8, after, "  scene Hall\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, after, "@f0") != null);
    try std.testing.expect(std.mem.indexOf(u8, after, "@s2 A4,7") != null);

    // Refused write (compiler rejects t999) leaves script bytes untouched.
    const bad_req = "{\"name\":\"Theme\",\"scenes\":[\"Hall\"],\"rows\":4,\"tempo\":999,\"loop_row\":null,\"parts\":[[{\"row\":0,\"kind\":\"note\",\"midi\":60}],[],[],[]]}";
    try std.testing.expect(!try p.write_score("main.bespoke", bad_req));
    try std.testing.expectEqualStrings(after, p.find("main.bespoke").?);
}

test "P55-03: write_score creates a new score, refuses duplicates, and serializes [ ]n pattern repeats" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();

    const before =
        \\scene Quay:
        \\  cast: Sailor
        \\  marks: Pier
        \\
        \\routine Greet(Sailor):
        \\  say Sailor: "Ahoy."
        \\
    ;
    try p.add("main.bespoke", before);

    const create_req =
        \\{"name":"Fanfare","create":true,"scenes":["Quay"],"rows":16,"pat_rows":8,"tempo":128,"loop_row":0,"parts":[
        \\  [{"row":0,"kind":"note","midi":60},{"row":8,"kind":"note","midi":60}],
        \\  [],[],[]
        \\]}
    ;
    try std.testing.expect(try p.write_score("main.bespoke", create_req));
    try std.testing.expect(result_has(&p, "\"written\":true"));
    try std.testing.expect(try p.check("main.bespoke"));

    const after = p.find("main.bespoke").?;
    try std.testing.expect(std.mem.indexOf(u8, after, "score Fanfare:") != null);
    try std.testing.expect(std.mem.indexOf(u8, after, "t128 L [ o4 c16 r4.&r16 ]2") != null);
    try std.testing.expect(std.mem.indexOf(u8, after, "  scene Quay\n") != null);

    // Duplicate create is refused without modifying script.
    try std.testing.expect(!try p.write_score("main.bespoke", create_req));
    try std.testing.expect(result_has(&p, "score already exists"));
    try std.testing.expectEqualStrings(after, p.find("main.bespoke").?);
}

test "P55-04: TrackerAudio renders non-zero PCM, advances playhead, respects mute mask, and auditions notes" {
    var ta = TrackerAudio.init(std.testing.allocator);
    defer ta.deinit();

    const play_req =
        \\{"name":"Theme","rows":16,"pat_rows":16,"tempo":120,"loop_row":0,"parts":[
        \\  [{"row":0,"kind":"note","midi":60,"vol":12,"voice":"@f0"},{"row":4,"kind":"note","midi":64,"vol":12,"voice":"@s0"}],
        \\  [{"row":0,"kind":"note","midi":48,"vol":10,"voice":"@1"}],
        \\  [],
        \\  [{"row":0,"kind":"drum","drum":"kick","vol":10}]
        \\]}
    ;
    try std.testing.expect(try ta.play(play_req, 0));
    try std.testing.expect(ta.playing);
    try std.testing.expectEqual(@as(i32, 0), ta.current_row());

    var energy: u64 = 0;
    for (0..12) |_| {
        const ptr = ta.render(1024);
        for (ptr[0..2048]) |s| energy += @abs(@as(i64, s));
    }
    try std.testing.expect(energy > 0);
    try std.testing.expect(ta.current_row() >= 1);

    // Muting all 4 channels produces zero output while advancing the playhead.
    const row_before_mute = ta.current_row();
    ta.set_mute_mask(0x0F);
    var muted_energy: u64 = 0;
    for (0..6) |_| {
        const ptr = ta.render(1024);
        for (ptr[0..2048]) |s| muted_energy += @abs(@as(i64, s));
    }
    try std.testing.expectEqual(@as(u64, 0), muted_energy);
    try std.testing.expect(ta.current_row() > row_before_mute);
    ta.stop();
    try std.testing.expect(!ta.playing);

    // Auditioning a SID note and a kick drum both produce non-zero PCM.
    try std.testing.expect(try ta.audition_note(0, 60, 12, "@s0"));
    var aud_energy: u64 = 0;
    for (0..4) |_| {
        const ptr = ta.render(1024);
        for (ptr[0..2048]) |s| aud_energy += @abs(@as(i64, s));
    }
    try std.testing.expect(aud_energy > 0);

    try std.testing.expect(try ta.audition_note(3, 0, 12, ""));
    var drum_energy: u64 = 0;
    for (0..4) |_| {
        const ptr = ta.render(1024);
        for (ptr[0..2048]) |s| drum_energy += @abs(@as(i64, s));
    }
    try std.testing.expect(drum_energy > 0);
}

test "P55-05: scores and write_score round-trip @(Name), write_instrument creates/edits/rolls back, and TrackerAudio auditions custom patches" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();

    const before =
        \\scene Hall:
        \\  marks: Stage
        \\instrument WarmBrass fm:
        \\  algorithm fm
        \\  feedback 4
        \\  modulator mult 2, level 180
        \\  carrier mult 2, level 220
        \\score Song:
        \\  lead "t120 o4 l8 @(WarmBrass) c d"
        \\  scene Hall
        \\
    ;
    try p.add("main.bespoke", before);
    try std.testing.expect(try p.scores("main.bespoke"));
    try std.testing.expect(result_has(&p, "\"editable\":true"));
    try std.testing.expect(result_has(&p, "\"voice\":\"@(WarmBrass)\""));
    try std.testing.expect(result_has(&p, "\"instruments\":[{\"name\":\"WarmBrass\",\"kind\":\"fm\""));

    // Create a custom SID instrument, edit WarmBrass, then test refused invalid feedback leaves script unchanged.
    const create_sid =
        \\{"name":"GlassPad","kind":"sid","create":true,"sid":{"wave":{"triangle":true,"pulse":true},"duty":20480,"pwm_rate":120000,"pwm_depth":6000,"filter_mode":"low_pass","cutoff":4200,"resonance":160,"attack":120,"sustain":200,"release":80,"arp_len":3,"arp_offsets":[0,4,7],"arp_samples":735}}
    ;
    try std.testing.expect(try p.write_instrument("main.bespoke", create_sid));
    try std.testing.expect(result_has(&p, "\"written\":true"));
    try std.testing.expect(std.mem.indexOf(u8, p.find("main.bespoke").?, "instrument GlassPad sid:") != null);

    const edit_fm =
        \\{"name":"WarmBrass","kind":"fm","create":false,"fm":{"algorithm":"additive","feedback":6,"modulator":{"mult":3,"wave":"half_sine","level":160},"carrier":{"mult":2,"level":230}}}
    ;
    try std.testing.expect(try p.write_instrument("main.bespoke", edit_fm));
    try std.testing.expect(try p.check("main.bespoke"));
    const snapshot = try std.testing.allocator.dupe(u8, p.find("main.bespoke").?);
    defer std.testing.allocator.free(snapshot);
    try std.testing.expect(std.mem.indexOf(u8, snapshot, "  algorithm additive\n  feedback 6\n") != null);

    // Deleting WarmBrass while Song references @(WarmBrass) is refused and rolled back cleanly.
    try std.testing.expect(!try p.write_instrument("main.bespoke", "{\"name\":\"WarmBrass\",\"kind\":\"fm\",\"delete\":true}"));
    try std.testing.expectEqualStrings(snapshot, p.find("main.bespoke").?);

    // Sync TrackerAudio from project and audition/play custom FM & SID.
    var ta = TrackerAudio.init(std.testing.allocator);
    defer ta.deinit();
    try ta.sync_from_project(&p, "main.bespoke");
    try std.testing.expect(try ta.audition_note(0, 60, 12, "@(GlassPad)"));
    var e1: u64 = 0;
    for (0..4) |_| {
        const ptr = ta.render(1024);
        for (ptr[0..2048]) |s| e1 += @abs(@as(i64, s));
    }
    try std.testing.expect(e1 > 0);

    try std.testing.expect(try ta.audition_patch(edit_fm, 60, 12));
    var e2: u64 = 0;
    for (0..4) |_| {
        const ptr = ta.render(1024);
        for (ptr[0..2048]) |s| e2 += @abs(@as(i64, s));
    }
    try std.testing.expect(e2 > 0);
}

test "P70-02 / D-301..D-305: scores and write_score round-trip marks, jumps, layers, fades, and leave at mark" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();

    const before =
        \\scene Yard:
        \\  cast: Hero, Harbour
        \\
        \\relation Danger(who)
        \\relation Calm(who)
        \\relation Victory(who)
        \\relation Urgent(who)
        \\
        \\score Verse:
        \\  lead "t120 !Top c4 r2. c4 r2."
        \\  bass "o3 c4 r2. c4 r2."
        \\
        \\score Battle:
        \\  lead "t120 !Intro c4 r2. !Loop c4 r2. !End c4 r2."
        \\  bass "o3 c4 r2. !Loop c4 r2. !End c4 r2." while Danger(Harbour) fade 4
        \\  scene Yard
        \\  jump Loop to Intro while not Calm(Harbour)
        \\  jump End to Verse Top while Victory(Hero)
        \\  fade tempo to 140 over 2 while Urgent(Harbour)
        \\  leave at mark
        \\
    ;
    try p.add("main.bespoke", before);
    try std.testing.expect(try p.scores("main.bespoke"));
    var parsed_json = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, p.result.items, .{});
    parsed_json.deinit();
    try std.testing.expect(result_has(&p, "\"name\":\"Battle\""));
    try std.testing.expect(result_has(&p, "\"editable\":true"));
    try std.testing.expect(result_has(&p, "\"marks\":[{\"row\":0,\"name\":\"Intro\"},{\"row\":16,\"name\":\"Loop\"},{\"row\":32,\"name\":\"End\"}]"));
    try std.testing.expect(result_has(&p, "\"leave_at_mark\":true"));
    try std.testing.expect(result_has(&p, "\"layers\":[null,{\"negated\":false,\"relation\":\"Danger\",\"args\":[\"Harbour\"],\"fade\":4},null,null]"));
    try std.testing.expect(result_has(&p, "\"jumps\":[{\"from\":\"Loop\",\"to\":\"Intro\",\"score\":null,\"negated\":true,\"relation\":\"Calm\",\"args\":[\"Harbour\"]},{\"from\":\"End\",\"to\":\"Top\",\"score\":\"Verse\",\"negated\":false,\"relation\":\"Victory\",\"args\":[\"Hero\"]}]"));
    try std.testing.expect(result_has(&p, "\"fades\":[{\"param\":\"tempo\",\"target\":140,\"beats\":2,\"negated\":false,\"relation\":\"Urgent\",\"args\":[\"Harbour\"]}]"));

    // Rewrite Battle with identical pattern bars on rows 0, 16, 32: marks prevent [ ]3 folding.
    const edit_req =
        \\{"name":"Battle","scenes":["Yard"],"rows":48,"pat_rows":16,"tempo":120,"loop_row":16,
        \\"marks":[{"row":0,"name":"Intro"},{"row":16,"name":"Loop"},{"row":32,"name":"End"}],
        \\"layers":[null,{"negated":false,"relation":"Danger","args":["Harbour"],"fade":6},null,null],
        \\"jumps":[{"from":"Loop","to":"Intro","score":null,"negated":true,"relation":"Calm","args":["Harbour"]},{"from":"End","to":"Top","score":"Verse","negated":false,"relation":"Victory","args":["Hero"]}],
        \\"fades":[{"param":"bass","target":50,"beats":3,"negated":false,"relation":"Danger","args":["Harbour"]}],
        \\"leave_at_mark":true,
        \\"parts":[
        \\  [{"row":0,"kind":"note","midi":60},{"row":16,"kind":"note","midi":60},{"row":32,"kind":"note","midi":60}],
        \\  [{"row":0,"kind":"note","midi":48},{"row":16,"kind":"note","midi":48},{"row":32,"kind":"note","midi":48}],
        \\  [],[]
        \\]}
    ;
    try std.testing.expect(try p.write_score("main.bespoke", edit_req));
    try std.testing.expect(result_has(&p, "\"written\":true"));
    try std.testing.expect(try p.check("main.bespoke"));

    const after = try std.testing.allocator.dupe(u8, p.find("main.bespoke").?);
    defer std.testing.allocator.free(after);
    try std.testing.expect(std.mem.indexOf(u8, after, "!Intro") != null);
    try std.testing.expect(std.mem.indexOf(u8, after, "!Loop") != null);
    try std.testing.expect(std.mem.indexOf(u8, after, "!End") != null);
    try std.testing.expect(std.mem.indexOf(u8, after, "while Danger(Harbour) fade 6") != null);
    try std.testing.expect(std.mem.indexOf(u8, after, "  jump Loop to Intro while not Calm(Harbour)\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, after, "  jump End to Verse Top while Victory(Hero)\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, after, "  fade bass to 50 over 3 while Danger(Harbour)\n") != null);
    try std.testing.expect(std.mem.indexOf(u8, after, "  leave at mark\n") != null);

    // Invalid interactive combination (`leave at mark` with zero marks) is refused and rolled back.
    const bad_req = "{\"name\":\"Battle\",\"scenes\":[\"Yard\"],\"rows\":16,\"pat_rows\":16,\"tempo\":120,\"leave_at_mark\":true,\"parts\":[[{\"row\":0,\"kind\":\"note\",\"midi\":60}],[],[],[]]}";
    try std.testing.expect(!try p.write_score("main.bespoke", bad_req));
    try std.testing.expectEqualStrings(after, p.find("main.bespoke").?);
}

test "P70-03 / D-319..D-321: cast lists party members and declared verbsets for Studio Stage UI" {
    var p = Project.init(std.testing.allocator);
    defer p.deinit();
    try p.add("main.bespoke",
        \\scene Pier:
        \\  cast: Rosa, Joey
        \\  marks: Steps
        \\
        \\party Rosa, Joey
        \\
        \\verbset Spirits:
        \\  verb Attunes: "Attune" word "attune with" at range
        \\  verb Releases: "Release"
        \\
    );
    try std.testing.expect(try p.cast("main.bespoke"));
    var parsed = try std.json.parseFromSlice(std.json.Value, std.testing.allocator, p.result.items, .{});
    parsed.deinit();
    try std.testing.expect(result_has(&p, "\"party\":[\"Rosa\",\"Joey\"]"));
    try std.testing.expect(result_has(&p, "\"verbsets\":[{\"name\":\"Spirits\",\"verbs\":[{\"cue\":\"Attunes\",\"label\":\"Attune\",\"word\":\"attune with\",\"at_range\":true},{\"cue\":\"Releases\",\"label\":\"Release\",\"word\":\"Release\",\"at_range\":false}]"));
}
