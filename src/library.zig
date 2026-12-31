const std = @import("std");
const k = @import("kernel.zig");
const meshes = @import("meshes.zig");
const gpa = @import("mem.zig").gpa;

const Entry = struct { data: []const u8, sum: u64, tree: ?k.Tree = null };
var all: std.ArrayListUnmanaged(*Entry) = .empty;
var lock: @import("mem.zig").Lock = .{};

pub fn keep(data: []const u8) ![]const u8 {
    lock.lock();
    defer lock.unlock();
    for (all.items) |e| if (e.data.ptr == data.ptr and e.data.len == data.len) return e.data;
    const sum = std.hash.Wyhash.hash(0, data);
    for (all.items) |e| if (e.sum == sum and std.mem.eql(u8, e.data, data)) return e.data;
    const e = try gpa.create(Entry);
    errdefer gpa.destroy(e);
    e.* = .{ .data = try gpa.dupe(u8, data), .sum = sum };
    errdefer gpa.free(e.data);
    try all.append(gpa, e);
    return e.data;
}
pub fn tree(data: []const u8) !k.Tree {
    lock.lock();
    defer lock.unlock();
    for (all.items) |e| if (e.data.ptr == data.ptr and e.data.len == data.len) {
        if (e.tree == null) e.tree = if (meshes.holds(data)) try meshes.tree(gpa, data) else try k.Tree.read(data);
        return e.tree.?;
    };
    return error.NoFile;
}
pub fn rest() void {
    lock.lock();
    defer lock.unlock();
    for (all.items) |e| {
        if (e.tree) |t| t.free();
        e.tree = null;
    }
}
pub fn sweep(live: []const []const u8) void {
    lock.lock();
    defer lock.unlock();
    var i: usize = 0;
    next: while (i < all.items.len) {
        const e = all.items[i];
        for (live) |d| if (d.ptr == e.data.ptr) {
            i += 1;
            continue :next;
        };
        if (e.tree) |t| t.free();
        gpa.free(e.data);
        gpa.destroy(e);
        _ = all.swapRemove(i);
    }
}
