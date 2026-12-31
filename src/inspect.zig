const std = @import("std");
const m = @import("math.zig");
const k = @import("kernel.zig");
const doc = @import("doc.zig");
const ui = @import("ui.zig");
const pick = @import("pick.zig");
const app_ = @import("app.zig");
const App = app_.App;
const nice = @import("sketcher.zig").nice;
const V2 = m.V2;
const V3 = m.V3;
const theme = ui.theme;

pub const Pick = struct {
    spot: k.Spot,
    at: V3,
    near: bool = false,

    fn same(p: Pick, q: Pick) bool {
        return p.near == q.near and p.spot.edge == q.spot.edge and p.spot.i == q.spot.i;
    }
};
pub fn under(app: *App, faces: bool) ?Pick {
    if (app.shownMesh()) |g| if (found(app, g, faces, app.cutting())) |p| return p;
    if (app.whole) return null;
    var p = found(app, app.around_mesh orelse return null, faces, null) orelse return null;
    p.near = true;
    return p;
}
fn found(app: *App, g: *const k.Mesh, faces: bool, cut: ?m.Frame) ?Pick {
    const in = &app.ui.in;
    if (pick.anyEdge(app.finely(g), app.cam, in.x, in.y, 6 * app.ui.s, cut)) |i| return .{ .spot = .{ .edge = true, .i = i }, .at = k.middleOf(g, i) };
    if (faces) if (pick.face(app.finely(g), app.cam, in.x, in.y, cut)) |h| return .{ .spot = .{ .i = h.i }, .at = app.cam.unproject(.{ in.x, in.y, h.z }) };
    return null;
}
fn meshOf(app: *App, p: Pick) ?*const k.Mesh {
    const g = (if (p.near) app.around_mesh else app.shownMesh()) orelse return null;
    return if (p.spot.i < if (p.spot.edge) g.edge_count else g.face_count) g else null;
}
fn way(g: *const k.Mesh, p: Pick) ?V3 {
    if (p.spot.edge) return if (doc.axisOfEdge(g, p.spot.i)) |f| f.n else null;
    const f = g.faces[p.spot.i];
    return if (f.kind <= k.c.CZ_CONE) f.normal else null;
}
pub fn light(app: *App, p: Pick, color: u32) void {
    const g = meshOf(app, p) orelse return;
    if (p.spot.edge) app.drawEdge(g, p.spot.i, color, 2.2 * app.ui.s, 1) else app.shadeFace(g, p.spot.i, color, 0.35);
}

pub const Measurer = struct {
    a: ?Pick = null,
    b: ?Pick = null,
    hot: ?Pick = null,
    gap: ?k.Gap = null,
    size: [2]f64 = .{ 0, 0 },
    whole: ?k.Props = null,
    mass: ?f64 = null,
    partial: bool = false,

    fn shapeOf(app: *App, p: Pick) ?struct { shape: *k.Shape, spot: k.Spot } {
        const s = p.spot;
        if (!app.whole and !p.near) return .{ .shape = (app.shownSolid() orelse return null).keep(), .spot = s };
        const o = (if (p.near) &app.around else &app.scene).owner(s) orelse return null;
        const i = app.project.state.items[o.item];
        return .{ .shape = (app.project.of(i.part).solid() orelse return null).placed(if (p.near) i.at.then(app.here().inverse()) else i.at, 0) catch return null, .spot = o.spot };
    }
    fn sizeOf(app: *App, p: Pick) f64 {
        const q = shapeOf(app, p) orelse return 0;
        defer q.shape.drop();
        return if (p.spot.edge) q.shape.length(q.spot.i) else q.shape.area(q.spot.i);
    }
    pub fn click(q: *Measurer, app: *App) void {
        const h = q.hot orelse {
            q.* = .{ .whole = q.whole, .mass = q.mass, .partial = q.partial };
            return;
        };
        if (q.a == null or q.b != null) {
            q.a = h;
            q.b = null;
            q.gap = null;
            q.size[0] = sizeOf(app, h);
            return;
        }
        if (q.a.?.same(h)) return;
        q.b = h;
        q.size[1] = sizeOf(app, h);
        const s = shapeOf(app, q.a.?) orelse return;
        defer s.shape.drop();
        const t = shapeOf(app, h) orelse return;
        defer t.shape.drop();
        q.gap = s.shape.between(s.spot, t.shape, t.spot);
    }
    fn weigh(q: *Measurer, app: *App) void {
        q.mass = 0;
        if (!app.whole) {
            q.whole = (app.shownSolid() orelse return).measure() catch return;
            q.mass = if (app.project.part(app.partId()).material) |x| q.whole.?.volume * x.density / 1000 else null;
            return;
        }
        var all: k.Props = std.mem.zeroes(k.Props);
        for (app.project.state.items) |i| {
            if (i.hidden) continue;
            const p = app.propsOf(i.part) orelse continue;
            all.volume += p.volume;
            all.area += p.area;
            all.solids += p.solids;
            if (app.project.part(i.part).material) |x| {
                q.mass.? += p.volume * x.density / 1000;
            } else {
                q.partial = true;
            }
        }
        const g = app.shownMesh() orelse return;
        all.lo = g.lo;
        all.hi = g.hi;
        q.whole = all;
    }
    fn about(p: *App.Panel, g: *const k.Mesh, q: Pick, size: f64) void {
        var b: [40]u8 = undefined;
        if (q.spot.edge) {
            const e = g.edges[q.spot.i];
            p.value(if (e.kind == k.c.CZ_LINE) "Straight edge" else if (e.kind == k.c.CZ_CIRCLE) "Round edge" else "Curved edge", "{s} mm", .{m.show(&b, size)});
            if (e.kind == k.c.CZ_CIRCLE) p.value("Diameter", "{s} mm", .{m.show(&b, e.radius * 2)});
        } else {
            const f = g.faces[q.spot.i];
            p.value(if (f.kind == k.c.CZ_PLANE) "Flat face" else if (f.kind == k.c.CZ_CYLINDER) "Round face" else "Curved face", "{s} mm²", .{m.show(&b, size)});
            if (f.radius > 0) p.value("Diameter", "{s} mm", .{m.show(&b, f.radius * 2)});
        }
    }
    pub fn panel(q: *Measurer, app: *App, p: *App.Panel) void {
        p.title("Measure");
        var b: [40]u8 = undefined;
        if (q.a) |x| {
            const g = meshOf(app, x) orelse return app.leave();
            about(p, g, x, q.size[0]);
            if (q.b) |y| {
                const o = meshOf(app, y) orelse return app.leave();
                about(p, o, y, q.size[1]);
                if (q.gap) |z| {
                    p.value("Distance", "{s} mm", .{m.show(&b, z.distance)});
                    const d = @as(V3, z.b) - @as(V3, z.a);
                    var t: [3][40]u8 = undefined;
                    p.value("X, Y, Z", "{s}, {s}, {s}", .{ m.show(&t[0], @abs(d[0])), m.show(&t[1], @abs(d[1])), m.show(&t[2], @abs(d[2])) });
                }
                if (way(g, x)) |u| if (way(o, y)) |v| {
                    var w = std.math.radiansToDegrees(std.math.acos(std.math.clamp(@abs(m.dot(u, v)), 0, 1)));
                    if ((x.spot.edge or g.faces[x.spot.i].kind != k.c.CZ_PLANE) != (y.spot.edge or o.faces[y.spot.i].kind != k.c.CZ_PLANE)) w = 90 - w;
                    p.value("Angle", "{s}°", .{m.show(&b, w)});
                };
                if (centers(g, x, o, y)) |d| p.value("Center to center", "{s} mm", .{m.show(&b, d)});
            } else p.note("Click another edge or face for the distance between them.");
        } else {
            if (q.whole == null) q.weigh(app);
            if (q.whole) |w| {
                var t: [3][40]u8 = undefined;
                p.value("Size", "{s} × {s} × {s}", .{ m.show(&t[0], w.hi[0] - w.lo[0]), m.show(&t[1], w.hi[1] - w.lo[1]), m.show(&t[2], w.hi[2] - w.lo[2]) });
                p.value("Volume", "{d:.3} cm³", .{w.volume / 1000});
                p.value("Surface", "{d:.2} cm²", .{w.area / 100});
                p.value("Bodies", "{d}", .{w.solids});
                if (q.mass) |v| (if (v > 0) p.value(if (q.partial) "Mass of known materials" else "Mass", "{d:.2} g", .{v})) else p.note("Give it a material to see the mass.");
            }
            p.note("Click an edge or a face.");
        }
        if (app.ui.button(p.row(32), "Done", .main)) app.leave();
    }
    fn center(g: *const k.Mesh, p: Pick) ?V3 {
        if (p.spot.edge) {
            const e = g.edges[p.spot.i];
            return if (e.kind == k.c.CZ_CIRCLE) e.center else null;
        }
        const f = g.faces[p.spot.i];
        return if (f.kind == k.c.CZ_CYLINDER) f.point + m.scale(f.normal, m.dot(f.center - @as(V3, f.point), f.normal)) else null;
    }
    fn centers(g: *const k.Mesh, a: Pick, o: *const k.Mesh, b: Pick) ?f64 {
        const p = center(g, a) orelse return null;
        const q = center(o, b) orelse return null;
        var d = q - p;
        const u = way(g, a).?;
        if (@abs(m.dot(u, way(o, b).?)) > 0.999999 and !(a.spot.edge and b.spot.edge)) d -= m.scale(u, m.dot(d, u));
        return m.len(d);
    }
    pub fn draw(q: *Measurer, app: *App) void {
        if (q.hot) |h| light(app, h, theme.accent);
        if (q.a) |h| light(app, h, theme.orange);
        if (q.b) |h| light(app, h, theme.green);
        const z = q.gap orelse return;
        if (z.distance < 1e-6) return app.drawDot(z.a, 4 * app.ui.s, theme.red);
        app.stroke(z.a, z.b, theme.red, 1.4 * app.ui.s);
        app.drawDot(z.a, 3.5 * app.ui.s, theme.red);
        app.drawDot(z.b, 3.5 * app.ui.s, theme.red);
        const c = app.cam.project(m.scale(@as(V3, z.a) + @as(V3, z.b), 0.5));
        var b: [48]u8 = undefined;
        var t: [40]u8 = undefined;
        app.label(@floatCast(c[0] + 10 * app.ui.s), @floatCast(c[1] - 30 * app.ui.s), std.fmt.bufPrint(&b, "{s} mm", .{m.show(&t, z.distance)}) catch "");
    }
};

pub const Section = struct {
    f: m.Frame,
    by: f64 = 0,
    flip: bool = false,
    knob: bool = false,
    from: f64 = 0,

    pub fn frame(q: Section) m.Frame {
        return .{ .o = q.f.o + m.scale(q.f.n, q.by), .x = q.f.x, .n = if (q.flip) -q.f.n else q.f.n };
    }
    fn tip(q: *const Section, app: *const App) [2]V3 {
        const o = app.middleOn(.{ .o = q.f.o + m.scale(q.f.n, q.by), .x = q.f.x, .n = q.f.n });
        return .{ app.cam.project(o), app.cam.project(o + m.scale(q.f.n, 50 * app.ui.s / app.cam.scale)) };
    }
    pub fn grab(q: *Section, app: *App, press: bool) bool {
        const in = &app.ui.in;
        const p = q.tip(app);
        if (press and @max(@abs(p[1][0] - in.x), @abs(p[1][1] - in.y)) < 13 * app.ui.s) {
            q.knob = true;
            q.from = q.by;
        }
        const was = q.knob;
        if (was and app.moved) {
            const d = app.cam.project(q.f.o + q.f.n) - app.cam.project(q.f.o);
            const to: V2 = if (@abs(d[0]) + @abs(d[1]) < 0.15 * app.cam.scale) .{ 0, -app.cam.scale } else .{ d[0], d[1] };
            const by: V2 = .{ in.x - app.down[0], in.y - app.down[1] };
            const grid = nice(4 * app.ui.s / app.cam.scale);
            q.by = @round((q.from + @reduce(.Add, by * to) / @reduce(.Add, to * to)) / grid) * grid;
        }
        if (!in.left) q.knob = false;
        return was;
    }
    pub fn on(app: *const App, n: V3) Section {
        return .{ .f = m.Frame.on(app.middle(), n) };
    }
    pub fn panel(q: *Section, app: *App, p: *App.Panel) void {
        p.title("Section view");
        p.note("Cuts only the view, not the part. Drag the arrow, or click a flat face to cut along it.");
        const h = p.row(28);
        for (app_.mains, 0..) |x, i| {
            const w = h.w / 3;
            if (app.ui.button(.{ .x = h.x + w * @as(f32, @floatFromInt(i)), .y = h.y, .w = w - 4 * app.ui.s, .h = h.h }, x.short, if (@abs(m.dot(x.n, q.f.n)) > 0.999) .chosen else .plain)) q.* = on(app, x.n);
        }
        _ = p.number(1100, "Offset", &q.by, "mm");
        _ = p.check("Show the other side", &q.flip);
        const w = p.halves(34);
        if (app.ui.button(w[0], "Turn off", .plain)) {
            app.section = null;
            return app.leave();
        }
        if (app.ui.button(w[1], "OK", .main)) app.leave();
    }
    pub fn draw(q: *const Section, app: *App) void {
        const p = q.tip(app);
        const c = &app.ui.c;
        const s = app.ui.s;
        c.line(@floatCast(p[0][0]), @floatCast(p[0][1]), @floatCast(p[1][0]), @floatCast(p[1][1]), 1.4 * s, theme.orange, 1);
        c.dot(@floatCast(p[1][0]), @floatCast(p[1][1]), 10 * s, 0xFFFFFF);
        c.dot(@floatCast(p[1][0]), @floatCast(p[1][1]), 7.5 * s, theme.orange);
    }
};
