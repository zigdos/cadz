const std = @import("std");
const builtin = @import("builtin");
const bz = @import("basicz");
pub const common = @import("host/common.zig");
const os = if (builtin.os.tag == .windows) @import("host/windows.zig") else if (builtin.os.tag.isDarwin()) @import("host/macos.zig") else @import("host/x11.zig");

pub const System = bz.system.System;
pub const alone = false;
pub const finish = os.finish;
pub const message = os.message;

pub fn console() void {
    if (builtin.os.tag == .windows) os.console();
}
pub fn headless(a: std.mem.Allocator) System {
    common.ownFonts();
    bz.picture.memory = a;
    return os.get();
}
pub fn begin(a: std.mem.Allocator, name: []const u8) !System {
    const s = headless(a);
    try os.begin(name);
    return s;
}
pub fn say(t: []const u8) void {
    std.io.getStdErr().writeAll(t) catch {};
}
pub fn out(t: []const u8) void {
    std.io.getStdOut().writeAll(t) catch {};
}
pub fn spawn(job: *const fn (*anyopaque) void, arg: *anyopaque) bool {
    const t = std.Thread.spawn(.{ .stack_size = 64 << 20 }, run, .{ job, arg }) catch return false;
    t.detach();
    return true;
}
fn run(job: *const fn (*anyopaque) void, arg: *anyopaque) void {
    job(arg);
}
pub fn replace(name: []const u8, data: []const u8) bool {
    const cwd = std.fs.cwd();
    var b: [4096]u8 = undefined;
    var full: [std.fs.max_path_bytes]u8 = undefined;
    const found = common.find(name, &b);
    const to = cwd.realpath(found, &full) catch found;
    const old = cwd.statFile(to) catch null;
    var f = cwd.atomicFile(to, .{}) catch return direct(to, data);
    defer f.deinit();
    f.file.writeAll(data) catch return false;
    f.file.sync() catch return false;
    if (std.fs.has_executable_bit) if (old) |o| f.file.chmod(o.mode) catch {};
    f.finish() catch return direct(to, data);
    return true;
}
fn direct(name: []const u8, data: []const u8) bool {
    std.fs.cwd().writeFile(.{ .sub_path = name, .data = data }) catch return false;
    return true;
}
pub fn ownFolder(a: std.mem.Allocator) ?[]u8 {
    const name = std.fs.getAppDataDir(a, "cadz") catch return null;
    std.fs.cwd().makePath(name) catch {
        a.free(name);
        return null;
    };
    return name;
}
pub const FontHead = struct {
    path: []const u8,
    b: [1024]u8 = undefined,
    from: usize = 0,
    n: usize = 0,

    pub fn byte(h: *FontHead, i: usize) u8 {
        if (i < h.from or i >= h.from + h.n) {
            const f = std.fs.cwd().openFile(h.path, .{}) catch return 0;
            defer f.close();
            h.from = i;
            h.n = f.preadAll(&h.b, i) catch 0;
            if (h.n == 0) return 0;
        }
        return h.b[i - h.from];
    }
    pub fn half(h: *FontHead, i: usize) u32 {
        return @as(u32, h.byte(i)) << 8 | h.byte(i + 1);
    }
    pub fn word(h: *FontHead, i: usize) u32 {
        return h.half(i) << 16 | h.half(i + 2);
    }
};
pub fn fonts(a: std.mem.Allocator) []const FontHead {
    var all: std.ArrayListUnmanaged(FontHead) = .empty;
    const roots: []const [2][]const u8 = if (builtin.os.tag == .windows) &.{ .{ "WINDIR", "Fonts" }, .{ "LOCALAPPDATA", "Microsoft\\Windows\\Fonts" } } else if (builtin.os.tag.isDarwin()) &.{ .{ "", "/System/Library/Fonts" }, .{ "", "/Library/Fonts" }, .{ "HOME", "Library/Fonts" } } else &.{ .{ "", "/usr/share/fonts" }, .{ "", "/usr/local/share/fonts" }, .{ "HOME", ".local/share/fonts" }, .{ "HOME", ".fonts" } };
    for (roots) |r| {
        const top = if (r[0].len == 0) r[1] else std.fs.path.join(a, &.{ std.process.getEnvVarOwned(a, r[0]) catch continue, r[1] }) catch continue;
        var dir = std.fs.cwd().openDir(top, .{ .iterate = true }) catch continue;
        defer dir.close();
        var walk = dir.walk(a) catch continue;
        defer walk.deinit();
        while (walk.next() catch null) |e| {
            if (e.kind == .directory or !std.ascii.endsWithIgnoreCase(e.basename, ".ttf") or all.items.len >= 8000) continue;
            all.append(a, .{ .path = std.fs.path.join(a, &.{ top, e.path }) catch break }) catch break;
        }
    }
    return all.items;
}
pub const Held = std.fs.File;
pub fn hold(name: []const u8) ?Held {
    return std.fs.cwd().createFile(name, .{ .truncate = false, .lock = .exclusive, .lock_nonblocking = true }) catch |e| if (e == error.FileLocksNotSupported) std.fs.cwd().createFile(name, .{ .truncate = false }) catch null else null;
}
pub fn letGo(h: Held) void {
    h.close();
}
extern "c" fn _exit(c: c_int) noreturn;
pub fn leaveNow() noreturn {
    _exit(0);
}
