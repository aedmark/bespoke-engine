//! The declared status line (P74-19, D-368): `status: "REP {Rep(Player)} | ..."` at the top of a
//! script, overridden or turned off per scene. The compiler checks each template; hosts carry
//! the templates to the VM (`load_compiled_rules`), and frame capture formats the current
//! scene's line from facts with lookups only, so drawing a status line never interns and never
//! changes the World.

const std = @import("std");
const world_mod = @import("world.zig");
const ask_mod = @import("ask.zig");
const text_limits = @import("text_limits.zig");

const World = world_mod.World;

/// One `status:` line. `scene` is empty for the game's line; `text` is null for `status: none`.
pub const Line = struct {
    scene: []const u8,
    text: ?[]const u8,
};

/// The line a scene shows: its own, else the game's; null when it has none or turned it off.
pub fn pick(lines: []const Line, scene: []const u8) ?[]const u8 {
    if (scene.len > 0) for (lines) |line| {
        if (std.mem.eql(u8, line.scene, scene)) return line.text;
    };
    for (lines) |line| if (line.scene.len == 0) return line.text;
    return null;
}

/// One `{Rel(Subject)}` in a template, split into its two names; null when `inner` has
/// another shape. The compiler refuses any other shape, so at run time a null prints as written.
pub fn fact_names(inner: []const u8) ?struct { relation: []const u8, subject: []const u8 } {
    const open = std.mem.indexOfScalar(u8, inner, '(') orelse return null;
    if (inner.len < open + 2 or inner[inner.len - 1] != ')') return null;
    const relation = std.mem.trim(u8, inner[0..open], " ");
    const subject = std.mem.trim(u8, inner[open + 1 .. inner.len - 1], " ");
    if (relation.len == 0 or subject.len == 0) return null;
    if (std.mem.indexOfAny(u8, relation, " {") != null or std.mem.indexOfAny(u8, subject, " ,()") != null) return null;
    return .{ .relation = relation, .subject = subject };
}

/// Formats `template` into `out`: each `{Rel(Subject)}` becomes the subject's value, a number or
/// a thing's shown name, or `?` when the fact is missing. A line past `STATUS_COLUMNS` keeps whole
/// characters and ends in "..." (D-366).
pub fn format(world: *const World, template: []const u8, out: *[text_limits.STATUS_TEXT]u8) []u8 {
    var full: [text_limits.STATUS_TEXT * 2]u8 = undefined;
    var len: usize = 0;
    var i: usize = 0;
    while (i < template.len and len < full.len) {
        if (template[i] == '{') if (std.mem.indexOfScalarPos(u8, template, i, '}')) |close| {
            len += value_text(world, template[i + 1 .. close], full[len..]).len;
            i = close + 1;
            continue;
        };
        full[len] = template[i];
        len += 1;
        i += 1;
    }
    return fit_columns(out, full[0..len]);
}

fn value_text(world: *const World, inner: []const u8, dest: []u8) []const u8 {
    const names = fact_names(inner) orelse return copy(dest, inner);
    const rel = world.lookup_relation(names.relation) orelse return copy(dest, "?");
    const subject = world.lookup_entity(names.subject) orelse return copy(dest, "?");
    const value = world.get_property(subject, rel) orelse return copy(dest, "?");
    if (world.object_kind(rel) != .entity) {
        var buf: [12]u8 = undefined;
        // A range below 0 or an axis stores two's complement (D-144), printed with its minus
        // sign (P74-23, D-372).
        const signed = if (world.value_bound(rel)) |bound| bound.signed() else false;
        const text = if (signed) std.fmt.bufPrint(&buf, "{d}", .{@as(i32, @bitCast(value))}) else std.fmt.bufPrint(&buf, "{d}", .{value});
        return copy(dest, text catch "?");
    }
    const thing = world_mod.EntityId.from_int(value);
    if (world.display_text(thing)) |shown| return copy(dest, shown);
    const name = world.get_entity_name(thing) orelse return copy(dest, "?");
    return copy(dest, ask_mod.text_of(name) orelse name);
}

fn copy(dest: []u8, text: []const u8) []const u8 {
    const n = @min(dest.len, text.len);
    @memcpy(dest[0..n], text[0..n]);
    return dest[0..n];
}

/// Keeps `text` whole when it fits `STATUS_COLUMNS` characters, else its first columns and "...".
fn fit_columns(out: *[text_limits.STATUS_TEXT]u8, text: []const u8) []u8 {
    var end: usize = 0;
    var columns: usize = 0;
    var cut_at: usize = 0;
    while (end < text.len) {
        const step = @min(std.unicode.utf8ByteSequenceLength(text[end]) catch 1, text.len - end);
        if (columns == text_limits.STATUS_COLUMNS - text_limits.MARKER.len) cut_at = end;
        if (columns == text_limits.STATUS_COLUMNS) {
            @memcpy(out[0..cut_at], text[0..cut_at]);
            @memcpy(out[cut_at..][0..text_limits.MARKER.len], text_limits.MARKER);
            return out[0 .. cut_at + text_limits.MARKER.len];
        }
        end += step;
        columns += 1;
    }
    const n = @min(text.len, out.len);
    @memcpy(out[0..n], text[0..n]);
    return out[0..n];
}

test "P74-19 / D-368: a scene's own line wins, none turns it off, and values fill from facts" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const rep = try world.intern_relation_kind("Rep", .property, .number);
    try world.remember(hero, rep, 7, 0);
    const lines = [_]Line{
        .{ .scene = "", .text = "REP {Rep(Hero)} | MASK {Mask(Hero)}" },
        .{ .scene = "Lobby", .text = null },
        .{ .scene = "Office", .text = "Office" },
    };
    try testing.expectEqualStrings("Office", pick(&lines, "Office").?);
    try testing.expect(pick(&lines, "Lobby") == null);
    const game = pick(&lines, "Hall").?;
    var out: [text_limits.STATUS_TEXT]u8 = undefined;
    try testing.expectEqualStrings("REP 7 | MASK ?", format(&world, game, &out));
    const long = "Status " ++ @as([90]u8, @splat('s'));
    const cut = format(&world, long, &out);
    try testing.expectEqual(text_limits.STATUS_COLUMNS, cut.len);
    try testing.expect(std.mem.endsWith(u8, cut, "ss..."));
    try testing.expectEqualStrings(@as([76]u8, @splat('t'))[0..], format(&world, &@as([76]u8, @splat('t')), &out));
}

test "P74-23 / D-372: a status line prints a signed range's value with its minus sign" {
    const testing = std.testing;
    var world = try World.init(testing.allocator, 1024 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const mood = try world.intern_relation_kind("Mood", .property, .number);
    try world.range_relation(mood, -5, 5);
    const gold = try world.intern_relation_kind("Gold", .property, .number);
    try world.remember(hero, mood, @bitCast(@as(i32, -3)), 0);
    try world.remember(hero, gold, 4000000000, 0);
    var out: [text_limits.STATUS_TEXT]u8 = undefined;
    // An unsigned property past 2^31 still reads as itself.
    try testing.expectEqualStrings("MOOD -3 GOLD 4000000000", format(&world, "MOOD {Mood(Hero)} GOLD {Gold(Hero)}", &out));
    try world.remember(hero, mood, 2, 0);
    try testing.expectEqualStrings("MOOD 2", format(&world, "MOOD {Mood(Hero)}", &out));
}
