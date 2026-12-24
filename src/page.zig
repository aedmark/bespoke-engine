//! `bespoke page <index.html> -o <out.html>`: builds the engine's page script into a game's page
//! (P76-04, D-386). A game keeps a page of its own words and style, with one empty tag naming its
//! module, and every build fills that tag from the engine the game is built with, so a page
//! improvement reaches a made game with its next engine and the page stays one file.

const std = @import("std");

pub const SCRIPT = @embedFile("page.js");

const TAG_OPEN = "<script data-bespoke=\"";
const TAG_CLOSE = "\"></script>";
const MODULE = "{{module}}";

pub const Error = error{ NoPageTag, SeveralPageTags, InvalidModuleName };

/// The page with its tag filled. The module's name lands inside a quoted string in the script, so
/// it is held to a plain file name; the caller owns the result.
pub fn build(allocator: std.mem.Allocator, html: []const u8) (Error || std.mem.Allocator.Error)![]u8 {
    const at = std.mem.indexOf(u8, html, TAG_OPEN) orelse return error.NoPageTag;
    const rest = html[at + TAG_OPEN.len ..];
    if (std.mem.indexOf(u8, rest, TAG_OPEN) != null) return error.SeveralPageTags;
    const quote = std.mem.indexOfScalar(u8, rest, '"') orelse return error.NoPageTag;
    // A tag that is already filled, as in a built page, is not a page to build from.
    if (!std.mem.startsWith(u8, rest[quote..], TAG_CLOSE)) return error.NoPageTag;
    const module = rest[0..quote];
    if (!valid_module(module)) return error.InvalidModuleName;

    const hole = std.mem.indexOf(u8, SCRIPT, MODULE).?;
    return std.mem.concat(allocator, u8, &.{
        html[0 .. at + TAG_OPEN.len], module,                         "\">\n",
        SCRIPT[0..hole],              module,                         SCRIPT[hole + MODULE.len ..],
        "</script>",                  rest[quote + TAG_CLOSE.len ..],
    });
}

fn valid_module(name: []const u8) bool {
    if (!std.mem.endsWith(u8, name, ".wasm") or name.len == ".wasm".len) return false;
    for (name) |ch| if (!std.ascii.isAlphanumeric(ch) and ch != '_' and ch != '-' and ch != '.') return false;
    return true;
}

const testing = std.testing;

test "P76-04: the page's one empty tag takes the engine's script and its module's name" {
    const html = "<body><p>Words</p>\n<script data-bespoke=\"tide.wasm\"></script>\n</body>";
    const page = try build(testing.allocator, html);
    defer testing.allocator.free(page);
    try testing.expect(std.mem.startsWith(u8, page, "<body><p>Words</p>\n<script data-bespoke=\"tide.wasm\">\n"));
    try testing.expect(std.mem.endsWith(u8, page, "})();\n</script>\n</body>"));
    // The loader `tools/pack_game_page.py` and the Studio's export replace.
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, page, "WebAssembly.instantiateStreaming(fetch('tide.wasm'), {})"));
    try testing.expect(std.mem.indexOf(u8, page, "{{") == null);
}

test "P76-04: a page with no empty tag, two, or an unsafe module name is refused" {
    const tag = "<script data-bespoke=\"tide.wasm\"></script>";
    try testing.expectError(error.NoPageTag, build(testing.allocator, "<body></body>"));
    try testing.expectError(error.SeveralPageTags, build(testing.allocator, tag ++ tag));
    for ([_][]const u8{ "", ".wasm", "tide", "../tide.wasm", "tide.wasm'+x+'.wasm", "a b.wasm" }) |name| {
        const html = try std.mem.concat(testing.allocator, u8, &.{ "<script data-bespoke=\"", name, "\"></script>" });
        defer testing.allocator.free(html);
        try testing.expectError(error.InvalidModuleName, build(testing.allocator, html));
    }
    // A built page is not built again.
    const built = try build(testing.allocator, tag);
    defer testing.allocator.free(built);
    try testing.expectError(error.NoPageTag, build(testing.allocator, built));
}

test "P76-04: the page script can sit in a page" {
    // An inlined script ends at the first closing tag it holds, wherever that is.
    try testing.expect(std.ascii.findIgnoreCase(SCRIPT, "</script") == null);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, SCRIPT, MODULE));
}
