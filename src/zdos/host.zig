const std = @import("std");
const bz = @import("basicz");
pub const System = bz.system.System;
pub const alone = false;
const winreg = @import("winreg.zig");
const registry: winreg.Api = .{
    .create = @extern(@FieldType(winreg.Api, "create"), .{ .name = "RegCreateKeyExA" }),
    .open = @extern(@FieldType(winreg.Api, "open"), .{ .name = "RegOpenKeyExA" }),
    .set = @extern(@FieldType(winreg.Api, "set"), .{ .name = "RegSetValueExA" }),
    .query = @extern(@FieldType(winreg.Api, "query"), .{ .name = "RegQueryValueExA" }),
    .close = @extern(@FieldType(winreg.Api, "close"), .{ .name = "RegCloseKey" }),
};

const Win = extern struct { w: c_int, h: c_int, screen_w: c_int, screen_h: c_int, dpi: c_uint, px: ?[*]u32 };
const Event = extern struct { kind: u32, window: u32, x: i32, y: i32, a: u32, b: u32 };
extern fn cz_open(title: [*:0]const u8, w: c_int, h: c_int, o: *Win) bool;
extern fn cz_close() void;
extern fn cz_refresh(o: *Win) bool;
extern fn cz_title(t: [*:0]const u8) void;
extern fn cz_present() void;
extern fn cz_event(e: *Event) bool;
extern fn cz_wait(ms: u32) void;
extern fn cz_millis() u64;
extern fn cz_read(name: [*:0]const u8, n: *usize) ?[*]u8;
extern fn cz_write(name: [*:0]const u8, p: [*]const u8, n: usize) bool;
extern fn cz_replace(name: [*:0]const u8, p: [*]const u8, n: usize) bool;
extern fn cz_remove(name: [*:0]const u8) bool;
extern fn cz_own(b: [*]u8, n: usize) bool;
extern fn cz_hold(name: [*:0]const u8) c_int;
extern fn cz_let_go(h: c_int) void;
extern fn cz_kind(name: [*:0]const u8) c_int;
extern fn cz_list(to: *anyopaque, add: *const fn (*anyopaque, [*:0]const u8, bool, u64) callconv(.c) void) void;
extern fn cz_folder(b: [*]u8, n: usize) bool;
extern fn cz_goto(name: [*:0]const u8) bool;
extern fn cz_cores() c_int;
extern fn cz_thread(f: *const fn (?*anyopaque) callconv(.c) ?*anyopaque, arg: ?*anyopaque, stack: usize, wait: bool) bool;
extern fn cz_lock() void;
extern fn cz_unlock() void;
extern fn cz_sleep_on(which: c_int) void;
extern fn cz_rouse(which: c_int) void;
extern fn cz_say(p: [*]const u8, n: usize, problem: bool) void;
extern fn free(p: ?*anyopaque) void;

var win: Win = undefined;
var shown = false;

pub fn say(t: []const u8) void {
    cz_say(t.ptr, t.len, true);
}
pub fn out(t: []const u8) void {
    cz_say(t.ptr, t.len, false);
}
pub fn console() void {}
pub fn begin(a: std.mem.Allocator, name: []const u8) !System {
    var b: [120]u8 = undefined;
    if (!cz_open(try std.fmt.bufPrintZ(&b, "{s}", .{name}), 1200, 760, &win)) return error.NoWindow;
    shown = true;
    return headless(a);
}
pub fn finish() void {
    if (shown) cz_close();
    shown = false;
}
pub fn headless(a: std.mem.Allocator) System {
    bz.picture.own = .{ @embedFile("fonts/mono.ttf"), @embedFile("fonts/sans.ttf") };
    bz.picture.memory = a;
    var s: System = undefined;
    s.ctx = &win;
    s.present = present;
    s.large = null;
    s.poll = poll;
    s.millis = millis;
    s.sleep = sleep;
    s.window = window;
    s.read = read;
    s.write = write;
    s.list = list;
    s.kind = kind;
    s.change = change;
    s.folder = folder;
    s.gpu = null;
    s.reg_get = regGet;
    s.reg_set = regSet;
    s.reg_get_text = regGetText;
    s.reg_set_text = regSetText;
    s.size = size;
    s.display = display;
    s.clip_get = null;
    s.clip_set = null;
    s.run = run;
    s.docs = docs;
    return s;
}

fn regGet(_: *anyopaque, place: []const u8, key: []const u8) ?i32 {
    return winreg.get(&registry, place, key);
}
fn regSet(_: *anyopaque, place: []const u8, key: []const u8, value: i32) bool {
    return winreg.set(&registry, place, key, value);
}
fn regGetText(_: *anyopaque, al: std.mem.Allocator, place: []const u8, key: []const u8) ?[]u8 {
    return winreg.getText(&registry, al, place, key);
}
fn regSetText(_: *anyopaque, place: []const u8, key: []const u8, t: []const u8) bool {
    return winreg.setText(&registry, place, key, t);
}

// WINAPI
const cc = @typeInfo(@typeInfo(@FieldType(winreg.Api, "close")).pointer.child).@"fn".calling_convention;
const shellExecute = @extern(*const fn (usize, ?[*:0]const u8, [*:0]const u8, ?[*:0]const u8, ?[*:0]const u8, i32) callconv(cc) usize, .{ .name = "ShellExecuteA" });
const moduleFile = @extern(*const fn (usize, [*]u8, u32) callconv(cc) u32, .{ .name = "GetModuleFileNameA" });

fn docs(_: *anyopaque, _: []const u8, site: []const u8) bool {
    var own: [600]u8 = undefined;
    const n = moduleFile(0, &own, own.len);
    if (n == 0 or n >= own.len) return false;
    var b: [1024]u8 = undefined;
    const beside = std.fmt.bufPrintZ(&b, "{s}\\docs\\index.html", .{std.fs.path.dirnameWindows(own[0..n]) orelse ""}) catch return false;
    if (cz_kind(beside) == 1) return shellExecute(0, null, beside, null, null, 1) > 32;
    const data = "\\DATA\\CADZ\\docs\\index.html";
    if (cz_kind(data) == 1) return shellExecute(0, null, data, null, null, 1) > 32;
    return shellExecute(0, null, zero(&b, site) orelse return false, null, null, 1) > 32;
}

fn present(_: *anyopaque, px: []const u32, w: i32, h: i32) void {
    const to = win.px orelse return;
    const wide: usize = @intCast(@min(w, win.w));
    for (0..@intCast(@min(h, win.h))) |y| @memcpy(to[y * @as(usize, @intCast(win.w)) ..][0..wide], px[y * @as(usize, @intCast(w)) ..][0..wide]);
    cz_present();
}
fn poll(_: *anyopaque, in: *bz.system.Input) void {
    var e: Event = undefined;
    while (cz_event(&e)) switch (e.kind) {
        1 => move(in, e),
        2, 3 => {
            move(in, e);
            if (e.kind == 2) in.buttons |= e.a else in.buttons &= ~e.a;
            if (e.kind == 2) in.went_down |= e.a;
        },
        4 => in.mouse_z += @as(i32, @bitCast(e.a)) * 120,
        5, 6 => in.key(@intCast((e.a & 0x7F) | @as(u32, if (e.a >= 0xE000) 0x80 else 0)), e.kind == 5),
        7 => if (e.a < 0x110000) in.add(@intCast(e.a)),
        8 => _ = cz_refresh(&win),
        9 => in.closed = true,
        10 => if (e.a == 0) {
            in.keys = @splat(false);
            in.buttons = 0;
        },
        else => {},
    };
}
fn move(in: *bz.system.Input, e: Event) void {
    in.mouse_x = e.x;
    in.mouse_y = e.y;
}
fn millis(_: *anyopaque) u64 {
    return cz_millis();
}
fn sleep(_: *anyopaque, ms: u32) void {
    cz_wait(ms);
}
fn size(_: *anyopaque) [2]i32 {
    return .{ win.w, win.h };
}
fn display(_: *anyopaque) bz.system.Display {
    return .{ .w = win.screen_w, .h = win.screen_h, .scale = @max(1, @as(f32, @floatFromInt(win.dpi)) / 96) };
}
fn window(_: *anyopaque, what: bz.system.Window) void {
    if (what != .title or !shown) return;
    var b: [120]u8 = undefined;
    var n = @min(what.title.len, b.len - 1);
    while (n > 0 and n < what.title.len and what.title[n] & 0xC0 == 0x80) n -= 1;
    cz_title(std.fmt.bufPrintZ(&b, "{s}", .{what.title[0..n]}) catch return);
}

fn zero(b: *[1024]u8, name: []const u8) ?[*:0]const u8 {
    return (std.fmt.bufPrintZ(b, "{s}", .{name}) catch return null).ptr;
}
fn read(_: *anyopaque, a: std.mem.Allocator, name: []const u8) ?[]u8 {
    var b: [1024]u8 = undefined;
    var n: usize = 0;
    const p = cz_read(zero(&b, name) orelse return null, &n) orelse return null;
    defer free(p);
    return a.dupe(u8, p[0..n]) catch null;
}
fn write(_: *anyopaque, name: []const u8, data: []const u8) bool {
    var b: [1024]u8 = undefined;
    return cz_write(zero(&b, name) orelse return false, data.ptr, data.len);
}
fn kind(_: *anyopaque, name: []const u8) @typeInfo(@typeInfo(@FieldType(System, "kind")).pointer.child).@"fn".return_type.? {
    var b: [1024]u8 = undefined;
    return switch (cz_kind(zero(&b, name) orelse return .none)) {
        1 => .file,
        2 => .folder,
        else => .none,
    };
}
fn change(_: *anyopaque, what: @typeInfo(@typeInfo(@FieldType(System, "change")).pointer.child).@"fn".params[1].type.?, name: []const u8, _: []const u8) bool {
    var b: [1024]u8 = undefined;
    const n = zero(&b, name) orelse return false;
    return switch (what) {
        .set_folder => cz_goto(n),
        .delete => cz_remove(n),
        else => false,
    };
}
pub fn replace(name: []const u8, data: []const u8) bool {
    var b: [1024]u8 = undefined;
    return cz_replace(zero(&b, name) orelse return false, data.ptr, data.len);
}
pub fn ownFolder(a: std.mem.Allocator) ?[]u8 {
    var b: [1024]u8 = undefined;
    return if (cz_own(&b, b.len)) a.dupe(u8, std.mem.sliceTo(&b, 0)) catch null else null;
}
pub const FontHead = struct {
    path: []const u8,
    pub fn byte(_: *FontHead, _: usize) u8 {
        return 0;
    }
    pub fn half(_: *FontHead, _: usize) u32 {
        return 0;
    }
    pub fn word(_: *FontHead, _: usize) u32 {
        return 0;
    }
};
pub fn fonts(_: std.mem.Allocator) []const FontHead {
    return &.{};
}
pub const Held = c_int;
pub fn hold(name: []const u8) ?Held {
    var b: [1024]u8 = undefined;
    const h = cz_hold(zero(&b, name) orelse return null);
    return if (h < 0) null else h;
}
pub fn letGo(h: Held) void {
    cz_let_go(h);
}
fn folder(_: *anyopaque, b: []u8) []const u8 {
    if (!cz_folder(b.ptr, b.len)) return "";
    return std.mem.sliceTo(b, 0);
}
const Names = struct {
    a: std.mem.Allocator,
    all: std.ArrayListUnmanaged(bz.system.Entry) = .empty,

    fn add(to: *anyopaque, name: [*:0]const u8, dir: bool, bytes: u64) callconv(.c) void {
        const s: *Names = @ptrCast(@alignCast(to));
        const n = s.a.dupe(u8, std.mem.span(name)) catch return;
        s.all.append(s.a, .{ .name = n, .folder = dir, .size = bytes }) catch {};
    }
};
fn list(_: *anyopaque, a: std.mem.Allocator) []bz.system.Entry {
    var s: Names = .{ .a = a };
    cz_list(&s, Names.add);
    return s.all.items;
}

const Pool = struct {
    var helpers: ?usize = null;
    var round: usize = 0;
    var left: usize = 0;
    var count: usize = 0;
    var next = std.atomic.Value(usize).init(0);
    var job: *const fn (*anyopaque, usize) void = undefined;
    var arg: *anyopaque = undefined;

    fn go() void {
        while (true) {
            const i = next.fetchAdd(1, .monotonic);
            if (i >= count) return;
            job(arg, i);
        }
    }
    fn helper(_: ?*anyopaque) callconv(.c) ?*anyopaque {
        var seen: usize = 0;
        while (true) {
            cz_lock();
            while (round == seen) cz_sleep_on(0);
            seen = round;
            cz_unlock();
            go();
            cz_lock();
            left -= 1;
            if (left == 0) cz_rouse(1);
            cz_unlock();
        }
    }
};
fn run(count: usize, job: *const fn (*anyopaque, usize) void, arg: *anyopaque) void {
    if (Pool.helpers == null) {
        Pool.helpers = 0;
        for (1..@intCast(std.math.clamp(cz_cores(), 1, 16))) |_| {
            if (cz_thread(Pool.helper, null, 256 << 10, false)) Pool.helpers.? += 1;
        }
    }
    cz_lock();
    Pool.count = count;
    Pool.job = job;
    Pool.arg = arg;
    Pool.next.store(0, .monotonic);
    Pool.left = Pool.helpers.?;
    Pool.round += 1;
    cz_rouse(0);
    cz_unlock();
    Pool.go();
    cz_lock();
    while (Pool.left > 0) cz_sleep_on(1);
    cz_unlock();
}

pub fn onBigStack(f: *const fn (?*anyopaque) callconv(.c) ?*anyopaque, arg: ?*anyopaque) bool {
    return cz_thread(f, arg, 16 << 20, true);
}

const Started = struct {
    job: *const fn (*anyopaque) void,
    arg: *anyopaque,
    fn go(p: ?*anyopaque) callconv(.c) ?*anyopaque {
        const s = @as(*Started, @ptrCast(@alignCast(p.?))).*;
        free(p);
        s.job(s.arg);
        return null;
    }
};
extern fn malloc(n: usize) ?*anyopaque;
pub fn spawn(job: *const fn (*anyopaque) void, arg: *anyopaque) bool {
    const s: *Started = @ptrCast(@alignCast(malloc(@sizeOf(Started)) orelse return false));
    s.* = .{ .job = job, .arg = arg };
    if (cz_thread(Started.go, s, 16 << 20, false)) return true;
    free(s);
    return false;
}
extern fn _exit(c: c_int) noreturn;
pub fn leaveNow() noreturn {
    _exit(0);
}
