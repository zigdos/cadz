const std = @import("std");
const builtin = @import("builtin");
const host = @import("host");
const bz = @import("basicz");
const k = @import("kernel.zig");
const Project = @import("project.zig").Project;
const drawing = @import("drawing.zig");
const m = @import("math.zig");
const files = @import("files.zig");
const a = @import("mem.zig").gpa;
const App = @import("app.zig").App;
const Pump = @import("pump.zig").Pump;
const play = @import("play.zig");
const Keeper = @import("keeper.zig").Keeper;
const settings = @import("settings.zig");
const meshes = @import("meshes.zig");
const Touchpad = @import("touchpad.zig").Touchpad;
const by_title = @hasField(Touchpad, "display");

pub const program_name = "cadz";
pub const program_icon: []const u8 = @embedFile("icon");

const usage =
    \\cadz [FILE.step | FILE.cadz]
    \\cadz --info FILE            sizes, volume, faces
    \\cadz --convert FILE OUT     to .step, .stl, .glb, .obj, .x, .cadz, or a top view as .dxf, .svg
    \\      [IN-UNIT [OUT-UNIT]]  mm, cm, m, inch, or foot, for formats that don't say
    \\      [round]               make the round shapes of a mesh round
    \\cadz --play SCRIPT          run a user interface test
    \\cadz --version
    \\
;

pub const panic = if (builtin.os.tag == .freestanding) std.debug.FullPanic(struct {
    fn stop(t: []const u8, _: ?usize) noreturn {
        host.say(t);
        host.finish();
        exit(1);
    }
}.stop) else std.debug.FullPanic(std.debug.defaultPanic);
extern fn exit(c: c_int) noreturn;

const zdos = struct {
    var args: [][:0]const u8 = undefined;
    var result: u8 = 1;

    fn main(n: c_int, v: [*]const [*:0]const u8) callconv(.c) c_int {
        args = a.alloc([:0]const u8, @intCast(n)) catch return 1;
        for (args, v) |*o, i| o.* = std.mem.span(i);
        if (!host.onBigStack(begin, null)) print("cadz: no memory for its stack\n", .{});
        return result;
    }
    fn begin(_: ?*anyopaque) callconv(.c) ?*anyopaque {
        result = run(args) catch |e| blk: {
            print("cadz: {s}\n", .{@errorName(e)});
            break :blk 1;
        };
        return null;
    }
};
comptime {
    if (builtin.os.tag == .freestanding) @export(&zdos.main, .{ .name = "main" });
}

pub const main = if (builtin.os.tag == .freestanding)
{} else start;
fn start() !u8 {
    return run(try std.process.argsAlloc(a));
}

pub fn print(comptime f: []const u8, args: anytype) void {
    var b: [1024]u8 = undefined;
    host.say(std.fmt.bufPrint(&b, f, args) catch return);
}

fn run(args: []const [:0]const u8) !u8 {
    host.console();
    if (args.len > 1 and std.mem.startsWith(u8, args[1], "--")) {
        const sys = host.headless(a);
        const what = args[1][2..];
        if (std.mem.eql(u8, what, "info") and args.len == 3) return info(sys, args[2]);
        if (std.mem.eql(u8, what, "convert") and args.len >= 4 and args.len <= 7) {
            const round = args.len > 4 and std.mem.eql(u8, args[args.len - 1], "round");
            const left = args[0 .. args.len - @intFromBool(round)];
            const in = meshes.unitOf(if (left.len > 4) left[4] else "mm");
            const out = meshes.unitOf(if (left.len > 5) left[5] else "mm");
            if (left.len < 7 and in != null and out != null) return convert(sys, args[2], args[3], if (left.len > 4) in else null, out.?, round);
        }
        if (std.mem.eql(u8, what, "play") and args.len == 3) return play.run(a, sys, args[2]);
        if (std.mem.eql(u8, what, "version")) {
            print("CADZ {s}\n", .{settings.version});
            return 0;
        }
        print(usage, .{});
        return if (std.mem.eql(u8, what, "help")) 0 else 1;
    }

    const sys = host.begin(a, "CADZ") catch return 1;
    defer host.finish();
    sys.window(sys.ctx, .{ .exact = true });
    const app = try App.init(a, sys);
    app.remembers = true;
    app.prefs = settings.Settings.load(sys);
    app.loadRecent();
    if (host.ownFolder(a)) |d| {
        app.keeper = Keeper.init(a, sys, d) catch null;
        a.free(d);
    }
    if (args.len > 1) {
        _ = app.open(args[1]);
        if (folderOf(args[1])) |d| _ = sys.change(sys.ctx, .set_folder, d, "");
    } else if (sys.reg_get_text) |f| if (f(sys.ctx, a, "Software\\CADZ", "Folder")) |d| {
        _ = sys.change(sys.ctx, .set_folder, d, "");
        a.free(d);
    };
    try loop(app);
    if (app.keeper) |*q| q.deinit();
    if (app.work != null or app.peek != null or app.fine.job != null) {
        host.finish();
        host.leaveNow();
    }
    return 0;
}

fn loop(app: *App) !void {
    const sys = app.sys;
    const screen = if (sys.display) |f| f(sys.ctx) else bz.system.Display{};
    app.screen = std.math.clamp(screen.scale, 1, 4);
    app.ui.s = app.screen;
    app.rescale();
    var l: Loop = .{ .app = app, .size = screen.room(1280, 800, app.ui.s) };
    if (host.alone) {
        Loop.one = &l;
        host.during = Loop.during;
    }
    while (!app.quit) try l.step(true);
}

const Loop = struct {
    app: *App,
    pump: Pump = .{},
    size: [2]i32,
    fresh: bool = true,
    shown: bool = false,
    early: bool = false,

    var one: *Loop = undefined;

    fn step(l: *Loop, may_wait: bool) !void {
        const app = l.app;
        const sys = app.sys;
        const now = sys.millis(sys.ctx);
        const changed = l.early or l.pump.poll(sys, now);
        l.early = false;
        if (l.pump.raw.closed) {
            l.pump.raw.closed = false;
            app.close();
            l.fresh = true;
        }
        if (sys.size) |f| {
            const z = f(sys.ctx);
            if (z[0] > 0 and z[1] > 0 and !std.meta.eql(z, l.size)) {
                l.size = z;
                l.fresh = true;
            }
        }
        if (host.alone and may_wait and app.takeGiven()) l.fresh = true;
        if (app.tend(now)) l.fresh = true;
        if (may_wait) {
            if (!changed and !l.fresh and !app.busy()) return sys.sleep(sys.ctx, 8);
            if (!changed and !l.fresh and app.onlyWaiting()) sys.sleep(sys.ctx, 30);
        }
        l.fresh = changed or l.pump.waiting();
        const px = try app.frame(l.pump.in, @intCast(l.size[0]), @intCast(l.size[1]), now);
        var own: [32]u8 = undefined;
        const title = std.fmt.bufPrint(&own, "CADZ {x}-{x}", .{ now, @intFromPtr(app) }) catch unreachable;
        if (by_title and !l.shown) sys.window(sys.ctx, .{ .title = title });
        sys.present(sys.ctx, px, l.size[0], l.size[1]);
        if (!l.shown) {
            if (by_title) _ = l.pump.poll(sys, now);
            l.pump.touchpad = Touchpad.begin(title);
            if (by_title) {
                app.entitle();
                l.fresh = true;
            }
        }
        l.shown = true;
    }

    // Called from inside a job when there is no thread for it
    fn during() void {
        const l = one;
        const app = l.app;
        if (app.work) |w| {
            l.step(false) catch {};
            if (app.quit) w.stop();
            return;
        }
        if (app.peek == null and app.fine.job == null) return;
        if (l.early or !l.pump.poll(app.sys, app.sys.millis(app.sys.ctx))) return;
        if (!l.pump.in.acts()) return;
        l.early = true;
        if (app.peek) |w| w.stop() else app.fine.stop();
    }
};

fn load(sys: bz.system.System, name: []const u8, unit: ?usize, round: bool) ?Project {
    const data = sys.read(sys.ctx, a, name) orelse {
        print("cadz: can't read {s}\n", .{name});
        return null;
    };
    defer a.free(data);
    if (files.has(name, ".cadz")) return Project.load(a, data) catch {
        print("cadz: {s} is not a CADZ file\n", .{name});
        return null;
    };
    var text: []const u8 = data;
    if (meshes.is(name)) {
        var near: meshes.Near = .of(sys, name);
        const soup = meshes.read(a, data, &near) catch |e| {
            print("cadz: {s}: {s}\n", .{ name, meshes.why(e) });
            return null;
        };
        text = soup.text(a, meshes.units[unit orelse meshes.usual(name, 0)].mm, round) catch return null;
    }
    const p = Project.step_file(a, files.base(name), text) catch {
        print("cadz: {s}: {s}\n", .{ name, k.problem() });
        return null;
    };
    for (p.docs.values()) |d| for (d.features) |f| if (f.problem.len > 0) {
        print("cadz: {s}: {s}\n", .{ name, f.problem });
        return null;
    };
    return p;
}

fn info(sys: bz.system.System, name: []const u8) u8 {
    const d = load(sys, name, null, false) orelse return 1;
    const s = d.flat(a, null) catch return failed();
    const p = s.measure() catch return failed();
    const g = s.mesh() catch return failed();
    var b: [512]u8 = undefined;
    host.out(std.fmt.bufPrint(&b, "{s}: {d:.3} x {d:.3} x {d:.3} mm from {d:.3} {d:.3} {d:.3}, {d:.3} mm3, {d} parts, {d} solids, {d} faces, {d} edges, {d} triangles, {s}\n", .{ files.base(name), p.hi[0] - p.lo[0], p.hi[1] - p.lo[1], p.hi[2] - p.lo[2], p.lo[0], p.lo[1], p.lo[2], p.volume, d.state.items.len, p.solids, p.faces, g.edge_count, g.triangles, if (p.valid != 0) "valid" else "NOT VALID" }) catch return 1);
    if (s.loose()) |t| print("cadz: loose triangles: {s}\n", .{t});
    return 0;
}

fn convert(sys: bz.system.System, name: []const u8, to: []const u8, in: ?usize, out: usize, round: bool) u8 {
    const d = load(sys, name, in, round) orelse return 1;
    if (meshes.Format.ofName(to)) |f| if (f != .stl) {
        var w: meshes.Writer = .init(a, f, out, k.details[k.best]);
        meshes.addAll(&w, &d, null) catch return failed();
        const list = w.files(f, files.stem(to)) catch return failed();
        for (list, 0..) |x, i| {
            const full = if (i == 0) to else std.mem.concat(a, u8, &.{ to[0 .. to.len - files.base(to).len], x.name }) catch return 1;
            if (sys.write(sys.ctx, full, x.data)) continue;
            print("cadz: can't write {s}\n", .{full});
            return 1;
        }
        return 0;
    };
    const data = converted(&d, to) catch return failed();
    if (sys.write(sys.ctx, to, data)) return 0;
    print("cadz: can't write {s}\n", .{to});
    return 1;
}
fn converted(d: *const Project, to: []const u8) ![]u8 {
    if (files.has(to, ".cadz")) return d.save(a);
    const flat = files.has(to, ".dxf") or files.has(to, ".svg");
    if (!flat and !files.has(to, ".stl")) {
        var left: usize = 0;
        const text = try d.toStep(a, "part", null, &left);
        if (left > 0) print("cadz: {d} parts are loose triangles, which STEP can't hold\n", .{left});
        return text;
    }
    const s = try d.flat(a, null);
    if (!flat) return s.toStl(a, k.details[k.best]);
    var c: k.Curves = .{ .a = a };
    try s.viewCurves(.{ .o = .{ 0, 0, 0 }, .x = .{ 1, 0, 0 }, .n = .{ 0, 0, 1 } }, false, &c);
    return if (files.has(to, ".dxf")) drawing.toDxf(a, &c) else drawing.toSvg(a, &c);
}

fn failed() u8 {
    print("cadz: {s}\n", .{k.problem()});
    return 1;
}

fn folderOf(name: []const u8) ?[]const u8 {
    const n = name.len - files.base(name).len;
    return if (n > 0) name[0..n] else null;
}
