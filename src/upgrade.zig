//! `bespoke upgrade`: rewrites a 1.x script in the spellings 2.0 keeps (P76-08, D-392).
//!
//! The compiler's own parser finds the changes, reading the script as 1.x did, so nothing is
//! matched by its look: a `!` in a sentence or a score, or `verb` in a verb set, is never
//! touched. A rewrite counts only when the new text compiles, under 2.0's rules, to the package
//! the old text did under 1.x's.
const std = @import("std");
const compiler = @import("compiler.zig");
const includes = compiler.includes;
const package = @import("package.zig");
const Lexer = @import("compiler/lexer.zig").Lexer;
const Parser = @import("compiler/parser.zig").Parser;
const FileSource = compiler.FileSource;
const World = @import("world.zig").World;
const SpatialSystem = @import("spatial.zig").SpatialSystem;

/// One old spelling and what takes its place, at its line and column in the file it is in.
pub const Change = struct { line: u32, column: u32, old: []const u8, new: []const u8 };

/// One file the upgrade rewrites, whole.
pub const File = struct {
    /// Empty for the main script, else the path from the game's folder, as includes read it.
    path: []const u8,
    text: []const u8,
    changes: []const Change,
};

pub const Result = union(enum) {
    /// The files to write, in the order they are read; empty when nothing is old.
    rewritten: []const File,
    /// The script does not compile even as 1.x read it, so nothing was changed.
    refused: compiler.CheckResult,
    /// The rewrite would change what the game does, or does not compile; the script needs a hand.
    differs: compiler.CheckResult,
};

/// Finds the rewrite of `source` and the files it includes. Writes nothing. Everything returned
/// lives in `arena`.
pub fn upgrade(arena: std.mem.Allocator, source: []const u8, files: ?FileSource) !Result {
    const before = compiler.check_reading(arena, source, files, &@import("reserved.zig").AUTHOR_FACING, .old);
    if (!before.is_valid) return .{ .refused = before };

    var failure = includes.Failure{};
    const expanded = try includes.expand(arena, source, files, &failure);
    var lex = Lexer.init(arena, expanded.text);
    var parse = try Parser.init(arena, &lex);
    parse.files = files;
    parse.upgrading = true;
    _ = try parse.parse_program();
    if (parse.edits.items.len == 0) return .{ .rewritten = &.{} };
    std.mem.sort(Parser.Edit, parse.edits.items, {}, struct {
        fn earlier(_: void, a: Parser.Edit, b: Parser.Edit) bool {
            return if (a.start == b.start) a.end < b.end else a.start < b.start;
        }
    }.earlier);

    // An edit is found in the expanded text and made in the file each line came from, whose own
    // line endings and include lines the expanded text does not have.
    var out: std.ArrayList(File) = .empty;
    try out.append(arena, try rewrite(arena, expanded, parse.edits.items, "", source));
    for (expanded.segments) |seg| {
        const done = for (out.items) |f| {
            if (std.mem.eql(u8, f.path, seg.file)) break true;
        } else false;
        if (done) continue;
        const fs = files.?;
        try out.append(arena, try rewrite(arena, expanded, parse.edits.items, seg.file, try fs.read(fs.context, arena, seg.file)));
    }

    var overlay = Overlay{ .inner = files, .files = out.items };
    const after = compiler.check_source_with(arena, out.items[0].text, overlay.source());
    if (!after.is_valid) return .{ .differs = after };
    const was = try packaged(arena, source, files, .old);
    const now = try packaged(arena, out.items[0].text, overlay.source(), .current);
    if (!std.mem.eql(u8, was, now)) return .{ .differs = after };

    var changed: std.ArrayList(File) = .empty;
    for (out.items) |f| if (f.changes.len > 0) try changed.append(arena, f);
    return .{ .rewritten = changed.items };
}

/// `raw`, the file at `path`, with the edits that fall in it.
fn rewrite(arena: std.mem.Allocator, expanded: includes.Expanded, edits: []const Parser.Edit, path: []const u8, raw: []const u8) !File {
    var text: std.ArrayList(u8) = .empty;
    var changes: std.ArrayList(Change) = .empty;
    var copied: usize = 0;
    for (edits) |e| {
        const start = place(expanded, e.start);
        if (!std.mem.eql(u8, start.file, path)) continue;
        const end = place(expanded, e.end);
        const from = offset(raw, start);
        const to = offset(raw, end);
        try text.appendSlice(arena, raw[copied..from]);
        try text.appendSlice(arena, e.text);
        copied = to;
        if (e.counts) try changes.append(arena, .{
            .line = start.line,
            .column = start.column,
            .old = std.mem.trim(u8, raw[from..to], " \t\r\n"),
            .new = std.mem.trim(u8, e.text, " "),
        });
    }
    try text.appendSlice(arena, raw[copied..]);
    return .{ .path = path, .text = text.items, .changes = changes.items };
}

const Place = struct { file: []const u8, line: u32, column: u32 };

fn place(expanded: includes.Expanded, at: usize) Place {
    const before = expanded.text[0..at];
    const line_start = if (std.mem.lastIndexOfScalar(u8, before, '\n')) |i| i + 1 else 0;
    const found = expanded.locate(@intCast(std.mem.count(u8, before, "\n") + 1));
    return .{ .file = found.file, .line = found.line, .column = @intCast(at - line_start + 1) };
}

fn offset(raw: []const u8, at: Place) usize {
    var start: usize = 0;
    for (1..at.line) |_| start = std.mem.indexOfScalarPos(u8, raw, start, '\n').? + 1;
    return start + at.column - 1;
}

/// The files as rewritten, over the ones on disk, so the rewrite is compiled before it is kept.
const Overlay = struct {
    inner: ?FileSource,
    files: []const File,

    fn source(self: *Overlay) ?FileSource {
        return if (self.inner == null) null else .{ .context = self, .read = read };
    }

    fn read(context: *anyopaque, allocator: std.mem.Allocator, path: []const u8) anyerror![]const u8 {
        const self: *Overlay = @ptrCast(@alignCast(context));
        const key = try includes.normalize(allocator, path);
        defer allocator.free(key);
        for (self.files) |f| if (f.path.len > 0 and std.mem.eql(u8, f.path, key)) return allocator.dupe(u8, f.text);
        const inner = self.inner.?;
        return inner.read(inner.context, allocator, path);
    }
};

fn packaged(arena: std.mem.Allocator, source: []const u8, files: ?FileSource, spellings: compiler.Spellings) ![]const u8 {
    var world = try World.init(arena, @import("world.zig").DEFAULT_ARENA_SIZE);
    defer world.deinit();
    var spatial = SpatialSystem.init(arena);
    defer spatial.deinit();
    var compiled = try compiler.compile_reading(arena, &world, &spatial, source, files, spellings);
    defer compiled.deinit();
    var out: std.Io.Writer.Allocating = .init(arena);
    try package.save_package(arena, &out.writer, &compiled, &world, &spatial);
    return out.written();
}

const testing = std.testing;

const MemFiles = struct {
    path: []const u8,
    body: []const u8,

    fn source(self: *MemFiles) FileSource {
        return .{ .context = self, .read = read };
    }

    fn read(context: *anyopaque, allocator: std.mem.Allocator, path: []const u8) anyerror![]const u8 {
        const self: *MemFiles = @ptrCast(@alignCast(context));
        const key = try includes.normalize(allocator, path);
        defer allocator.free(key);
        return if (std.mem.eql(u8, key, self.path)) allocator.dupe(u8, self.body) else error.FileNotFound;
    }
};

test "P76-08: upgrade rewrites every old spelling and leaves the rest of the script as it was" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const old =
        \\scene:Yard
        \\cast: Hero, Scout
        \\props: Lamp
        \\relation Lit(thing)
        \\relation Held(who, thing)
        \\score Watch:
        \\  lead "t120 o4 c1 !Calm L e1 !Turn g1"
        \\  drums "l8 L k r" while !Lit(Lamp)
        \\  jump Turn to Calm while !Lit(Lamp)
        \\  scene Yard
        \\verb Uses(Hero, Lamp) where !Lit(Lamp),Held(Hero, Lamp): # verb, ! and scene: stay here
        \\  remember Held[Hero, Lamp]
        \\  say Scene: "Light! say Scene: and resume, currently"
        \\  say Scene to Hero: (all is well)
        \\  say Scene: Dark outside
        \\  say Scene:
        \\  "Below."
        \\  if !Lit(Lamp):
        \\    transition to scene: Yard
        \\  if Lamp is !Lit:
        \\    transition to scene:Yard
        \\dialogue ScoutTalk:
        \\  say Scene: "A hush."
        \\  choice "Go" where Lit(Lamp), Held(Hero, Lamp):
        \\    say Scout: "Go."
        \\when currently Lamp is Lit:
        \\  say Hero: "On."
        \\when Lamp stops being Lit:
        \\  resume watching the_road # and wait
        \\scene: Shed: "The Shed"
        \\marks: Door
        \\
    ;
    const new =
        \\scene Yard:
        \\cast: Hero, Scout
        \\props: Lamp
        \\relation Lit(thing)
        \\relation Held(who, thing)
        \\score Watch:
        \\  lead "t120 o4 c1 !Calm L e1 !Turn g1"
        \\  drums "l8 L k r" while !Lit(Lamp)
        \\  jump Turn to Calm while !Lit(Lamp)
        \\  scene Yard
        \\on cue Uses(Hero, Lamp) where not Lit(Lamp) and Held(Hero, Lamp): # verb, ! and scene: stay here
        \\  remember Held(Hero, Lamp)
        \\  narrate "Light! say Scene: and resume, currently"
        \\  narrate "all is well"
        \\  narrate "Dark outside"
        \\  narrate "Below."
        \\  if not Lit(Lamp):
        \\    transition to scene Yard
        \\  if Lamp is not Lit:
        \\    transition to scene Yard
        \\dialogue ScoutTalk:
        \\  narrate "A hush."
        \\  choice "Go" where Lit(Lamp) and Held(Hero, Lamp):
        \\    say Scout: "Go."
        \\when Lamp is Lit:
        \\  say Hero: "On."
        \\when Lamp stops Lit:
        \\  done # and wait
        \\scene Shed: "The Shed"
        \\marks: Door
        \\
    ;
    const got = try upgrade(arena_state.allocator(), old, null);
    if (got != .rewritten) std.debug.print("not rewritten: {s}\n", .{if (got == .refused) got.refused.message() else got.differs.message()});
    try testing.expectEqual(@as(usize, 1), got.rewritten.len);
    try testing.expectEqualStrings(new, got.rewritten[0].text);
    try testing.expectEqual(@as(usize, 19), got.rewritten[0].changes.len);
    const first = got.rewritten[0].changes[1];
    try testing.expectEqualStrings("verb", first.old);
    try testing.expectEqualStrings("on cue", first.new);
    try testing.expectEqual(@as(u32, 11), first.line);

    // What it writes has nothing left to upgrade.
    const again = try upgrade(arena_state.allocator(), new, null);
    try testing.expectEqual(@as(usize, 0), again.rewritten.len);
}

test "P76-08: upgrade edits an included file in place and keeps its line endings" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    var files = MemFiles{ .path = "acts/one.bespoke", .body = "# Act one\r\non cue Uses(Hero):\r\n  say Scene: \"Dawn.\"\r\n" };
    const main = "scene Yard:\ncast: Hero\ninclude \"./acts/one.bespoke\"\nverb Waves(Hero):\n  done\n";
    const got = try upgrade(arena_state.allocator(), main, files.source());
    try testing.expectEqual(@as(usize, 2), got.rewritten.len);
    try testing.expectEqualStrings("", got.rewritten[0].path);
    try testing.expectEqualStrings("scene Yard:\ncast: Hero\ninclude \"./acts/one.bespoke\"\non cue Waves(Hero):\n  done\n", got.rewritten[0].text);
    try testing.expectEqualStrings("acts/one.bespoke", got.rewritten[1].path);
    try testing.expectEqualStrings("# Act one\r\non cue Uses(Hero):\r\n  narrate \"Dawn.\"\r\n", got.rewritten[1].text);
    try testing.expectEqual(@as(u32, 3), got.rewritten[1].changes[0].line);
}

test "P76-08: upgrade writes nothing for a script that never compiled or would not play the same" {
    var arena_state = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena_state.deinit();
    const broken = try upgrade(arena_state.allocator(), "scene: Yard\ncast: Hero\nverb Waves(Hero):\n  say hero \"Hi.\"\n", null);
    try testing.expect(broken == .refused);
    try testing.expectEqual(@as(u32, 4), broken.refused.line);
    // A comment between the speaker and the words, which `narrate` cannot hold.
    const apart = try upgrade(arena_state.allocator(), "scene Yard:\ncast: Hero\non cue Waves(Hero):\n  say Scene: # softly\n  \"Hi.\"\n", null);
    try testing.expect(apart == .differs);
}
