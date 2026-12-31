const std = @import("std");
const host = @import("host");
const bz = @import("basicz");
const Snapshot = @import("project.zig").Snapshot;

const most = 32;
pub const pause = 30_000;
pub const Found = struct { slot: usize, held: host.Held, name: []const u8, path: ?[]const u8 };

const Job = struct {
    k: *Keeper,
    arena: std.heap.ArenaAllocator,
    what: Snapshot,
    label: []const u8,
    mark: u64,
    good: bool = false,
    done: std.atomic.Value(bool) = .init(false),

    fn run(p: *anyopaque) void {
        const j: *Job = @ptrCast(@alignCast(p));
        j.good = j.write() catch false;
        j.done.store(true, .release);
    }
    fn write(j: *Job) !bool {
        const a = j.arena.allocator();
        const text = try j.what.save(j.k.a);
        defer j.k.a.free(text);
        const slot = j.k.own.?.slot;
        return host.replace(try j.k.file(a, slot, "txt"), j.label) and host.replace(try j.k.file(a, slot, "cadz"), text);
    }
};

pub const Keeper = struct {
    a: std.mem.Allocator,
    sys: bz.system.System,
    folder: []u8,
    own: ?struct { slot: usize, held: host.Held } = null,
    found: std.ArrayListUnmanaged(Found) = .empty,
    job: ?*Job = null,
    kept: ?u64 = null,
    seen: ?u64 = null,
    since: u64 = 0,
    failed: bool = false,

    pub fn init(a: std.mem.Allocator, sys: bz.system.System, folder: []const u8) !Keeper {
        var k: Keeper = .{ .a = a, .sys = sys, .folder = try a.dupe(u8, folder) };
        for (1..most + 1) |n| {
            const name = try k.file(a, n, "cadz");
            defer a.free(name);
            const left = sys.kind(sys.ctx, name) == .file;
            if (!left and k.own != null) continue;
            const lock = try k.file(a, n, "lock");
            defer a.free(lock);
            const held = host.hold(lock) orelse continue;
            if (left) try k.note(n, held) else k.own = .{ .slot = n, .held = held };
        }
        return k;
    }
    fn note(k: *Keeper, n: usize, held: host.Held) !void {
        const label = try k.file(k.a, n, "txt");
        defer k.a.free(label);
        const text = k.sys.read(k.sys.ctx, k.a, label) orelse try k.a.dupe(u8, "Untitled\n");
        const end = std.mem.indexOfScalar(u8, text, '\n') orelse text.len;
        const path = if (end + 1 < text.len) text[end + 1 ..] else null;
        try k.found.append(k.a, .{ .slot = n, .held = held, .name = text[0..end], .path = path });
    }
    pub fn deinit(k: *Keeper) void {
        k.wait();
        if (k.own) |o| host.letGo(o.held);
        for (k.found.items) |f| host.letGo(f.held);
        k.found.deinit(k.a);
        k.a.free(k.folder);
    }
    pub fn file(k: *const Keeper, a: std.mem.Allocator, n: usize, ending: []const u8) ![]u8 {
        const slash: []const u8 = if (std.mem.indexOfScalar(u8, k.folder, '\\') != null) "\\" else "/";
        return std.fmt.allocPrint(a, "{s}{s}unsaved-{d}.{s}", .{ k.folder, slash, n, ending });
    }
    fn erase(k: *Keeper, n: usize) void {
        for ([_][]const u8{ "cadz", "txt" }) |e| {
            const name = k.file(k.a, n, e) catch return;
            defer k.a.free(name);
            if (k.sys.kind(k.sys.ctx, name) == .file) _ = k.sys.change(k.sys.ctx, .delete, name, "");
        }
    }

    pub fn wait(k: *Keeper) void {
        const j = k.job orelse return;
        while (!j.done.load(.acquire)) k.sys.sleep(k.sys.ctx, 1);
        k.reap();
    }
    fn reap(k: *Keeper) void {
        const j = k.job.?;
        k.job = null;
        k.failed = !j.good;
        if (j.good) k.kept = j.mark;
        j.arena.deinit();
        k.a.destroy(j);
    }
    pub fn forget(k: *Keeper) void {
        k.wait();
        k.kept = null;
        k.seen = null;
        if (k.own) |o| k.erase(o.slot);
    }
    pub fn drop(k: *Keeper) void {
        const f = k.found.orderedRemove(0);
        k.erase(f.slot);
        host.letGo(f.held);
    }
    pub fn adopt(k: *Keeper, mark: u64) void {
        k.forget();
        if (k.own) |o| host.letGo(o.held);
        const f = k.found.orderedRemove(0);
        k.own = .{ .slot = f.slot, .held = f.held };
        k.kept = mark;
    }
    pub fn due(k: *Keeper, mark: u64, now: u64) bool {
        if (k.job) |j| {
            if (!j.done.load(.acquire)) return false;
            k.reap();
        }
        if (k.own == null or k.kept == mark) return false;
        if (k.seen == null) {
            k.seen = mark;
            k.since = now;
        }
        return now -% k.since >= pause;
    }
    pub fn keep(k: *Keeper, arena: std.heap.ArenaAllocator, what: Snapshot, label: []const u8, mark: u64) !void {
        const j = try k.a.create(Job);
        j.* = .{ .k = k, .arena = arena, .what = what, .label = label, .mark = mark };
        k.job = j;
        k.seen = null;
        if (!host.spawn(Job.run, j)) Job.run(j);
    }
};
