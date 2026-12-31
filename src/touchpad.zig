const std = @import("std");
const builtin = @import("builtin");

pub const Move = struct { pan: [2]f32 = .{ 0, 0 }, pinch: f32 = 1 };

pub const Touchpad = switch (builtin.os.tag) {
    .linux, .freebsd, .netbsd, .openbsd, .dragonfly => X11,
    .macos => Cocoa,
    .windows => Windows,
    .wasi => Page,
    else => struct {
        pub fn begin(_: []const u8) ?@This() {
            return null;
        }
        pub fn poll(_: *@This(), _: u64) Move {
            return .{};
        }
        pub fn active(_: *const @This(), _: u64) bool {
            return false;
        }
    },
};

const Page = struct {
    at: u64 = 0,

    const Fingers_ = extern struct { x: f32, y: f32, pinch: f32, now: bool };
    extern fn basicz_fingers(o: *Fingers_) void;

    pub fn begin(_: []const u8) ?Page {
        return .{};
    }
    pub fn poll(p: *Page, now: u64) Move {
        var f: Fingers_ = undefined;
        basicz_fingers(&f);
        if (f.now) p.at = now;
        return .{ .pan = .{ f.x, f.y }, .pinch = f.pinch };
    }
    pub fn active(p: *const Page, now: u64) bool {
        return now -% p.at < 250;
    }
};

// A wheel moves in whole steps, fingers by any amount
const Fingers = struct {
    at: u64 = 0,
    on: bool = false,

    fn feel(f: *Fingers, steps: f64, now: u64) bool {
        if (now -% f.at > 250) f.on = false;
        const parts = steps * 120;
        if (@abs(parts - @round(parts)) > 1e-3) f.on = true;
        f.at = now;
        return f.on;
    }
};

const X11 = struct {
    const P = ?*anyopaque;
    const Id = c_ulong;
    const Lib = struct {
        XOpenDisplay: *const fn (?[*:0]const u8) callconv(.c) P,
        XCloseDisplay: *const fn (P) callconv(.c) c_int,
        XDefaultRootWindow: *const fn (P) callconv(.c) Id,
        XQueryExtension: *const fn (P, [*:0]const u8, *c_int, *c_int, *c_int) callconv(.c) c_int,
        XQueryTree: *const fn (P, Id, *Id, *Id, *?[*]Id, *c_uint) callconv(.c) c_int,
        XFetchName: *const fn (P, Id, *?[*:0]u8) callconv(.c) c_int,
        XFree: *const fn (P) callconv(.c) c_int,
        XSelectInput: *const fn (P, Id, c_long) callconv(.c) c_int,
        XQueryPointer: *const fn (P, Id, *Id, *Id, *c_int, *c_int, *c_int, *c_int, *c_uint) callconv(.c) c_int,
        XSetErrorHandler: *const fn (P) callconv(.c) P,
        XSync: *const fn (P, c_int) callconv(.c) c_int,
        XPending: *const fn (P) callconv(.c) c_int,
        XNextEvent: *const fn (P, *Event) callconv(.c) c_int,
        XGetEventData: *const fn (P, *Cookie) callconv(.c) c_int,
        XFreeEventData: *const fn (P, *Cookie) callconv(.c) void,
    };
    const Xi = struct {
        XIQueryVersion: *const fn (P, *c_int, *c_int) callconv(.c) c_int,
        XISelectEvents: *const fn (P, Id, [*]const Mask, c_int) callconv(.c) c_int,
        XIQueryDevice: *const fn (P, c_int, *c_int) callconv(.c) ?[*]Device,
        XIFreeDeviceInfo: *const fn ([*]Device) callconv(.c) void,
    };
    const Cookie = extern struct { type: c_int, serial: c_ulong, send_event: c_int, display: P, extension: c_int, evtype: c_int, cookie: c_uint, data: P };
    const Crossing = extern struct { type: c_int, serial: c_ulong, send_event: c_int, display: P, window: Id };
    const Event = extern union { type: c_int, cookie: Cookie, crossing: Crossing, room: [24]c_long };
    const Mask = extern struct { device: c_int, len: c_int, bits: [*]const u8 };
    const Device = extern struct { id: c_int, name: P, use: c_int, attachment: c_int, enabled: c_int, count: c_int, classes: [*]*Class };
    const Class = extern struct { type: c_int, source: c_int, number: c_int, scroll: c_int, increment: f64, flags: c_int };
    const Raw = extern struct { type: c_int, serial: c_ulong, send_event: c_int, display: P, extension: c_int, evtype: c_int, time: c_ulong, device: c_int, source: c_int, detail: c_int, flags: c_int, mask_len: c_int, mask: [*]const u8, values: [*]const f64, raw: [*]const f64 };
    const Pinch = extern struct { type: c_int, serial: c_ulong, send_event: c_int, display: P, extension: c_int, evtype: c_int, time: c_ulong, device: c_int, source: c_int, detail: c_int, root: Id, event: Id, child: Id, root_x: f64, root_y: f64, x: f64, y: f64, dx: f64, dy: f64, plain_dx: f64, plain_dy: f64, scale: f64, angle: f64, flags: c_int };
    const Axis = struct { source: c_int, number: c_int, along: usize, step: f64 };

    const devices_changed = 11;
    const raw_motion = 17;
    const pinch_begin = 27;
    const pinch_update = 28;
    const pinch_end = 29;

    x: Lib,
    xi: Xi,
    display: P,
    extension: c_int,
    axes: std.BoundedArray(Axis, 32) = .{},
    fingers: Fingers = .{},
    inside: bool = false,
    scale: f64 = 1,

    pub fn begin(title: []const u8) ?X11 {
        const x = open(Lib, &.{ "libX11.so.6", "libX11.so", "/usr/local/lib/libX11.so", "/usr/X11R7/lib/libX11.so", "/usr/X11R6/lib/libX11.so" }) orelse return null;
        const xi = open(Xi, &.{ "libXi.so.6", "libXi.so", "/usr/local/lib/libXi.so", "/usr/X11R7/lib/libXi.so", "/usr/X11R6/lib/libXi.so" }) orelse return null;
        const display = x.XOpenDisplay(null) orelse return null;
        const before = x.XSetErrorHandler(@constCast(@ptrCast(&ignore)));
        defer _ = x.XSetErrorHandler(before);
        var t: X11 = .{ .x = x, .xi = xi, .display = display, .extension = 0 };
        if (t.listen(title)) return t;
        _ = x.XCloseDisplay(display);
        return null;
    }
    fn listen(t: *X11, title: []const u8) bool {
        const x = &t.x;
        const d = t.display;
        var no: [2]c_int = undefined;
        if (x.XQueryExtension(d, "XInputExtension", &t.extension, &no[0], &no[1]) == 0) return false;
        var version = [2]c_int{ 2, 4 };
        if (t.xi.XIQueryVersion(d, &version[0], &version[1]) != 0) return false;
        const root = x.XDefaultRootWindow(d);
        const window = t.find(root, title, 4) orelse return false;
        t.look();
        const all_masters = 1;
        const everywhere = bits(&.{ devices_changed, raw_motion });
        _ = t.xi.XISelectEvents(d, root, &.{.{ .device = 0, .len = everywhere.len, .bits = &bits(&.{devices_changed}) }}, 1);
        _ = t.xi.XISelectEvents(d, root, &.{.{ .device = all_masters, .len = everywhere.len, .bits = &bits(&.{raw_motion}) }}, 1);
        if (version[0] > 2 or version[1] >= 4) _ = t.xi.XISelectEvents(d, window, &.{.{ .device = all_masters, .len = everywhere.len, .bits = &bits(&.{ pinch_begin, pinch_update, pinch_end }) }}, 1);
        const enter_leave = 1 << 4 | 1 << 5;
        _ = x.XSelectInput(d, window, enter_leave);
        var id: [2]Id = undefined;
        var at: [4]c_int = undefined;
        var held: c_uint = 0;
        if (x.XQueryPointer(d, root, &id[0], &id[1], &at[0], &at[1], &at[2], &at[3], &held) != 0) t.inside = t.under(id[1], window);
        _ = x.XSync(d, 0);
        return true;
    }
    fn under(t: *X11, top: Id, window: Id) bool {
        var at = top;
        for (0..5) |_| {
            if (at == window) return true;
            var id: [2]Id = undefined;
            var n: [4]c_int = undefined;
            var held: c_uint = 0;
            if (at == 0 or t.x.XQueryPointer(t.display, at, &id[0], &id[1], &n[0], &n[1], &n[2], &n[3], &held) == 0) return false;
            at = id[1];
        }
        return false;
    }
    fn find(t: *X11, from: Id, title: []const u8, deep: usize) ?Id {
        if (deep > 0) {
            var id: [2]Id = undefined;
            var list: ?[*]Id = null;
            var count: c_uint = 0;
            if (t.x.XQueryTree(t.display, from, &id[0], &id[1], &list, &count) != 0) if (list) |all| {
                defer _ = t.x.XFree(@ptrCast(all));
                for (all[0..count]) |w| if (t.find(w, title, deep - 1)) |found| return found;
            };
        }
        var name: ?[*:0]u8 = null;
        if (t.x.XFetchName(t.display, from, &name) == 0) return null;
        const n = name orelse return null;
        defer _ = t.x.XFree(n);
        return if (std.mem.eql(u8, std.mem.span(n), title)) from else null;
    }
    fn look(t: *X11) void {
        t.axes.len = 0;
        var n: c_int = 0;
        const list = t.xi.XIQueryDevice(t.display, 0, &n) orelse return;
        defer t.xi.XIFreeDeviceInfo(list);
        for (list[0..@intCast(n)]) |q| for (q.classes[0..@intCast(q.count)]) |c| if (c.type == 3 and c.increment != 0) {
            t.axes.append(.{ .source = q.id, .number = c.number, .along = if (c.scroll == 1) 1 else 0, .step = c.increment }) catch return;
        };
    }

    pub fn active(t: *const X11, now: u64) bool {
        return t.fingers.on and now -% t.fingers.at < 250;
    }
    pub fn poll(t: *X11, now: u64) Move {
        var o: Move = .{};
        while (t.x.XPending(t.display) > 0) {
            var e: Event = undefined;
            _ = t.x.XNextEvent(t.display, &e);
            if (e.type == 7) t.inside = true;
            if (e.type == 8) t.inside = false;
            if (e.type != 35 or e.cookie.extension != t.extension or t.x.XGetEventData(t.display, &e.cookie) == 0) continue;
            defer t.x.XFreeEventData(t.display, &e.cookie);
            switch (e.cookie.evtype) {
                devices_changed => t.look(),
                raw_motion => if (t.inside) t.scroll(@ptrCast(@alignCast(e.cookie.data)), now, &o),
                pinch_begin => t.scale = 1,
                pinch_update => {
                    const p: *const Pinch = @ptrCast(@alignCast(e.cookie.data));
                    if (p.scale > 0.001) {
                        o.pinch *= @floatCast(p.scale / t.scale);
                        t.scale = p.scale;
                    }
                    o.pan[0] += @floatCast(p.dx);
                    o.pan[1] += @floatCast(p.dy);
                },
                else => {},
            }
        }
        return o;
    }
    fn scroll(t: *X11, e: *const Raw, now: u64, o: *Move) void {
        const pixels = 12;
        var at: usize = 0;
        for (0..@intCast(e.mask_len * 8)) |i| {
            if (e.mask[i / 8] >> @intCast(i % 8) & 1 == 0) continue;
            defer at += 1;
            for (t.axes.constSlice()) |a| if (a.source == e.source and a.number == i) {
                const steps = e.raw[at] / a.step;
                if (steps != 0 and t.fingers.feel(steps, now)) o.pan[a.along] -= @floatCast(steps * pixels);
            };
        }
    }

    fn bits(comptime which: []const u5) [4]u8 {
        var m: u32 = 0;
        for (which) |b| m |= @as(u32, 1) << b;
        return @bitCast(std.mem.nativeToLittle(u32, m));
    }
    fn ignore(_: P, _: P) callconv(.c) c_int {
        return 0;
    }
    fn open(comptime T: type, names: []const []const u8) ?T {
        for (names) |n| {
            var l = std.DynLib.open(n) catch continue;
            var out: T = undefined;
            inline for (@typeInfo(T).@"struct".fields) |f| @field(out, f.name) = l.lookup(f.type, f.name) orelse return null;
            return out;
        }
        return null;
    }
};

const Cocoa = struct {
    const P = ?*anyopaque;
    const Block = extern struct { isa: P, flags: c_int, reserved: c_int = 0, call: *const fn (*const Block, P) callconv(.c) P, about: *const About };
    const About = extern struct { reserved: c_ulong = 0, size: c_ulong = @sizeOf(Block) };
    const Lib = struct {
        objc_getClass: *const fn ([*:0]const u8) callconv(.c) P,
        sel_registerName: *const fn ([*:0]const u8) callconv(.c) P,
        objc_msgSend: *const fn () callconv(.c) void,
    };
    const scrolled = 22;
    const magnified = 30;

    var x: Lib = undefined;
    var block: Block = undefined;
    const about: About = .{};
    var came: Move = .{};
    var fingers = false;

    on: bool = false,

    pub fn begin(_: []const u8) ?Cocoa {
        var runtime = std.DynLib.open("/usr/lib/libobjc.A.dylib") catch return null;
        var system = std.DynLib.open("/usr/lib/libSystem.B.dylib") catch return null;
        inline for (@typeInfo(Lib).@"struct".fields) |f| @field(x, f.name) = runtime.lookup(f.type, f.name) orelse return null;
        const global = 1 << 28;
        block = .{ .isa = system.lookup(*anyopaque, "_NSConcreteGlobalBlock") orelse return null, .flags = global, .call = event, .about = &about };
        const add: *const fn (P, P, u64, *const Block) callconv(.c) P = @ptrCast(x.objc_msgSend);
        const name = x.sel_registerName("addLocalMonitorForEventsMatchingMask:handler:");
        return if (add(x.objc_getClass("NSEvent"), name, 1 << scrolled | 1 << magnified, &block) != null) .{} else null;
    }
    fn get(comptime T: type, o: P, name: [*:0]const u8) T {
        const f: *const fn (P, P) callconv(.c) T = @ptrCast(x.objc_msgSend);
        return f(o, x.sel_registerName(name));
    }
    fn event(_: *const Block, e: P) callconv(.c) P {
        if (get(usize, e, "type") == magnified) {
            came.pinch *= @floatCast(@max(0.1, 1 + get(f64, e, "magnification")));
            return e;
        }
        const gliding = get(usize, e, "momentumPhase") != 0;
        if (!gliding and get(usize, e, "phase") == 0) return e;
        fingers = true;
        if (gliding) return e;
        const window = get(P, e, "window");
        const scale = if (window == null) 1 else get(f64, window, "backingScaleFactor");
        came.pan[0] += @floatCast(get(f64, e, "scrollingDeltaX") * scale);
        came.pan[1] += @floatCast(get(f64, e, "scrollingDeltaY") * scale);
        return e;
    }

    pub fn active(t: *const Cocoa, _: u64) bool {
        return t.on;
    }
    pub fn poll(t: *Cocoa, _: u64) Move {
        t.on = fingers;
        fingers = false;
        defer came = .{};
        return came;
    }
};

const Slide = struct {
    scale: f32 = 1,
    at: [2]f32 = .{ 0, 0 },
    running: bool = false,
    came: Move = .{},

    fn to(s: *Slide, t: [6]f32) void {
        if (!s.running or !(t[0] > 0.001)) return;
        if (@abs(t[0] / s.scale - 1) > 1e-4) {
            s.came.pinch *= t[0] / s.scale;
            s.scale = t[0];
        } else for (&s.came.pan, s.at, t[4..6]) |*p, was, now| {
            p.* += now - was;
        }
        s.at = t[4..6].*;
    }
    fn rest(s: *Slide) bool {
        const moved = s.scale != 1 or s.at[0] != 0 or s.at[1] != 0;
        s.scale = 1;
        s.at = .{ 0, 0 };
        s.running = false;
        return moved;
    }
};

const Windows = struct {
    const w = std.os.windows;
    const cc = std.builtin.CallingConvention.winapi;
    const P = ?*anyopaque;
    const Object = *extern struct { calls: [*]const *const anyopaque };
    const Proc = *const fn (P, u32, usize, isize) callconv(cc) isize;
    const ready = 5;
    const running = 3;
    const side = 1000;

    extern "ole32" fn CoInitializeEx(P, u32) callconv(cc) i32;
    extern "ole32" fn CoCreateInstance(*const w.GUID, P, u32, *const w.GUID, *?Object) callconv(cc) i32;
    extern "kernel32" fn GetCurrentThreadId() callconv(cc) u32;
    extern "user32" fn EnumThreadWindows(u32, *const fn (P, isize) callconv(cc) i32, isize) callconv(cc) i32;
    extern "user32" fn GetClassNameW(P, [*]u16, i32) callconv(cc) i32;
    extern "user32" fn GetPointerType(u32, *u32) callconv(cc) i32;
    const setLong = if (@sizeOf(usize) == 8) struct {
        extern "user32" fn SetWindowLongPtrW(P, i32, isize) callconv(cc) isize;
    }.SetWindowLongPtrW else struct {
        extern "user32" fn SetWindowLongW(P, i32, isize) callconv(cc) isize;
    }.SetWindowLongW;
    extern "user32" fn CallWindowProcW(Proc, P, u32, usize, isize) callconv(cc) isize;

    const manager_class = w.GUID.parse("{54e211b6-3650-4f75-8334-fa359598e1c5}");
    const manager_id = w.GUID.parse("{fbf5d3b4-70c7-4163-9322-5a6f660d6fbc}");
    const updates_id = w.GUID.parse("{b0ae62fd-be34-46e7-9caa-d361facbb9cc}");
    const viewport_id = w.GUID.parse("{28b85a3d-60a0-48bd-9ba1-5ce8d9ea3a6d}");
    const handler_id = w.GUID.parse("{952121da-d69f-45f9-b0f9-f23944321a6d}");
    const unknown_id = w.GUID.parse("{00000000-0000-0000-c000-000000000046}");

    const Handler = extern struct { calls: *const Calls = &.{} };
    const Calls = extern struct {
        query: *const fn (*Handler, *const w.GUID, *P) callconv(cc) i32 = query,
        keep: *const fn (*Handler) callconv(cc) u32 = same,
        release: *const fn (*Handler) callconv(cc) u32 = same,
        status: *const fn (*Handler, Object, i32, i32) callconv(cc) i32 = status,
        updated: *const fn (*Handler, Object) callconv(cc) i32 = updated,
        content: *const fn (*Handler, Object, Object) callconv(cc) i32 = content,
    };

    var window: P = null;
    var before: Proc = undefined;
    var manager: Object = undefined;
    var updates: Object = undefined;
    var viewport: Object = undefined;
    var handler: Handler = .{};
    var slide: Slide = .{};
    var awake = false;

    // Slots, as in directmanipulation.h:
    fn call(o: Object, comptime slot: usize, args: anytype) bool {
        const fields = @typeInfo(@TypeOf(args)).@"struct".fields;
        const F = comptime blk: {
            var p: [fields.len + 1]std.builtin.Type.Fn.Param = undefined;
            p[0] = .{ .is_generic = false, .is_noalias = false, .type = Object };
            for (fields, 1..) |f, i| p[i] = .{ .is_generic = false, .is_noalias = false, .type = f.type };
            const all = p;
            break :blk @Type(.{ .@"fn" = .{ .calling_convention = cc, .is_generic = false, .is_var_args = false, .return_type = i32, .params = &all } });
        };
        const f: *const F = @ptrCast(@alignCast(o.calls[slot]));
        return @call(.auto, f, .{o} ++ args) >= 0;
    }

    pub fn begin(_: []const u8) ?Windows {
        _ = EnumThreadWindows(GetCurrentThreadId(), ours, 0);
        if (window == null) return null;
        _ = CoInitializeEx(null, 2);
        var o: ?Object = null;
        if (CoCreateInstance(&manager_class, null, 1, &manager_id, &o) < 0) return null;
        manager = o orelse return null;
        o = null;
        if (!call(manager, 7, .{ &updates_id, &o })) return null;
        updates = o orelse return null;
        o = null;
        if (!call(manager, 8, .{ @as(P, null), window, &viewport_id, &o })) return null;
        viewport = o orelse return null;
        const interaction = 0x1;
        const move_x = 0x2;
        const move_y = 0x4;
        const scaling = 0x10;
        const by_hand: u32 = 0x2;
        const area = [4]i32{ 0, 0, side, side };
        var cookie: u32 = 0;
        if (!call(viewport, 22, .{@as(u32, interaction | move_x | move_y | scaling)})) return null;
        if (!call(viewport, 19, .{by_hand})) return null;
        if (!call(viewport, 25, .{ window, &handler, &cookie })) return null;
        if (!call(viewport, 12, .{&area})) return null;
        if (!call(manager, 3, .{window})) return null;
        if (!call(viewport, 3, .{})) return null;
        _ = call(updates, 5, .{@as(P, null)});
        const window_proc = -4;
        const was = setLong(window, window_proc, @bitCast(@intFromPtr(&proc)));
        if (was == 0) return null;
        before = @ptrFromInt(@as(usize, @bitCast(was)));
        return .{};
    }
    fn ours(h: P, _: isize) callconv(cc) i32 {
        var b: [16]u16 = undefined;
        const n = GetClassNameW(h, &b, b.len);
        if (n <= 0 or !std.mem.eql(u16, b[0..@intCast(n)], std.unicode.utf8ToUtf16LeStringLiteral("Basicz"))) return 1;
        window = h;
        return 0;
    }
    fn proc(h: P, m: u32, wp: usize, lp: isize) callconv(cc) isize {
        const hit_test = 0x250;
        const touchpad = 5;
        if (m == hit_test) {
            const id: u32 = @intCast(wp & 0xFFFF);
            var kind: u32 = 0;
            if (GetPointerType(id, &kind) != 0 and kind == touchpad and call(viewport, 5, .{id})) awake = true;
        }
        return CallWindowProcW(before, h, m, wp, lp);
    }

    fn query(h: *Handler, id: *const w.GUID, out: *P) callconv(cc) i32 {
        const known = std.meta.eql(id.*, handler_id) or std.meta.eql(id.*, unknown_id);
        out.* = if (known) h else null;
        return if (known) 0 else @bitCast(@as(u32, 0x80004002));
    }
    fn same(_: *Handler) callconv(cc) u32 {
        return 1;
    }
    fn status(_: *Handler, v: Object, now: i32, _: i32) callconv(cc) i32 {
        if (now == running) slide.running = true else slide.running = false;
        if (now == ready) {
            awake = false;
            const far: f32 = side;
            if (slide.rest()) _ = call(v, 13, .{ @as(f32, 0), @as(f32, 0), far, far, @as(i32, 0) });
        }
        return 0;
    }
    fn updated(_: *Handler, _: Object) callconv(cc) i32 {
        return 0;
    }
    fn content(_: *Handler, _: Object, c: Object) callconv(cc) i32 {
        var t: [6]f32 = undefined;
        if (call(c, 9, .{ &t, @as(u32, t.len) })) slide.to(t);
        return 0;
    }

    pub fn active(_: *const Windows, _: u64) bool {
        return false;
    }
    pub fn poll(_: *Windows, _: u64) Move {
        if (awake) _ = call(updates, 5, .{@as(P, null)});
        defer slide.came = .{};
        return slide.came;
    }
};

test "fingers slide, pinch, and come down again" {
    var s: Slide = .{ .running = true };
    s.to(.{ 1, 0, 0, 1, 5, -3 });
    s.to(.{ 1, 0, 0, 1, 12, -4 });
    try std.testing.expectEqual(Move{ .pan = .{ 12, -4 } }, s.came);
    s.came = .{};
    s.to(.{ 1.5, 0, 0, 1.5, -200, -150 });
    s.to(.{ 3, 0, 0, 3, -900, -700 });
    try std.testing.expectEqual(Move{ .pinch = 3 }, s.came);
    s.came = .{};
    try std.testing.expect(s.rest());
    s.to(.{ 1, 0, 0, 1, 0, 0 });
    s.running = true;
    s.to(.{ 1, 0, 0, 1, 2, 0 });
    try std.testing.expectEqual(Move{ .pan = .{ 2, 0 } }, s.came);
}

test "a wheel is not taken for fingers" {
    var f: Fingers = .{};
    for ([_]f64{ 1, -1, 2, 0.125, 0.25 }, 0..) |s, i| try std.testing.expect(!f.feel(s, 1000 + i * 20));
    try std.testing.expect(f.feel(0.137, 1200));
    try std.testing.expect(f.feel(1, 1210));
    try std.testing.expect(!f.feel(1, 2000));
}
