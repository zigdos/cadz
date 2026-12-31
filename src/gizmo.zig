const std = @import("std");
const m = @import("math.zig");
const ui = @import("ui.zig");
const App = @import("app.zig").App;
const nice = @import("sketcher.zig").nice;
const V2 = m.V2;
const V3 = m.V3;

const colors = [3]u32{ 0xD9483F, 0x3E9F52, 0x3A78D0 };
pub const Joint = struct { slide: bool, d: V3, v: f64, lo: ?f64, hi: ?f64 };
const Grip = union(enum) { none, slide: usize, ring: usize, free };

pub const Gizmo = struct {
    grip: Grip = .none,
    o: V3 = .{ 0, 0, 0 },
    off: V3 = .{ 0, 0, 0 },
    by: m.Place = .{},
    v: f64 = 0,
    joint: ?Joint = null,

    fn ways(g: *const Gizmo) [3]V3 {
        const j = g.joint orelse return .{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } };
        const f = m.Frame.on(.{ 0, 0, 0 }, j.d);
        return .{ f.x, f.y(), f.n };
    }
    fn shows(g: *const Gizmo, slide: bool, i: usize) bool {
        const j = g.joint orelse return true;
        return i == 2 and j.slide == slide;
    }
    fn stepped(g: *const Gizmo, by: f64, step: f64, fine: bool) f64 {
        const j = g.joint orelse return if (fine) by else @round(by / step) * step;
        const to = if (fine) j.v + by else @round((j.v + by) / step) * step;
        return @import("joints.zig").clamp(to, j.lo, j.hi) - j.v;
    }

    fn long(app: *const App) f64 {
        return 76 * app.ui.s / app.cam.scale;
    }
    fn round(app: *const App) f64 {
        return 54 * app.ui.s / app.cam.scale;
    }
    fn ringPoint(g: *const Gizmo, app: *const App, o: V3, axis: usize, i: usize) V3 {
        const w = std.math.tau * @as(f64, @floatFromInt(i)) / 48;
        const r = round(app);
        return o + m.scale(g.ways()[(axis + 1) % 3], r * @cos(w)) + m.scale(g.ways()[(axis + 2) % 3], r * @sin(w));
    }
    // Zoomed in on a part, the arrows wait on what is seen of it, but they never slide along it
    fn settle(g: *Gizmo, app: *const App, o: V3, half: V3) void {
        if (g.grip != .none or !app.steady()) return;
        const r = app.openView();
        var lo: V2 = @splat(1e300);
        var hi: V2 = @splat(-1e300);
        for (0..8) |c| {
            const q = flat(app, o + half * V3{ if (c & 1 == 0) -1 else 1, if (c & 2 == 0) -1 else 1, if (c & 4 == 0) -1 else 1 });
            lo = @min(lo, q);
            hi = @max(hi, q);
        }
        const a: V2 = .{ r.x, r.y };
        const b: V2 = .{ r.x + r.w, r.y + r.h };
        lo = @max(lo, a);
        hi = @min(hi, b);
        const p = app.cam.project(o);
        const at: V2 = .{ p[0], p[1] };
        const edge: V2 = @splat(44 * app.ui.s);
        if (!within(lo, lo, hi) or within(at, a - edge, b + edge)) {
            g.off = .{ 0, 0, 0 };
            return;
        }
        const one: V2 = @splat(1);
        if (g.away() and within(flat(app, o + g.off), lo - one, hi + one)) return;
        const to = @min(@max(at, lo), hi);
        g.off = app.cam.unproject(.{ to[0], to[1], p[2] }) - o;
    }
    fn within(p: V2, lo: V2, hi: V2) bool {
        return @reduce(.And, p >= lo) and @reduce(.And, p <= hi);
    }
    pub fn away(g: *const Gizmo) bool {
        return @reduce(.Or, g.off != V3{ 0, 0, 0 });
    }
    fn hit(g: *const Gizmo, app: *const App, mid: V3) Grip {
        const o = mid + g.off;
        const w = g.ways();
        const at: V2 = .{ app.ui.in.x, app.ui.in.y };
        const s = app.ui.s;
        const c = flat(app, o);
        if (g.joint == null and m.dist2(at, c) < 9 * s) return .free;
        for (0..3) |i| {
            if (!g.shows(true, i) or @abs(m.dot(w[i], app.cam.back())) > 0.98) continue;
            if (m.toSegment(at, flat(app, o + m.scale(w[i], long(app) * 0.75)), flat(app, o + m.scale(w[i], long(app)))) < 8 * s) return .{ .slide = i };
        }
        var best: Grip = .none;
        var near: f64 = 6 * s;
        if (!g.away()) for (0..3) |i| if (g.shows(false, i)) for (0..48) |n| {
            const d = m.toSegment(at, flat(app, g.ringPoint(app, o, i, n)), flat(app, g.ringPoint(app, o, i, n + 1)));
            if (d < near) {
                near = d;
                best = .{ .ring = i };
            }
        };
        return best;
    }
    fn flat(app: *const App, p: V3) V2 {
        const q = app.cam.project(p);
        return .{ q[0], q[1] };
    }

    pub fn touches(g: *const Gizmo, app: *const App, o: V3) bool {
        return g.hit(app, o) != .none;
    }
    pub const State = enum { idle, holding, released };
    pub fn update(g: *Gizmo, app: *App, o: V3, press: bool) State {
        const in = &app.ui.in;
        if (press) {
            g.* = .{ .joint = g.joint, .grip = g.hit(app, o), .o = o, .off = g.off };
        }
        if (g.grip == .none) return .idle;
        const ways_ = g.ways();
        const dx = in.x - app.down[0];
        const dy = in.y - app.down[1];
        const fine = in.shift;
        const grid = nice(4 * app.ui.s / app.cam.scale);
        if (app.moved) switch (g.grip) {
            .none => {},
            .free => {
                var by = m.scale(app.cam.right(), dx / app.cam.scale) - m.scale(app.cam.up(), dy / app.cam.scale);
                if (!fine) for (0..3) |i| {
                    by[i] = @round(by[i] / grid) * grid;
                };
                g.by = m.Place.moving(by);
                g.v = m.len(by);
            },
            .slide => |i| {
                const way = flat(app, g.o + ways_[i]) - flat(app, g.o);
                const v = (dx * way[0] + dy * way[1]) / @max(1e-9, @reduce(.Add, way * way));
                g.v = g.stepped(v, grid, fine);
                g.by = m.Place.moving(m.scale(ways_[i], g.v));
            },
            .ring => |i| {
                const f: m.Frame = .{ .o = g.o, .x = ways_[(i + 1) % 3], .n = ways_[i] };
                const v = blk: {
                    if (@abs(m.dot(app.cam.back(), ways_[i])) > 0.12) if (app.cam.onPlane(app.down[0], app.down[1], f)) |a| if (app.cam.onPlane(in.x, in.y, f)) |b|
                        break :blk std.math.atan2(a[0] * b[1] - a[1] * b[0], @reduce(.Add, a * b));
                    break :blk (dx - dy) * 0.01;
                };
                const degrees = std.math.radiansToDegrees(v);
                g.v = g.stepped(degrees, 5, fine);
                g.by = m.Place.turning(g.o, ways_[i], std.math.degreesToRadians(g.v));
            },
        };
        if (in.left) return .holding;
        g.grip = .none;
        if (!app.moved or g.by.still()) {
            g.by = .{};
            return .idle;
        }
        return .released;
    }
    pub fn draw(g: *Gizmo, app: *App, center: V3, half: V3) void {
        g.settle(app, center, half);
        const o = center + g.off;
        const c = &app.ui.c;
        const s = app.ui.s;
        const hot = if (g.grip != .none) g.grip else if (app.held) .none else g.hit(app, center);
        const mid = flat(app, o);
        const ways_ = g.ways();
        for (0..3) |i| {
            if (!g.shows(false, i) or g.away()) continue;
            const on = hot == .ring and hot.ring == i;
            var last = flat(app, g.ringPoint(app, o, i, 0));
            for (1..49) |n| {
                const p = g.ringPoint(app, o, i, n);
                const q = flat(app, p);
                const front = m.dot(p - o, app.cam.back()) > -1e-9;
                c.line(@floatCast(last[0]), @floatCast(last[1]), @floatCast(q[0]), @floatCast(q[1]), if (on) 2.2 * s else 1.1 * s, colors[i], if (on) 1 else if (front) 0.75 else 0.25);
                last = q;
            }
        }
        for (0..3) |i| {
            if (!g.shows(true, i) or @abs(m.dot(ways_[i], app.cam.back())) > 0.98) continue;
            const on = hot == .slide and hot.slide == i;
            const tip = flat(app, o + m.scale(ways_[i], long(app)));
            const d = tip - mid;
            const u = m.scale2(d, 1 / @max(1e-9, m.len2(d)));
            const w: V2 = .{ -u[1], u[0] };
            const z: f64 = if (on) 8 * s else 6.5 * s;
            c.line(@floatCast(mid[0]), @floatCast(mid[1]), @floatCast(tip[0]), @floatCast(tip[1]), if (on) 2 * s else 1.4 * s, colors[i], 1);
            c.triangle(.{ tip + m.scale2(u, z * 1.6), tip + m.scale2(w, z * 0.8), tip - m.scale2(w, z * 0.8) }, colors[i], 1);
        }
        c.dot(@floatCast(mid[0]), @floatCast(mid[1]), if (hot == .free) 7 * s else 5.5 * s, 0xFFFFFF);
        c.dot(@floatCast(mid[0]), @floatCast(mid[1]), if (hot == .free) 5 * s else 4 * s, ui.theme.accent);
        if (g.grip == .none or !app.moved) return;
        var b: [48]u8 = undefined;
        var z: [40]u8 = undefined;
        app.label(app.ui.in.x + 18 * s, app.ui.in.y - 30 * s, std.fmt.bufPrint(&b, "{s}{s}", .{ m.show(&z, g.v + if (g.joint) |j| j.v else 0), if (g.grip == .ring) "°" else " mm" }) catch "");
    }
};
