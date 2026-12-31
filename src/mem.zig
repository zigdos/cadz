const std = @import("std");
const builtin = @import("builtin");

extern fn malloc(n: usize) ?*anyopaque;
extern fn free(p: ?*anyopaque) void;

pub const gpa: std.mem.Allocator = if (builtin.os.tag != .freestanding) std.heap.c_allocator else .{ .ptr = undefined, .vtable = &.{ .alloc = alloc, .resize = resize, .remap = remap, .free = release } };

pub const Lock = struct {
    held: std.atomic.Value(bool) = .init(false),

    pub fn lock(l: *Lock) void {
        while (l.held.swap(true, .acquire)) std.atomic.spinLoopHint();
    }
    pub fn unlock(l: *Lock) void {
        l.held.store(false, .release);
    }
};
pub const Arena = struct {
    inner: std.heap.ArenaAllocator,
    lock: Lock = .{},

    pub fn allocator(q: *Arena) std.mem.Allocator {
        return .{ .ptr = q, .vtable = &.{ .alloc = take, .resize = grow, .remap = shift, .free = give } };
    }
    fn take(p: *anyopaque, len: usize, al: std.mem.Alignment, from: usize) ?[*]u8 {
        const q: *Arena = @ptrCast(@alignCast(p));
        q.lock.lock();
        defer q.lock.unlock();
        return q.inner.allocator().rawAlloc(len, al, from);
    }
    fn grow(p: *anyopaque, m: []u8, al: std.mem.Alignment, n: usize, from: usize) bool {
        const q: *Arena = @ptrCast(@alignCast(p));
        q.lock.lock();
        defer q.lock.unlock();
        return q.inner.allocator().rawResize(m, al, n, from);
    }
    fn shift(p: *anyopaque, m: []u8, al: std.mem.Alignment, n: usize, from: usize) ?[*]u8 {
        const q: *Arena = @ptrCast(@alignCast(p));
        q.lock.lock();
        defer q.lock.unlock();
        return q.inner.allocator().rawRemap(m, al, n, from);
    }
    fn give(p: *anyopaque, m: []u8, al: std.mem.Alignment, from: usize) void {
        const q: *Arena = @ptrCast(@alignCast(p));
        q.lock.lock();
        defer q.lock.unlock();
        q.inner.allocator().rawFree(m, al, from);
    }
};

fn alloc(_: *anyopaque, len: usize, al: std.mem.Alignment, _: usize) ?[*]u8 {
    const a = @max(al.toByteUnits(), 16);
    const raw = @intFromPtr(malloc(len + a + 16) orelse return null);
    const p = std.mem.alignForward(usize, raw + 16, a);
    @as(*usize, @ptrFromInt(p - @sizeOf(usize))).* = raw;
    return @ptrFromInt(p);
}
fn resize(_: *anyopaque, m: []u8, _: std.mem.Alignment, n: usize, _: usize) bool {
    return n <= m.len;
}
fn remap(_: *anyopaque, _: []u8, _: std.mem.Alignment, _: usize, _: usize) ?[*]u8 {
    return null;
}
fn release(_: *anyopaque, m: []u8, _: std.mem.Alignment, _: usize) void {
    free(@ptrFromInt(@as(*usize, @ptrFromInt(@intFromPtr(m.ptr) - @sizeOf(usize))).*));
}
