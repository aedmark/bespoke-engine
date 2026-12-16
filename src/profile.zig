//! The profile: a game's kept facts outside any run (P74-09, D-360). A kept relation's facts
//! survive every rollback in memory (`World.restore_state`); the profile carries them between
//! sessions, in `saves/<key>.profile` on the desktop, `--profile <file>` headless, and browser
//! storage under `bespoke.profile.<key>`.
//!
//! The bytes are untrusted: a player can edit the file, and a page's storage is theirs. Every
//! length is checked against the caps before it is read, and the trailing checksum covers
//! everything before it. A fact the running program does not keep (another build's relation,
//! or one whose type changed) is an unknown entry: it is kept byte for byte and written back,
//! so a newer build's facts outlive a run of an older one. The developer HUD counts them.
//!
//! Layout, little-endian:
//!   "BSPF" u16 version  str key  u32 count  entry*count  u32 crc32(everything before)
//!   entry: str subject  str relation  u8 rel_type  u8 object_kind  (str object | u32 value)  u64 ttl
//!   str: u16 length, then the bytes
const std = @import("std");
const world_mod = @import("world.zig");
const World = world_mod.World;
const parser_mod = @import("compiler/parser.zig");

pub const MAGIC = "BSPF".*;
pub const VERSION: u16 = 1;
/// A profile larger than this is refused on load and not written (D-360).
pub const MAX_BYTES: usize = 64 * 1024;
pub const MAX_ENTRIES: u32 = 4096;
/// The longest subject, relation, or object name an entry may carry.
pub const MAX_NAME: usize = 255;
pub const MAX_KEY = parser_mod.MAX_PROFILE_KEY;

pub const Error = error{ InvalidProfile, UnsupportedProfileVersion, ProfileKeyMismatch, ProfileTooLarge };

/// Whether `key` is a key the compiler accepts: 1 to 32 letters, digits, `-`, or `_`, so it
/// names a file inside the saves folder and nothing else.
pub fn valid_key(key: []const u8) bool {
    if (key.len == 0 or key.len > parser_mod.MAX_PROFILE_KEY) return false;
    for (key) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_')) return false;
    return true;
}

fn valid_name(name: []const u8) bool {
    if (name.len == 0 or name.len > MAX_NAME) return false;
    for (name) |c| if (c < 0x20 or c == 0x7f) return false;
    return true;
}

/// Writes the profile's bytes where the host keeps them. Errors are the host's to report; the
/// profile stays in memory and tries again at the next change.
pub const Sink = struct {
    context: *anyopaque,
    write: *const fn (context: *anyopaque, bytes: []const u8) anyerror!void,
};

pub const Profile = struct {
    allocator: std.mem.Allocator,
    key_buf: [parser_mod.MAX_PROFILE_KEY]u8 = undefined,
    key_len: u8 = 0,
    /// The profile as last read or written: what the host holds.
    bytes: std.ArrayListUnmanaged(u8) = .empty,
    /// Entries this program does not keep, each byte for byte, written back after the known ones.
    unknown: std.ArrayListUnmanaged(u8) = .empty,
    unknown_count: u32 = 0,
    /// A digest of the kept facts at the last read or write; a tick end that finds another
    /// writes the profile. Order-independent, so a restore that lays the same facts in another
    /// order writes nothing.
    digest: u64 = 0,
    /// Set by a write, cleared when the browser page reads it.
    changed: bool = false,
    /// Set when the kept facts outgrow the caps: they stay in memory and are not written.
    over_cap: bool = false,
    /// Set when a stored profile could not be read: nothing is written, so a damaged or newer
    /// profile is never replaced by this session's.
    read_only: bool = false,
    sink: ?Sink = null,
    /// The host's real world. A branch world's kept writes reach it only through `keep`
    /// lines (D-235), so the profile never reads a branch.
    world: ?*World = null,
    /// Set when the sink failed; the next change tries again.
    write_failed: bool = false,

    pub fn init(allocator: std.mem.Allocator) Profile {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Profile) void {
        self.bytes.deinit(self.allocator);
        self.unknown.deinit(self.allocator);
    }

    pub fn key(self: *const Profile) []const u8 {
        return self.key_buf[0..self.key_len];
    }

    /// Forgets what was held and starts an empty profile under `new_key`.
    pub fn reset(self: *Profile, new_key: []const u8) void {
        std.debug.assert(valid_key(new_key));
        @memcpy(self.key_buf[0..new_key.len], new_key);
        self.key_len = @intCast(new_key.len);
        self.bytes.clearRetainingCapacity();
        self.unknown.clearRetainingCapacity();
        self.unknown_count = 0;
        self.digest = 0;
        self.changed = false;
        self.over_cap = false;
        self.read_only = false;
    }

    /// Checks `data` as a profile for `expected_key` without touching any state.
    pub fn verify(data: []const u8, expected_key: []const u8) Error!void {
        if (data.len > MAX_BYTES) return error.ProfileTooLarge;
        if (data.len < MAGIC.len + 2 + 2 + 4 + 4) return error.InvalidProfile;
        if (!std.mem.eql(u8, data[0..4], &MAGIC)) return error.InvalidProfile;
        const version = std.mem.readInt(u16, data[4..6], .little);
        if (version > VERSION) return error.UnsupportedProfileVersion;
        if (version == 0) return error.InvalidProfile;
        const body = data[0 .. data.len - 4];
        if (std.hash.Crc32.hash(body) != std.mem.readInt(u32, data[data.len - 4 ..][0..4], .little)) return error.InvalidProfile;
        var stream: std.Io.Reader = .fixed(body[6..]);
        const found = read_str(&stream, parser_mod.MAX_PROFILE_KEY) catch return error.InvalidProfile;
        if (!valid_key(found)) return error.InvalidProfile;
        if (!std.mem.eql(u8, found, expected_key)) return error.ProfileKeyMismatch;
        const count = stream.takeInt(u32, .little) catch return error.InvalidProfile;
        if (count > MAX_ENTRIES) return error.ProfileTooLarge;
        for (0..count) |_| _ = read_entry(&stream) catch return error.InvalidProfile;
        if (stream.seek != body.len - 6) return error.InvalidProfile;
    }

    /// Reads `data` as the profile for `profile_key` and lays its kept facts into `world`,
    /// replacing the kept facts there. Nothing changes when `data` is refused. An empty `data`
    /// is a profile with no facts.
    pub fn load(self: *Profile, world: *World, key_in: []const u8, data: []const u8) !void {
        var key_copy: [MAX_KEY]u8 = undefined;
        if (key_in.len > MAX_KEY) return error.InvalidProfile;
        const profile_key = key_copy[0..key_in.len];
        @memcpy(profile_key, key_in);
        if (data.len > 0) try verify(data, profile_key);
        self.reset(profile_key);
        if (data.len == 0) {
            self.digest = kept_digest(world);
            return;
        }
        var kept: std.ArrayListUnmanaged(World.KeptFact) = .empty;
        defer kept.deinit(self.allocator);
        var stream: std.Io.Reader = .fixed(data[6 .. data.len - 4]);
        _ = try read_str(&stream, parser_mod.MAX_PROFILE_KEY);
        const count = try stream.takeInt(u32, .little);
        for (0..count) |_| {
            const start = stream.seek;
            const entry = try read_entry(&stream);
            if (keeps(world, entry)) {
                try kept.append(self.allocator, entry);
            } else {
                try self.unknown.appendSlice(self.allocator, stream.buffer[start..stream.seek]);
                self.unknown_count += 1;
            }
        }
        try world.reapply_kept(kept.items);
        try self.bytes.appendSlice(self.allocator, data);
        self.digest = kept_digest(world);
    }

    /// Lays the held profile into `world` again: a new world for the same game (the Studio's
    /// play window loads a fresh build) takes the kept facts this session holds.
    pub fn reload(self: *Profile, world: *World) !void {
        const held = try self.allocator.dupe(u8, self.bytes.items);
        defer self.allocator.free(held);
        try self.load(world, self.key(), held);
    }

    /// Called at each tick's end (`host.tick`): when the kept facts changed since the last read
    /// or write, encodes the profile and hands it to the sink. Returns whether it wrote.
    pub fn flush(self: *Profile) !bool {
        const world = self.world orelse return false;
        if (self.key_len == 0 or self.read_only) return false;
        const digest = kept_digest(world);
        if (digest == self.digest) return false;
        self.digest = digest;
        var out: std.ArrayListUnmanaged(u8) = .empty;
        defer out.deinit(self.allocator);
        encode(self, world, &out) catch |err| switch (err) {
            error.ProfileTooLarge => {
                self.over_cap = true;
                return false;
            },
            else => return err,
        };
        self.over_cap = false;
        self.bytes.clearRetainingCapacity();
        try self.bytes.appendSlice(self.allocator, out.items);
        self.changed = true;
        if (self.sink) |sink| sink.write(sink.context, self.bytes.items) catch {
            self.write_failed = true;
            // Forget the digest, so the next tick tries again.
            self.digest = 0;
            return false;
        };
        self.write_failed = false;
        return true;
    }
};

/// Whether `world` keeps `entry`'s relation with the same type, so the entry can be laid in.
fn keeps(world: *const World, entry: World.KeptFact) bool {
    if (!world.is_kept_name(entry.relation)) return false;
    const relation = world.lookup_relation(entry.relation) orelse return false;
    const meta = world.get_relation_meta(relation) orelse return false;
    return meta.rel_type == entry.rel_type and meta.object_kind == entry.object_kind;
}

fn encode(self: *const Profile, world: *const World, out: *std.ArrayListUnmanaged(u8)) !void {
    const gpa = self.allocator;
    var kept = try world.capture_kept(gpa);
    defer kept.deinit(gpa);
    const count = kept.items.len + self.unknown_count;
    if (count > MAX_ENTRIES) return error.ProfileTooLarge;
    var aw: std.Io.Writer.Allocating = .init(gpa);
    defer aw.deinit();
    const w = &aw.writer;
    try w.writeAll(&MAGIC);
    try w.writeInt(u16, VERSION, .little);
    try write_str(w, self.key());
    try w.writeInt(u32, @intCast(count), .little);
    for (kept.items) |fact| {
        // A name too long or with a control character cannot be read back, so it is not kept
        // between sessions; it still lives in memory.
        if (!valid_name(fact.subject) or !valid_name(fact.relation)) return error.ProfileTooLarge;
        try write_str(w, fact.subject);
        try write_str(w, fact.relation);
        try w.writeByte(@intFromEnum(fact.rel_type));
        try w.writeByte(@intCast(@intFromEnum(fact.object_kind)));
        if (fact.object_kind == .entity) {
            const name = fact.object_name orelse return error.InvalidProfile;
            if (!valid_name(name)) return error.ProfileTooLarge;
            try write_str(w, name);
        } else try w.writeInt(u32, fact.value, .little);
        try w.writeInt(u64, fact.ttl, .little);
    }
    try w.writeAll(self.unknown.items);
    const body = aw.written();
    if (body.len + 4 > MAX_BYTES) return error.ProfileTooLarge;
    try out.appendSlice(gpa, body);
    var crc: [4]u8 = undefined;
    std.mem.writeInt(u32, &crc, std.hash.Crc32.hash(body), .little);
    try out.appendSlice(gpa, &crc);
}

/// An order-independent digest of the kept facts by id, so a check each tick allocates nothing.
fn kept_digest(world: *const World) u64 {
    if (world.kept_relations.items.len == 0) return 0;
    var relations: [64]world_mod.RelationKind = undefined;
    var n: usize = 0;
    for (world.kept_relations.items) |name| {
        if (n == relations.len) break;
        if (world.lookup_relation(name)) |r| {
            relations[n] = r;
            n += 1;
        }
    }
    var sum: u64 = 0;
    var count: u64 = 0;
    const slice = world.facts.slice();
    for (0..world.facts.len) |i| {
        const relation = slice.items(.relation)[i];
        if (std.mem.indexOfScalar(world_mod.RelationKind, relations[0..n], relation) == null) continue;
        const expires = slice.items(.expires_at_tick)[i];
        if (expires != 0 and expires <= world.current_tick) continue;
        var h = std.hash.Wyhash.init(0x5eed);
        h.update(std.mem.asBytes(&slice.items(.subject)[i]));
        h.update(std.mem.asBytes(&relation));
        h.update(std.mem.asBytes(&slice.items(.object_or_value)[i]));
        h.update(std.mem.asBytes(&expires));
        sum +%= h.final();
        count += 1;
    }
    return sum ^ (count *% 0x9e37_79b9_7f4a_7c15) ^ 1;
}

fn read_str(stream: *std.Io.Reader, max: usize) ![]const u8 {
    const len = try stream.takeInt(u16, .little);
    if (len > max) return error.InvalidProfile;
    return try stream.take(len);
}

fn write_str(w: *std.Io.Writer, s: []const u8) !void {
    try w.writeInt(u16, @intCast(s.len), .little);
    try w.writeAll(s);
}

fn read_entry(stream: *std.Io.Reader) !World.KeptFact {
    const subject = try read_str(stream, MAX_NAME);
    const relation = try read_str(stream, MAX_NAME);
    if (!valid_name(subject) or !valid_name(relation)) return error.InvalidProfile;
    const rel_type = std.enums.fromInt(world_mod.RelationType, try stream.takeByte()) orelse return error.InvalidProfile;
    const object_kind = std.enums.fromInt(world_mod.ObjectKind, try stream.takeByte()) orelse return error.InvalidProfile;
    var object_name: ?[]const u8 = null;
    var value: u32 = 0;
    if (object_kind == .entity) {
        const name = try read_str(stream, MAX_NAME);
        if (!valid_name(name)) return error.InvalidProfile;
        object_name = name;
    } else value = try stream.takeInt(u32, .little);
    const ttl = try stream.takeInt(u64, .little);
    return .{ .subject = subject, .relation = relation, .rel_type = rel_type, .object_kind = object_kind, .object_name = object_name, .value = value, .ttl = ttl };
}

/// The native store: `path` replaced atomically, with the last good profile kept as `.bak`
/// (as save slots do, P17-02). `load` falls back to the backup when the file is damaged.
pub const FileStore = struct {
    io: std.Io,
    path_buf: [std.fs.max_path_bytes]u8 = undefined,
    path_len: usize = 0,

    pub fn init(io: std.Io, file_path: []const u8) !FileStore {
        var store = FileStore{ .io = io };
        if (file_path.len + 8 > store.path_buf.len) return error.NameTooLong;
        @memcpy(store.path_buf[0..file_path.len], file_path);
        store.path_len = file_path.len;
        return store;
    }

    /// `saves/<key>.profile` under `dir`.
    pub fn for_key(io: std.Io, dir: []const u8, profile_key: []const u8) !FileStore {
        std.debug.assert(valid_key(profile_key));
        var buf: [std.fs.max_path_bytes]u8 = undefined;
        return init(io, try std.fmt.bufPrint(&buf, "{s}/{s}.profile", .{ dir, profile_key }));
    }

    pub fn path(self: *const FileStore) []const u8 {
        return self.path_buf[0..self.path_len];
    }

    fn sibling(self: *const FileStore, buf: []u8, suffix: []const u8) ![]const u8 {
        return std.fmt.bufPrint(buf, "{s}{s}", .{ self.path(), suffix });
    }

    pub const Loaded = enum { fresh, file, backup, refused };

    /// Reads the profile into `profile` and `world`. A missing file is a fresh profile. A file
    /// that cannot be read falls back to its backup; when neither reads, the profile is read
    /// only for the session, so the stored one is never overwritten.
    pub fn load(self: *FileStore, allocator: std.mem.Allocator, profile: *Profile, world: *World, profile_key: []const u8) !Loaded {
        var bak_buf: [std.fs.max_path_bytes]u8 = undefined;
        const bak = try self.sibling(&bak_buf, ".bak");
        var any_file = false;
        for ([_][]const u8{ self.path(), bak }, [_]Loaded{ .file, .backup }) |candidate, outcome| {
            const data = std.Io.Dir.cwd().readFileAlloc(self.io, candidate, allocator, .limited(MAX_BYTES + 1)) catch |err| switch (err) {
                error.FileNotFound => continue,
                error.StreamTooLong => {
                    any_file = true;
                    continue;
                },
                else => return err,
            };
            defer allocator.free(data);
            any_file = true;
            profile.load(world, profile_key, data) catch |err| switch (err) {
                error.InvalidProfile, error.UnsupportedProfileVersion, error.ProfileKeyMismatch, error.ProfileTooLarge, error.EndOfStream => continue,
                else => return err,
            };
            return outcome;
        }
        try profile.load(world, profile_key, "");
        if (any_file) {
            profile.read_only = true;
            return .refused;
        }
        return .fresh;
    }

    pub fn sink(self: *FileStore) Sink {
        return .{ .context = self, .write = write_sink };
    }

    fn write_sink(context: *anyopaque, bytes: []const u8) anyerror!void {
        const self: *FileStore = @ptrCast(@alignCast(context));
        try self.write(bytes);
    }

    /// Writes `bytes` to a temporary file, keeps the current profile as `.bak` when it reads,
    /// then renames the temporary file over the profile.
    pub fn write(self: *FileStore, bytes: []const u8) !void {
        const cwd = std.Io.Dir.cwd();
        if (std.fs.path.dirname(self.path())) |dir| try cwd.createDirPath(self.io, dir);
        var tmp_buf: [std.fs.max_path_bytes]u8 = undefined;
        var bak_buf: [std.fs.max_path_bytes]u8 = undefined;
        const tmp = try self.sibling(&tmp_buf, ".tmp");
        const bak = try self.sibling(&bak_buf, ".bak");
        {
            const file = try cwd.createFile(self.io, tmp, .{ .truncate = true });
            defer file.close(self.io);
            var buf: [4096]u8 = undefined;
            var fw = file.writer(self.io, &buf);
            try fw.interface.writeAll(bytes);
            try fw.interface.flush();
        }
        errdefer cwd.deleteFile(self.io, tmp) catch {};
        if (self.current_reads()) cwd.copyFile(self.path(), cwd, bak, self.io, .{}) catch {};
        try cwd.rename(tmp, cwd, self.path(), self.io);
    }

    fn current_reads(self: *FileStore) bool {
        var buf: [MAX_BYTES + 1]u8 = undefined;
        const data = std.Io.Dir.cwd().readFile(self.io, self.path(), &buf) catch return false;
        if (data.len > MAX_BYTES or data.len < 6) return false;
        // The key is the file's own: a backup is only of a profile that verifies.
        var stream: std.Io.Reader = .fixed(data[6..]);
        const found = read_str(&stream, parser_mod.MAX_PROFILE_KEY) catch return false;
        Profile.verify(data, found) catch return false;
        return true;
    }
};

// ------------------------------------------------------------------------------------- tests

const testing = std.testing;

fn test_world(kept_names: []const []const u8) !World {
    var world = try World.init(testing.allocator, 256 * 1024);
    errdefer world.deinit();
    _ = try world.intern_entity("Hero");
    _ = try world.intern_entity("Slot1");
    const unlocked = try world.intern_relation_kind("Unlocked", .set, .entity);
    const runs = try world.intern_relation_kind("Runs", .property, .number);
    _ = try world.intern_relation_kind("Gold", .property, .number);
    for (kept_names) |name| {
        if (std.mem.eql(u8, name, "Unlocked")) try world.keep_relation(unlocked);
        if (std.mem.eql(u8, name, "Runs")) try world.keep_relation(runs);
    }
    return world;
}

test "P74-09: a profile writes kept facts by name, reads them back, and writes only on a change" {
    var world = try test_world(&.{ "Unlocked", "Runs" });
    defer world.deinit();
    var profile = Profile.init(testing.allocator);
    defer profile.deinit();
    try profile.load(&world, "trs", "");
    profile.world = &world;
    try testing.expect(!try profile.flush());

    const hero = world.lookup_entity("Hero").?;
    const typed = try world.intern_entity("Zed");
    try world.remember(hero, world.lookup_relation("Unlocked").?, typed.to_int(), 0);
    try world.remember(hero, world.lookup_relation("Runs").?, 3, 0);
    try world.remember(hero, world.lookup_relation("Gold").?, 9, 0);
    try testing.expect(try profile.flush());
    try testing.expect(profile.changed);
    // Nothing kept changed: no write. An ordinary fact is not the profile's.
    try world.remember(hero, world.lookup_relation("Gold").?, 4, 0);
    try testing.expect(!try profile.flush());
    try Profile.verify(profile.bytes.items, "trs");
    try testing.expectError(error.ProfileKeyMismatch, Profile.verify(profile.bytes.items, "other"));

    // Another session: a fresh world takes the kept facts, re-binding the typed name.
    var next = try test_world(&.{ "Unlocked", "Runs" });
    defer next.deinit();
    var again = Profile.init(testing.allocator);
    defer again.deinit();
    try again.load(&next, "trs", profile.bytes.items);
    const h = next.lookup_entity("Hero").?;
    try testing.expect(next.has_fact(h, next.lookup_relation("Unlocked").?, next.lookup_entity("Zed").?.to_int()));
    try testing.expectEqual(@as(?u32, 3), next.get_property(h, next.lookup_relation("Runs").?));
    try testing.expect(next.get_property(h, next.lookup_relation("Gold").?) == null);
    try testing.expectEqual(@as(u32, 0), again.unknown_count);
    again.world = &next;
    try testing.expect(!try again.flush());
}

test "P74-09: entries this build does not keep are kept unread and written back" {
    var world = try test_world(&.{ "Unlocked", "Runs" });
    defer world.deinit();
    var profile = Profile.init(testing.allocator);
    defer profile.deinit();
    try profile.load(&world, "trs", "");
    profile.world = &world;
    const hero = world.lookup_entity("Hero").?;
    try world.remember(hero, world.lookup_relation("Unlocked").?, world.lookup_entity("Slot1").?.to_int(), 0);
    try world.remember(hero, world.lookup_relation("Runs").?, 2, 0);
    _ = try profile.flush();

    // An older build keeps only Unlocked: Runs is unknown to it.
    var older = try test_world(&.{"Unlocked"});
    defer older.deinit();
    var old_profile = Profile.init(testing.allocator);
    defer old_profile.deinit();
    try old_profile.load(&older, "trs", profile.bytes.items);
    try testing.expectEqual(@as(u32, 1), old_profile.unknown_count);
    const oh = older.lookup_entity("Hero").?;
    try testing.expect(older.get_property(oh, older.lookup_relation("Runs").?) == null);
    old_profile.world = &older;
    try older.remember(oh, older.lookup_relation("Unlocked").?, (try older.intern_entity("Slot2")).to_int(), 0);
    try testing.expect(try old_profile.flush());

    // The newer build reads the older build's write with its Runs intact.
    var newer = try test_world(&.{ "Unlocked", "Runs" });
    defer newer.deinit();
    var new_profile = Profile.init(testing.allocator);
    defer new_profile.deinit();
    try new_profile.load(&newer, "trs", old_profile.bytes.items);
    const nh = newer.lookup_entity("Hero").?;
    try testing.expectEqual(@as(?u32, 2), newer.get_property(nh, newer.lookup_relation("Runs").?));
    try testing.expect(newer.has_fact(nh, newer.lookup_relation("Unlocked").?, newer.lookup_entity("Slot2").?.to_int()));
    try testing.expectEqual(@as(u32, 0), new_profile.unknown_count);
}

test "P74-09: a profile from outside is checked before anything changes" {
    var world = try test_world(&.{"Unlocked"});
    defer world.deinit();
    var profile = Profile.init(testing.allocator);
    defer profile.deinit();
    try profile.load(&world, "trs", "");
    profile.world = &world;
    const hero = world.lookup_entity("Hero").?;
    try world.remember(hero, world.lookup_relation("Unlocked").?, world.lookup_entity("Slot1").?.to_int(), 0);
    _ = try profile.flush();
    const good = try testing.allocator.dupe(u8, profile.bytes.items);
    defer testing.allocator.free(good);

    var bad = try testing.allocator.dupe(u8, good);
    defer testing.allocator.free(bad);
    bad[bad.len - 6] ^= 1; // a flipped byte fails the checksum
    try testing.expectError(error.InvalidProfile, Profile.verify(bad, "trs"));
    @memcpy(bad, good);
    std.mem.writeInt(u16, bad[4..6], VERSION + 1, .little);
    try testing.expectError(error.UnsupportedProfileVersion, Profile.verify(bad, "trs"));
    // A count past the cap, resealed so only the cap refuses it.
    @memcpy(bad, good);
    std.mem.writeInt(u32, bad[11..15], MAX_ENTRIES + 1, .little);
    std.mem.writeInt(u32, bad[bad.len - 4 ..][0..4], std.hash.Crc32.hash(bad[0 .. bad.len - 4]), .little);
    try testing.expectError(error.ProfileTooLarge, Profile.verify(bad, "trs"));
    // A name with a control character.
    @memcpy(bad, good);
    bad[17] = 0x01;
    std.mem.writeInt(u32, bad[bad.len - 4 ..][0..4], std.hash.Crc32.hash(bad[0 .. bad.len - 4]), .little);
    try testing.expectError(error.InvalidProfile, Profile.verify(bad, "trs"));
    const big = try testing.allocator.alloc(u8, MAX_BYTES + 1);
    defer testing.allocator.free(big);
    try testing.expectError(error.ProfileTooLarge, Profile.verify(big, "trs"));

    // A refused profile leaves the world's kept facts alone.
    var other = try test_world(&.{"Unlocked"});
    defer other.deinit();
    var p2 = Profile.init(testing.allocator);
    defer p2.deinit();
    try testing.expectError(error.InvalidProfile, p2.load(&other, "trs", good[0 .. good.len - 1]));
    try testing.expect(other.fact_count() == 0);
}

test "P74-09: kept facts over the caps stay in memory and are not written" {
    var world = try World.init(testing.allocator, 4 * 1024 * 1024);
    defer world.deinit();
    const hero = try world.intern_entity("Hero");
    const seen = try world.intern_relation_kind("Seen", .set, .entity);
    try world.keep_relation(seen);
    var profile = Profile.init(testing.allocator);
    defer profile.deinit();
    try profile.load(&world, "trs", "");
    profile.world = &world;
    var name_buf: [16]u8 = undefined;
    for (0..MAX_ENTRIES + 1) |i| {
        const name = try std.fmt.bufPrint(&name_buf, "Thing{d}", .{i});
        try world.remember(hero, seen, (try world.intern_entity(name)).to_int(), 0);
    }
    try testing.expect(!try profile.flush());
    try testing.expect(profile.over_cap);
    try testing.expectEqual(@as(usize, 0), profile.bytes.items.len);
}

test "P74-09: the file store keeps a backup, reads it when the profile is damaged, and never overwrites one it cannot read" {
    var tmp = testing.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realPathFileAlloc(testing.io, ".", testing.allocator);
    defer testing.allocator.free(dir);
    var store = try FileStore.for_key(testing.io, dir, "trs");

    var world = try test_world(&.{"Runs"});
    defer world.deinit();
    var profile = Profile.init(testing.allocator);
    defer profile.deinit();
    try testing.expectEqual(FileStore.Loaded.fresh, try store.load(testing.allocator, &profile, &world, "trs"));
    profile.world = &world;
    profile.sink = store.sink();
    const hero = world.lookup_entity("Hero").?;
    const runs = world.lookup_relation("Runs").?;
    try world.remember(hero, runs, 1, 0);
    try testing.expect(try profile.flush());
    try world.remember(hero, runs, 2, 0);
    try testing.expect(try profile.flush());

    // The profile holds 2 and its backup 1; damage the profile and the backup is read.
    var bak_buf: [std.fs.max_path_bytes]u8 = undefined;
    const bak = try std.fmt.bufPrint(&bak_buf, "{s}.bak", .{store.path()});
    var next = try test_world(&.{"Runs"});
    defer next.deinit();
    var p2 = Profile.init(testing.allocator);
    defer p2.deinit();
    try testing.expectEqual(FileStore.Loaded.file, try store.load(testing.allocator, &p2, &next, "trs"));
    try testing.expectEqual(@as(?u32, 2), next.get_property(next.lookup_entity("Hero").?, next.lookup_relation("Runs").?));
    try std.Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = store.path(), .data = "BSPF damaged" });
    var p3 = Profile.init(testing.allocator);
    defer p3.deinit();
    try testing.expectEqual(FileStore.Loaded.backup, try store.load(testing.allocator, &p3, &next, "trs"));
    try testing.expectEqual(@as(?u32, 1), next.get_property(next.lookup_entity("Hero").?, next.lookup_relation("Runs").?));

    // Neither reads: the session's profile is read only, and the files stay as they are.
    try std.Io.Dir.cwd().writeFile(testing.io, .{ .sub_path = bak, .data = "BSPF damaged too" });
    var p4 = Profile.init(testing.allocator);
    defer p4.deinit();
    try testing.expectEqual(FileStore.Loaded.refused, try store.load(testing.allocator, &p4, &next, "trs"));
    p4.world = &next;
    p4.sink = store.sink();
    try next.remember(next.lookup_entity("Hero").?, next.lookup_relation("Runs").?, 7, 0);
    try testing.expect(!try p4.flush());
    var buf: [64]u8 = undefined;
    try testing.expectEqualStrings("BSPF damaged", try std.Io.Dir.cwd().readFile(testing.io, store.path(), &buf));
}
