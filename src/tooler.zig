const std = @import("std");
const m = @import("math.zig");
const k = @import("kernel.zig");
const doc = @import("doc.zig");
const ui = @import("ui.zig");
const pick = @import("pick.zig");
const thread = @import("thread.zig");
const work = @import("work.zig");
const app_ = @import("app.zig");
const App = app_.App;
const Gizmo = @import("gizmo.zig").Gizmo;
const letters = @import("letters.zig");
const fonts = @import("fonts.zig");
const nice = @import("sketcher.zig").nice;
const V2 = m.V2;
const V3 = m.V3;
const theme = ui.theme;

pub const Slot = enum { profile, axis, path, sections, edges, faces, bodies, tools, plane, second, across, step };
pub const Hot = union(enum) { none, region: app_.Region, face: usize, edge: usize, line: struct { feature: usize, at: V2 }, datum: usize, sketch: usize, near: k.Spot };
fn List(comptime T: type) type {
    return std.ArrayListUnmanaged(T);
}

pub const Tooler = struct {
    index: ?usize,
    kind: doc.Kind,
    slot: ?Slot = null,
    hot: Hot = .none,
    steps: bool = false,
    closed: bool = false,
    words: ui.Text = .{},

    picks: List([2]f64) = .empty,
    edges: List(doc.EdgeRef) = .empty,
    faces: List(doc.FaceRef) = .empty,
    bodies: List(doc.FaceRef) = .empty,
    tools: List(doc.FaceRef) = .empty,
    sections: List(doc.Section) = .empty,
    chain: List(usize) = .empty,

    draft: ?doc.Draft = null,
    shown: ?*k.Shape = null,
    problem: ui.Text = .{},
    stale: bool = true,
    hurry: ?work.Then = null,

    gizmo: Gizmo = .{},
    fonting: bool = false,
    font_top: f32 = 0,
    search: ui.Text = .{},
    typeface: std.ArrayListUnmanaged(u8) = .empty,
    outlines: ?std.heap.ArenaAllocator = null,
    was: m.Place = .{},
    knob: bool = false,
    from: f64 = 0,

    pub fn init(app: *App, index: ?usize, kind: doc.Kind) !Tooler {
        const a = app.a;
        var q: Tooler = .{ .index = index, .kind = kind };
        switch (kind) {
            .revolve => |x| try q.picks.appendSlice(a, x.picks),
            .sweep => |x| {
                try q.picks.appendSlice(a, x.picks);
                try q.edges.appendSlice(a, x.edges);
            },
            .loft => |x| try q.sections.appendSlice(a, x.sections),
            .fillet => |x| {
                try q.edges.appendSlice(a, x.edges);
                try q.faces.appendSlice(a, x.faces);
            },
            .shell => |x| {
                try q.faces.appendSlice(a, x.faces);
                q.closed = x.body != null;
                if (x.body) |b| try q.bodies.append(a, b);
            },
            .text => |x| {
                q.words.set(x.words);
                if (x.outlines.len > 0) {
                    var arena: std.heap.ArenaAllocator = .init(a);
                    errdefer arena.deinit();
                    const al = arena.allocator();
                    const own = try al.dupe(letters.Letter, x.outlines);
                    for (own) |*l| l.e = try al.dupe([6]f64, l.e);
                    q.kind.text.font = try al.dupe(u8, x.font);
                    q.kind.text.outlines = own;
                    q.outlines = arena;
                }
            },
            inline .tilt, .push, .thread => |x| try q.faces.appendSlice(a, x.faces),
            .combine => |x| {
                try q.bodies.appendSlice(a, x.bodies);
                try q.tools.appendSlice(a, x.tools);
            },
            inline .mirror, .pattern => |x| {
                try q.bodies.appendSlice(a, x.bodies);
                q.steps = x.step != null;
            },
            inline .split, .move, .remove => |x| try q.bodies.appendSlice(a, x.bodies),
            else => {},
        }
        q.slot = q.next(app);
        return q;
    }
    pub fn deinit(q: *Tooler, app: *App) void {
        inline for (.{ &q.picks, &q.edges, &q.faces, &q.bodies, &q.tools, &q.sections, &q.chain }) |l| l.deinit(app.a);
        q.drop(app);
        q.typeface.deinit(app.a);
        if (q.outlines) |o| o.deinit();
    }
    fn setFont(q: *Tooler, app: *App, name: []const u8, fixed: bool) void {
        const x = &q.kind.text;
        x.fixed = fixed;
        x.font = name;
        x.outlines = &.{};
        q.typeface.clearRetainingCapacity();
        if (name.len > 0) q.cutLetters(app);
    }
    fn cutLetters(q: *Tooler, app: *App) void {
        const x = &q.kind.text;
        if (x.font.len == 0) return;
        if (q.typeface.items.len == 0) {
            const f = fonts.find(x.font) orelse return;
            const data = app.sys.read(app.sys.ctx, app.a, f.path) orelse return;
            defer app.a.free(data);
            q.typeface.appendSlice(app.a, data) catch return;
        }
        var arena: std.heap.ArenaAllocator = .init(app.a);
        const name = arena.allocator().dupe(u8, x.font) catch return arena.deinit();
        const words = if (q.words.n > 0) q.words.get() else "A";
        x.outlines = letters.cut(arena.allocator(), q.typeface.items, words) catch |e| {
            app.say("{s}", .{if (e == error.NoLetter) "This font does not have one of these letters" else "This font can't be used"}, true);
            return arena.deinit();
        };
        x.font = name;
        if (q.outlines) |o| o.deinit();
        q.outlines = arena;
    }
    fn fontPanel(q: *Tooler, app: *App, p: *App.Panel) bool {
        const u = &app.ui;
        const s = u.s;
        const x = &q.kind.text;
        p.title("Font");
        _ = u.textField(1010, p.row(28), &q.search);
        const all = fonts.all();
        var some: std.ArrayListUnmanaged(usize) = .empty;
        defer some.deinit(app.a);
        const own = [_][]const u8{ "Sans", "Fixed width" };
        for (0..own.len + all.len) |i| {
            const name = if (i < own.len) own[i] else all[i - own.len].name;
            if (std.ascii.indexOfIgnoreCase(name, q.search.get()) != null) some.append(app.a, i) catch return false;
        }
        const row = 25 * s;
        const list = p.row(row * 12 / s);
        u.c.round(list, 5 * s, theme.field, 1);
        const long = row * @as(f32, @floatFromInt(some.items.len));
        if (u.over(list)) q.font_top -= u.in.wheel * 3 * row + u.in.pan[1];
        q.font_top = std.math.clamp(q.font_top, 0, @max(0, long - list.h));
        _ = u.scrollbar(1011, .{ .x = list.x + list.w - 13 * s, .y = list.y, .w = 13 * s, .h = list.h }, &q.font_top, long, list.h);
        const from: usize = @min(some.items.len, @as(usize, @intFromFloat(@round(q.font_top / row))));
        var changed = false;
        for (some.items[from..@min(some.items.len, from + 12)], 0..) |i, n| {
            const r: ui.Rect = .{ .x = list.x, .y = list.y + row * @as(f32, @floatFromInt(n)), .w = list.w - 14 * s, .h = row };
            const name = if (i < own.len) own[i] else all[i - own.len].name;
            const on = if (i < own.len) x.font.len == 0 and x.fixed == (i == 1) else std.mem.eql(u8, x.font, name);
            if (on) u.c.round(r, 4 * s, theme.accent, 0.5) else if (u.over(r)) u.c.round(r, 4 * s, theme.raised, 1);
            u.c.textIn(.{ .x = r.x + 8 * s, .y = r.y, .w = r.w - 10 * s, .h = r.h }, 14 * s, name, theme.text);
            if (!u.clicked(r)) continue;
            q.setFont(app, if (i < own.len) "" else name, i == 1);
            changed = true;
        }
        if (some.items.len == 0) p.caption("No such font");
        if (u.button(p.row(32), "Done", .main)) q.fonting = false;
        return changed;
    }
    fn drop(q: *Tooler, app: *App) void {
        if (q.shown) |s| s.drop();
        q.shown = null;
        if (q.draft) |d| app.doc.discard(d);
        q.draft = null;
    }
    pub fn limit(q: *const Tooler, app: *const App) usize {
        return q.index orelse app.doc.features.len;
    }
    pub fn base(q: *const Tooler, app: *const App) ?*k.Shape {
        return app.doc.before(q.limit(app));
    }
    pub fn posed(q: *const Tooler) ?m.Place {
        return if (q.kind == .move and !q.kind.move.copy) q.kind.move.place else null;
    }
    pub fn holds(q: *const Tooler, g: *const k.Mesh, part: usize) bool {
        return for (q.bodies.items) |r| {
            if (k.partOf(g, doc.nearest(g, r, false) orelse continue) == part) break true;
        } else false;
    }
    pub fn mesh(q: *const Tooler, app: *const App) ?*const k.Mesh {
        return (q.base(app) orelse return null).mesh() catch null;
    }

    pub fn slots(q: *const Tooler, b: *[4]Slot) []const Slot {
        const all: []const Slot = switch (q.kind) {
            .revolve => &.{ .profile, .axis },
            .sweep => |x| if (x.round > 0) &.{.path} else &.{ .profile, .path },
            .loft => &.{.sections},
            .fillet => &.{.edges},
            .tilt => &.{ .faces, .plane },
            .shell => if (q.closed) &.{.bodies} else &.{.faces},
            .push, .thread => &.{.faces},
            .text => &.{.plane},
            .split => &.{ .bodies, .plane },
            .combine => &.{ .bodies, .tools },
            .mirror => if (q.steps) &.{ .step, .plane } else &.{ .bodies, .plane },
            .pattern => |x| if (!x.round and x.rows > 1) (if (q.steps) &.{ .step, .axis, .across } else &.{ .bodies, .axis, .across }) else if (q.steps) &.{ .step, .axis } else &.{ .bodies, .axis },
            .move, .remove => &.{.bodies},
            .datum => |x| switch (x.way) {
                .offset => if (x.tilt != 0) &.{ .plane, .axis } else &.{.plane},
                .angle => &.{ .plane, .axis },
                .middle => &.{ .plane, .second },
            },
            else => &.{},
        };
        @memcpy(b[0..all.len], all);
        return b[0..all.len];
    }
    pub fn takesAreas(q: *const Tooler) bool {
        return q.has(.profile) or q.has(.sections);
    }
    fn has(q: *const Tooler, s: Slot) bool {
        var b: [4]Slot = undefined;
        return std.mem.indexOfScalar(Slot, q.slots(&b), s) != null;
    }
    fn count(q: *const Tooler, s: Slot) usize {
        return switch (s) {
            .profile => switch (q.kind) {
                inline .revolve, .sweep => |x| if (x.face != null) 1 else q.picks.items.len,
                else => 0,
            },
            .path => if (q.kind.sweep.path != null) 1 else q.edges.items.len,
            .sections => q.sections.items.len,
            .edges => q.edges.items.len + q.faces.items.len,
            .faces => q.faces.items.len,
            .bodies => q.bodies.items.len,
            .tools => q.tools.items.len,
            .axis => switch (q.kind) {
                .datum => |x| @intFromBool(x.axis != null),
                .revolve => |x| @intFromBool(x.axis.line != null or x.axis.edge != null or x.axis.face != null or q.index != null),
                else => 1,
            },
            .across => 1,
            .plane => switch (q.kind) {
                .datum => |x| @intFromBool(x.a != null),
                .split => |x| @intFromBool(x.plane != null or x.face != null),
                inline .mirror, .text => |x| @intFromBool(x.plane != null),
                .tilt => |x| @intFromBool(x.plane != null),
                else => 0,
            },
            .second => @intFromBool(q.kind.datum.b != null),
            .step => switch (q.kind) {
                inline .mirror, .pattern => |x| @intFromBool(x.step != null),
                else => 0,
            },
        };
    }
    fn needs(q: *const Tooler, s: Slot) usize {
        if (s == .sections) return 2;
        return if (s == .bodies and q.kind == .split or s == .plane and q.kind == .tilt or s == .axis and (q.kind == .datum or q.kind == .revolve)) 0 else 1;
    }
    fn next(q: *const Tooler, _: *const App) ?Slot {
        var b: [4]Slot = undefined;
        const all = q.slots(&b);
        for (all) |s| if (q.count(s) == 0 and !(s == .bodies and q.kind == .split) and !(s == .plane and q.kind == .tilt)) return s;
        return if (q.kind == .combine) .tools else if (all.len > 0) all[0] else null;
    }
    pub fn ready(q: *const Tooler) bool {
        var b: [4]Slot = undefined;
        for (q.slots(&b)) |s| if (q.count(s) < q.needs(s)) return false;
        return true;
    }
    fn whole(q: *const Tooler) doc.Kind {
        var o = q.kind;
        switch (o) {
            .revolve => |*x| x.picks = q.picks.items,
            .sweep => |*x| {
                x.picks = q.picks.items;
                x.edges = q.edges.items;
            },
            .loft => |*x| x.sections = q.sections.items,
            .fillet => |*x| {
                x.edges = q.edges.items;
                x.faces = q.faces.items;
            },
            .shell => |*x| {
                x.faces = if (q.closed) &.{} else q.faces.items;
                x.body = if (q.closed and q.bodies.items.len > 0) q.bodies.items[0] else null;
            },
            .text => |*x| x.words = q.words.get(),
            inline .tilt, .push, .thread => |*x| x.faces = q.faces.items,
            .combine => |*x| {
                x.bodies = q.bodies.items;
                x.tools = q.tools.items;
            },
            inline .mirror, .pattern => |*x| {
                x.bodies = if (q.steps) &.{} else q.bodies.items;
                if (!q.steps) x.step = null;
            },
            inline .split, .move, .remove => |*x| x.bodies = q.bodies.items,
            else => {},
        }
        return o;
    }

    pub fn refresh(q: *Tooler, app: *App) void {
        if (app.peek) |w| {
            if (q.stale and !w.stopping) w.stop();
            if (!w.finished()) return;
            app.peek = null;
            const c = w.job.change;
            const stopped = w.stopping;
            app.a.destroy(w);
            if (stopped or q.stale) app.doc.discard(c.draft);
            if (!(stopped or q.stale) or q.hurry != null) {
                q.drop(app);
                app.seen = null;
            }
            if (!(stopped or q.stale)) q.settle(app, c.draft);
        }
        if (q.hurry) |then| {
            q.hurry = null;
            return q.finish(app, then);
        }
        if (!q.stale) return;
        q.stale = false;
        q.problem.n = 0;
        q.follow(app);
        if (!q.ready()) {
            app.seen = null;
            return q.drop(app);
        }
        if (q.kind == .datum) return;
        if (q.posed() != null) return q.drop(app);
        const kind = q.whole();
        const d = (if (q.index) |i| app.doc.setting(i, kind) else app.doc.adding(null, kind)) catch return;
        app.watch(doc.Doc.alone(d));
    }
    fn settle(q: *Tooler, app: *App, d: doc.Draft) void {
        const f = d.features[d.index];
        if (f.problem.len > 0) {
            q.problem.set(f.problem);
            return app.doc.discard(d);
        }
        q.draft = d;
        q.shown = if (f.solid) |s| s.keep() else null;
    }
    pub fn finish(q: *Tooler, app: *App, then: work.Then) void {
        if (q.index == null) if (q.posed()) |at| if (at.still() and app.peek == null) {
            app.leave();
            app.chooseNext();
            return if (then == .save or then == .save_as) app.finish(then);
        };
        var b: [4]Slot = undefined;
        for (q.slots(&b)) |s| if (q.count(s) < q.needs(s)) {
            q.slot = s;
            return app.say("{s}", .{q.hint()}, true);
        };
        const last = q.index == null or q.index.? + 1 == app.doc.features.len;
        if (app.peek) |w| {
            if (last and !q.stale and !w.stopping) {
                w.job.change.then = then;
                w.setLabel(q.kind.title());
                app.work = w;
                app.peek = null;
                return;
            }
            w.stop();
            q.stale = false;
            q.hurry = then;
            return;
        }
        if (last and !q.stale) if (q.draft) |d| {
            q.draft = null;
            return app.settle(.{ .doc = app.doc, .draft = d, .then = then }, false);
        };
        const kind = q.whole();
        app.change(if (q.index) |i| app.doc.setting(i, kind) else app.doc.adding(null, kind), then, "{s}", .{kind.title()});
    }

    fn near(app: *const App) f64 {
        return 7 * app.ui.s;
    }
    pub fn grab(q: *Tooler, app: *App, press: bool) bool {
        if (q.kind != .move) return q.dragArrow(app, press);
        const o = q.pivot(app) orelse return false;
        const held = q.gizmo.grip != .none;
        const state = q.gizmo.update(app, q.kind.move.place.at(o), press);
        if (press and q.gizmo.grip != .none) q.was = q.kind.move.place;
        if (state != .idle and app.moved) q.place(q.was.then(q.gizmo.by));
        if (state == .released) q.gizmo.by = .{};
        if (state != .idle) app.ui.renew();
        return held or q.gizmo.grip != .none;
    }
    pub fn hover(q: *Tooler, app: *App) void {
        q.hot = q.under(app);
        if (!app.click) return;
        if (q.kind == .move) return if (q.hot == .face) q.turnTo(app, q.hot.face, app.ui.in.ctrl or app.ui.in.shift);
        q.take(app);
        app.ui.want = 1000;
    }
    pub fn turnTo(q: *Tooler, app: *App, face: usize, add: bool) void {
        const g = q.mesh(app) orelse return;
        const mine = q.holds(g, k.partOf(g, face));
        const x = &q.kind.move;
        if (mine and !(add and q.bodies.items.len > 1)) return;
        if (!mine and !x.place.still()) {
            app.next.clearRetainingCapacity();
            if (add) for (q.bodies.items) |r| app.next.append(app.a, .{ .name = r.name, .at = if (x.copy) r.at else x.place.at(r.at) }) catch {};
            app.next.append(app.a, doc.refOf(g, face)) catch {};
            return app.finish(.leave);
        }
        if (!add) q.bodies.clearRetainingCapacity();
        toggleFace(app, &q.bodies, g, face, true);
        q.stale = true;
    }
    pub fn box(q: *Tooler, app: *App, r: pick.Area) void {
        const g = q.mesh(app) orelse return;
        const slot = q.slot orelse return;
        const faces = app.a.alloc(bool, g.face_count) catch return;
        defer app.a.free(faces);
        const edges = app.a.alloc(bool, g.edge_count) catch return;
        defer app.a.free(edges);
        pick.boxed(app.finely(g), app.cam, r, faces, edges);
        switch (slot) {
            .edges => for (edges, 0..) |on, i| {
                const had = for (q.edges.items) |e| {
                    if (doc.edgeOf(g, e) == i) break true;
                } else false;
                if (on and !had) q.edges.append(app.a, doc.edgeRef(g, i)) catch {};
            },
            .faces, .bodies, .tools => {
                const l = if (slot == .faces) &q.faces else if (slot == .bodies) &q.bodies else &q.tools;
                for (faces, 0..) |on, i| {
                    const had = for (l.items) |f| {
                        const at = doc.nearest(g, f, false) orelse continue;
                        if (if (slot == .faces) at == i else k.partOf(g, at) == k.partOf(g, i)) break true;
                    } else false;
                    if (on and !had) l.append(app.a, doc.refOf(g, i)) catch {};
                }
            },
            else => return app.say("Click for this one: {s}", .{q.hint()}, false),
        }
        q.stale = true;
    }
    pub fn sketchOf(q: *const Tooler) ?u32 {
        return switch (q.kind) {
            inline .revolve, .sweep => |x| x.sketch,
            else => null,
        };
    }
    fn place(q: *Tooler, p: m.Place) void {
        if (std.meta.eql(p, q.kind.move.place)) return;
        q.kind.move.place = p;
        q.stale = true;
    }
    fn under(q: *Tooler, app: *App) Hot {
        const own = q.underOwn(app);
        if (own != .none) return own;
        const g = app.around_mesh orelse return .none;
        const in = &app.ui.in;
        switch (q.slot orelse return .none) {
            .axis, .across => {
                if (pick.edge(app.finely(g), app.cam, in.x, in.y, near(app), null)) |e| if (doc.axisOfEdge(g, e) != null) return .{ .near = .{ .edge = true, .i = e } };
                if (pick.face(app.finely(g), app.cam, in.x, in.y, null)) |h| if (g.faces[h.i].kind == k.c.CZ_CYLINDER) return .{ .near = .{ .i = h.i } };
            },
            .plane, .second => if (pick.face(app.finely(g), app.cam, in.x, in.y, null)) |h| if (g.faces[h.i].kind == k.c.CZ_PLANE) return .{ .near = .{ .i = h.i } },
            else => {},
        }
        return .none;
    }
    fn underOwn(q: *Tooler, app: *App) Hot {
        const slot = q.slot orelse return .none;
        const in = &app.ui.in;
        const x = in.x;
        const y = in.y;
        const flat = struct {
            fn flat(g: *const k.Mesh, i: usize) bool {
                return g.faces[i].kind == k.c.CZ_PLANE;
            }
        }.flat;
        const g = q.mesh(app);
        const cut = app.cutting();
        switch (slot) {
            .profile, .sections => {
                if (app.regionUnder(@intFromFloat(x), @intFromFloat(y))) |r| return .{ .region = r };
                if (g) |o| if (pick.face(app.finely(o), app.cam, x, y, cut)) |h| if (flat(o, h.i)) return .{ .face = h.i };
            },
            .axis, .across => {
                if (app.lineUnder()) |l| return .{ .line = .{ .feature = l.feature, .at = l.at } };
                const o = g orelse return .none;
                if (pick.anyEdge(app.finely(o), app.cam, x, y, near(app), cut)) |e| if (doc.axisOfEdge(o, e) != null) return .{ .edge = e };
                if (pick.face(app.finely(o), app.cam, x, y, cut)) |h| if (o.faces[h.i].kind == k.c.CZ_CYLINDER) return .{ .face = h.i };
            },
            .path => {
                if (app.curveUnder()) |i| if (app.doc.features[i].id != q.kind.sweep.sketch) return .{ .sketch = i };
                if (g) |o| if (pick.anyEdge(app.finely(o), app.cam, x, y, near(app), cut)) |e| return .{ .edge = e };
            },
            .edges => {
                const o = g orelse return .none;
                if (pick.edge(app.finely(o), app.cam, x, y, near(app), cut)) |e| return .{ .edge = e };
                if (pick.face(app.finely(o), app.cam, x, y, cut)) |h| return .{ .face = h.i };
            },
            .faces, .bodies, .tools, .step => if (g) |o| if (pick.face(app.finely(o), app.cam, x, y, cut)) |h| {
                if (q.kind == .thread and o.faces[h.i].kind != k.c.CZ_CYLINDER) return .none;
                if (slot == .step and app.doc.find(@intCast(o.faces[h.i].name >> 16)) == null) return .none;
                return .{ .face = h.i };
            },
            .plane, .second => {
                const wall: ?pick.Hit = if (g) |o| pick.face(app.finely(o), app.cam, x, y, cut) else null;
                if (app.datumUnder(if (wall) |h| h.z else null, q.limit(app))) |i| return .{ .datum = i };
                if (wall) |h| if (flat(g.?, h.i) or q.kind == .split) return .{ .face = h.i };
            },
        }
        return .none;
    }
    fn toggleFace(app: *App, l: *List(doc.FaceRef), g: *const k.Mesh, i: usize, body: bool) void {
        for (l.items, 0..) |r, n| if (doc.nearest(g, r, false)) |at| if (if (body) k.partOf(g, at) == k.partOf(g, i) else at == i) {
            _ = l.orderedRemove(n);
            return;
        };
        l.append(app.a, doc.refOf(g, i)) catch {};
    }
    fn dropBody(l: *List(doc.FaceRef), g: *const k.Mesh, i: usize) void {
        var n: usize = 0;
        while (n < l.items.len) {
            const at = doc.nearest(g, l.items[n], false);
            if (at != null and k.partOf(g, at.?) == k.partOf(g, i)) _ = l.orderedRemove(n) else n += 1;
        }
    }
    fn runsTo(q: *const Tooler, app: *const App, from: usize, to: usize) bool {
        const all = (q.base(app) orelse return false).chain(app.a, &.{@intCast(from)}) catch return false;
        defer app.a.free(all);
        return std.mem.indexOfScalar(usize, all, to) != null;
    }
    fn follow(q: *Tooler, app: *App) void {
        q.chain.clearRetainingCapacity();
        if (q.kind != .fillet or q.edges.items.len == 0) return;
        const g = q.mesh(app) orelse return;
        var some: List(i32) = .empty;
        defer some.deinit(app.a);
        for (q.edges.items) |r| if (doc.edgeOf(g, r)) |i| some.append(app.a, @intCast(i)) catch return;
        const all = q.base(app).?.chain(app.a, some.items) catch return;
        defer app.a.free(all);
        q.chain.appendSlice(app.a, all) catch {};
    }
    fn toggleEdge(q: *Tooler, app: *App, g: *const k.Mesh, i: usize) void {
        for (q.edges.items, 0..) |r, n| {
            const at = doc.edgeOf(g, r) orelse continue;
            if (at != i and (q.kind != .fillet or !q.runsTo(app, at, i))) continue;
            _ = q.edges.orderedRemove(n);
            return;
        }
        q.edges.append(app.a, doc.edgeRef(g, i)) catch {};
    }
    fn axisSlot(q: *Tooler, slot: Slot) *doc.Axis {
        return switch (q.kind) {
            .revolve => |*x| &x.axis,
            .pattern => |*x| if (slot == .across) &x.across else &x.axis,
            .datum => |*x| blk: {
                if (x.axis == null) x.axis = .{};
                break :blk &x.axis.?;
            },
            else => unreachable,
        };
    }
    fn setAxis(q: *Tooler, app: *App, to: doc.Axis) void {
        q.axisSlot(q.slot.?).* = to;
        q.stale = true;
        q.slot = q.next(app);
    }
    fn setPlane(q: *Tooler, app: *App, to: ?doc.Plane, face: ?doc.FaceRef) void {
        switch (q.kind) {
            .tilt => |*x| x.plane = to,
            .split => |*x| {
                x.plane = to;
                x.face = face;
            },
            .mirror => |*x| x.plane = to,
            .text => |*x| {
                x.plane = to;
                x.at = .{ 0, 0 };
            },
            .datum => |*x| if (q.slot == .second) {
                x.b = to;
            } else {
                x.a = to;
            },
            else => return,
        }
        q.stale = true;
        q.slot = q.next(app);
    }
    pub fn takeChip(q: *Tooler, app: *App, i: usize) void {
        const f = app.doc.features[i];
        if (q.slot == .step) return q.takeStep(app, i);
        if (f.kind != .datum or i >= q.limit(app) or f.off or f.problem.len > 0) return;
        if (q.slot != .second) {
            if (!q.has(.plane)) return;
            q.slot = .plane;
        }
        var p = doc.Plane.of(f.frame, null);
        p.datum = f.id;
        q.setPlane(app, p, null);
    }
    pub fn takesPlane(q: *const Tooler) bool {
        return q.has(.plane) or q.slot == .second;
    }
    pub fn takesLine(q: *const Tooler) bool {
        return q.has(.axis);
    }
    pub fn takeLine(q: *Tooler, app: *App, i: usize, e: usize) void {
        const f = app.doc.features[i];
        if (i >= q.limit(app) or f.off or f.problem.len > 0) return;
        if (q.slot != .across) q.slot = .axis;
        const l = f.kind.sketch.entities[e].line;
        q.setAxis(app, .{ .line = .{ .sketch = f.id, .at = .{ (l.a[0] + l.b[0]) / 2, (l.a[1] + l.b[1]) / 2 } } });
    }
    pub fn takeStep(q: *Tooler, app: *App, i: usize) void {
        const f = app.doc.features[i];
        if (i >= q.limit(app)) return;
        switch (f.kind) {
            .extrude, .hole, .revolve, .sweep, .loft, .text => {},
            else => return app.say("Only steps that add or remove a shape can be repeated", .{}, true),
        }
        switch (q.kind) {
            inline .mirror, .pattern => |*x| x.step = f.id,
            else => return,
        }
        q.stale = true;
        q.slot = q.next(app);
    }
    fn take(q: *Tooler, app: *App) void {
        const slot = q.slot orelse return;
        if (q.hot == .none) return;
        const g = q.mesh(app);
        q.stale = true;
        switch (slot) {
            .profile => switch (q.kind) {
                inline .revolve, .sweep => |*x| switch (q.hot) {
                    .region => |r| {
                        const id = app.doc.features[r.feature].id;
                        if (x.sketch != id) q.picks.clearRetainingCapacity();
                        x.sketch = id;
                        x.face = null;
                        app.toggle(&q.picks, r, true);
                    },
                    .face => |i| {
                        q.picks.clearRetainingCapacity();
                        x.sketch = null;
                        x.face = doc.refOf(g.?, i);
                        q.slot = q.next(app);
                    },
                    else => {},
                },
                else => {},
            },
            .sections => switch (q.hot) {
                .region => |r| {
                    const f = app.doc.features[r.feature];
                    for (q.sections.items, 0..) |s, n| if (s.sketch == f.id and f.regions.?.regionAt(f.frame, s.at) == r.face) {
                        _ = q.sections.orderedRemove(n);
                        return;
                    };
                    q.sections.append(app.a, .{ .sketch = f.id, .at = r.at }) catch {};
                },
                .face => |i| {
                    for (q.sections.items, 0..) |s, n| if (s.face) |r| if (doc.nearest(g.?, r, false) == i) {
                        _ = q.sections.orderedRemove(n);
                        return;
                    };
                    q.sections.append(app.a, .{ .face = doc.refOf(g.?, i) }) catch {};
                },
                else => {},
            },
            .axis, .across => switch (q.hot) {
                .line => |l| q.setAxis(app, .{ .line = .{ .sketch = app.doc.features[l.feature].id, .at = l.at } }),
                .edge => |i| q.setAxis(app, .{ .edge = doc.edgeRef(g.?, i) }),
                .face => |i| q.setAxis(app, .{ .face = doc.refOf(g.?, i) }),
                .near => |s| {
                    const o = app.around_mesh.?;
                    const f: m.Frame = if (s.edge) doc.axisOfEdge(o, s.i).? else .{ .o = o.faces[s.i].point, .n = o.faces[s.i].normal };
                    q.setAxis(app, .{ .o = f.o, .d = f.n });
                },
                else => {},
            },
            .path => switch (q.hot) {
                .sketch => |i| {
                    q.kind.sweep.path = app.doc.features[i].id;
                    q.edges.clearRetainingCapacity();
                },
                .edge => |i| {
                    q.kind.sweep.path = null;
                    q.toggleEdge(app, g.?, i);
                },
                else => {},
            },
            .edges => switch (q.hot) {
                .edge => |i| q.toggleEdge(app, g.?, i),
                .face => |i| toggleFace(app, &q.faces, g.?, i, false),
                else => {},
            },
            .faces => {
                toggleFace(app, &q.faces, g.?, q.hot.face, false);
                if (q.kind == .thread and q.faces.items.len == 1) q.kind.thread.pitch = pitchOf(g.?, q.hot.face);
            },
            .bodies => {
                if (q.kind == .shell) q.bodies.clearRetainingCapacity();
                if (q.kind == .combine) dropBody(&q.tools, g.?, q.hot.face);
                toggleFace(app, &q.bodies, g.?, q.hot.face, true);
                if (q.kind == .combine and q.tools.items.len == 0) q.slot = .tools;
            },
            .tools => {
                dropBody(&q.bodies, g.?, q.hot.face);
                toggleFace(app, &q.tools, g.?, q.hot.face, true);
                if (q.bodies.items.len == 0) q.slot = .bodies;
            },
            .step => q.takeStep(app, app.doc.find(@intCast(g.?.faces[q.hot.face].name >> 16)).?),
            .plane, .second => switch (q.hot) {
                .datum => |i| {
                    const f = app.doc.features[i];
                    var p = doc.Plane.of(f.frame, null);
                    p.datum = f.id;
                    q.setPlane(app, p, null);
                },
                .face => |i| {
                    const f = g.?.faces[i];
                    const r = doc.refOf(g.?, i);
                    const on = m.Frame.on(f.point, f.normal);
                    if (f.kind == k.c.CZ_PLANE) q.setPlane(app, doc.Plane.of(on, r), null) else q.setPlane(app, null, r);
                    if (q.kind == .text) if (app.cam.onPlane(app.ui.in.x, app.ui.in.y, on)) |p| {
                        const c = on.of(f.center);
                        q.kind.text.at = if (!app.ui.in.shift and m.dist2(p, c) * app.cam.scale < 12 * app.ui.s) c else p;
                    };
                },
                .near => |s| {
                    const f = app.around_mesh.?.faces[s.i];
                    q.setPlane(app, doc.Plane.of(m.Frame.on(f.point, f.normal), null), null);
                },
                else => {},
            },
        }
    }

    pub fn pitchOf(g: *const k.Mesh, i: usize) f64 {
        const inside = doc.hollow(g, i);
        return thread.nearest(g.faces[i].radius * 2, inside).pitch;
    }
    fn threadPanel(q: *Tooler, app: *App, p: *App.Panel, x: *doc.Thread) bool {
        var changed = p.number(1000, "Pitch", &x.pitch, "mm");
        var whole_length = x.length == 0;
        if (p.check("The whole length", &whole_length)) {
            x.length = if (whole_length) 0 else 10;
            changed = true;
        }
        if (!whole_length) {
            changed = p.number(1001, "Length", &x.length, "mm") or changed;
            changed = p.check("From the other end", &x.other_end) or changed;
        }
        changed = p.number(1002, "Looser by", &x.loose, "mm") or changed;
        changed = p.check("Left-handed", &x.left) or changed;
        const g = q.mesh(app) orelse return changed;
        if (q.faces.items.len > 0) if (doc.nearest(g, q.faces.items[0], false)) |i| {
            const inside = doc.hollow(g, i);
            const d = g.faces[i].radius * 2;
            const near_ = thread.nearest(d, inside);
            var a: [40]u8 = undefined;
            var b: [40]u8 = undefined;
            var e: [40]u8 = undefined;
            var t: [160]u8 = undefined;
            if (thread.fits(near_, d, x.pitch, inside)) {
                p.value("Standard size", "M{s}", .{m.show(&a, near_.d)});
            } else p.note(std.fmt.bufPrint(&t, "Not a standard size. The nearest, M{s}, needs a {s} mm {s} and a pitch of {s} mm.", .{ m.show(&a, near_.d), m.show(&b, thread.width(near_, inside)), if (inside) "hole" else "shaft", m.show(&e, near_.pitch) }) catch "");
        };
        p.note("For 3D printing, make one of the two parts looser by 0.3 to 0.4 mm.");
        return changed;
    }

    pub fn nudge(q: *Tooler, app: *const App, by: App.Nudge) bool {
        const now = q.kind.move.place;
        q.place(now.then(by.at(now.at(q.pivot(app) orelse return false))));
        return true;
    }
    fn pivot(q: *const Tooler, app: *const App) ?V3 {
        const b = q.span(app) orelse return null;
        return m.scale(b[0] + b[1], 0.5);
    }
    fn span(q: *const Tooler, app: *const App) ?[2]V3 {
        const g = q.mesh(app) orelse return null;
        var lo: V3 = @splat(1e300);
        var hi: V3 = @splat(-1e300);
        for (q.bodies.items) |r| if (doc.nearest(g, r, false)) |i| {
            const p = g.parts[k.partOf(g, i)];
            lo = @min(lo, @as(V3, p.lo));
            hi = @max(hi, @as(V3, p.hi));
        };
        return if (lo[0] > hi[0]) null else .{ lo, hi };
    }
    const Arrow = struct { o: V3, n: V3, v: *f64 };
    fn arrow(q: *Tooler, app: *const App) ?Arrow {
        switch (q.kind) {
            .push => |*x| {
                const g = q.mesh(app) orelse return null;
                if (q.faces.items.len == 0) return null;
                const f = g.faces[doc.nearest(g, q.faces.items[0], false) orelse return null];
                return if (f.kind == k.c.CZ_PLANE) .{ .o = f.center, .n = f.normal, .v = &x.distance } else null;
            },
            .datum => |*x| {
                if (x.way == .middle) return null;
                if (x.way == .angle) {
                    var flat = x.*;
                    flat.shift = 0;
                    const f = app.doc.datumAt(q.limit(app), flat) catch return null;
                    return .{ .o = app.middleOn(f), .n = f.n, .v = &x.shift };
                }
                const f = app.doc.planeAt(q.limit(app), x.a orelse return null) orelse return null;
                return .{ .o = app.middleOn(f), .n = f.n, .v = &x.distance };
            },
            else => return null,
        }
    }
    fn tip(app: *const App, w: Arrow) V3 {
        const out = 34 * app.ui.s / app.cam.scale;
        return app.cam.project(w.o + m.scale(w.n, w.v.* + if (w.v.* < 0) -out else out));
    }
    fn dragArrow(q: *Tooler, app: *App, press: bool) bool {
        const w = q.arrow(app) orelse return false;
        const in = &app.ui.in;
        const p = tip(app, w);
        if (press and @max(@abs(p[0] - in.x), @abs(p[1] - in.y)) < 13 * app.ui.s) {
            q.knob = true;
            q.from = w.v.*;
        }
        const was = q.knob;
        if (was and app.moved) {
            const a = app.cam.project(w.o);
            const b = app.cam.project(w.o + w.n) - a;
            const way: V2 = if (@abs(b[0]) + @abs(b[1]) < 0.15 * app.cam.scale) .{ 0, -app.cam.scale } else .{ b[0], b[1] };
            const by: V2 = .{ in.x - app.down[0], in.y - app.down[1] };
            const grid = nice(4 * app.ui.s / app.cam.scale);
            const d = @round((q.from + @reduce(.Add, by * way) / @reduce(.Add, way * way)) / grid) * grid;
            if (d != w.v.*) {
                w.v.* = d;
                q.stale = true;
            }
        }
        if (!in.left) q.knob = false;
        return was;
    }

    fn foot(q: *const Tooler, app: *const App) ?doc.Plane {
        const g = q.mesh(app) orelse return null;
        var some: List(i32) = .empty;
        defer some.deinit(app.a);
        for (q.faces.items) |r| some.append(app.a, @intCast(doc.nearest(g, r, false) orelse continue)) catch return null;
        return doc.Plane.of(doc.footOf(g, some.items) orelse return null, null);
    }
    pub fn draw(q: *Tooler, app: *App) void {
        const s = app.ui.s;
        const c = &app.ui.c;
        const g = q.mesh(app);
        const on = theme.orange;
        if (g) |o| {
            for (q.edges.items) |r| if (doc.edgeOf(o, r)) |i| app.drawEdge(o, i, on, 1.7 * s, 1);
            for (q.chain.items) |i| if (i < o.edge_count) app.drawEdge(o, i, on, 1.7 * s, 1);
            for (q.faces.items) |r| if (doc.nearest(o, r, false)) |i| app.shadeFace(o, i, on, 0.3);
            if (q.kind != .move) for (q.bodies.items) |r| if (doc.nearest(o, r, false)) |i| app.drawBody(o, k.partOf(o, i), theme.accent);
            for (q.tools.items) |r| if (doc.nearest(o, r, false)) |i| app.drawBody(o, k.partOf(o, i), on);
        }
        switch (q.hot) {
            .edge => |i| app.drawEdge(g.?, i, theme.accent, 2.2 * s, 1),
            .face => |i| if (q.kind == .move and q.holds(g.?, k.partOf(g.?, i))) {} else if (q.slot == .bodies or q.slot == .tools) app.drawBody(g.?, k.partOf(g.?, i), theme.green) else app.shadeFace(g.?, i, theme.accent, 0.3),
            .datum => |i| app.drawDatum(app.doc.features[i].frame, theme.accent, 0.3),
            .near => |x| if (app.around_mesh) |o| if (x.edge) app.drawEdge(o, x.i, theme.accent, 2.2 * s, 1) else app.shadeFace(o, x.i, theme.accent, 0.3),
            .line => |l| if (app.straightAt(l.feature, l.at)) |p| app.stroke(p[0], p[1], theme.accent, 2.2 * s),
            .sketch => |i| for (app.doc.features[i].kind.sketch.entities) |e| app.drawEntity(app.doc.features[i].frame, e, theme.accent, 2 * s),
            else => {},
        }
        if (q.kind == .sweep) if (q.kind.sweep.path) |id| if (app.doc.find(id)) |i| if (app.doc.features[i].kind == .sketch) for (app.doc.features[i].kind.sketch.entities) |e| app.drawEntity(app.doc.features[i].frame, e, on, 1.6 * s);
        for ([_]Slot{ .axis, .across }) |z| if (q.has(z)) {
            const axis = if (q.kind == .datum) q.kind.datum.axis else q.axisSlot(z).*;
            if (axis) |a| if (q.count(z) > 0) if (app.doc.axisAt(q.limit(app), a)) |f| {
                const long = app.size() * 0.75;
                const o = f.o + m.scale(f.n, m.dot(app.middle() - f.o, f.n));
                app.stroke(o - m.scale(f.n, long), o + m.scale(f.n, long), if (z == .axis) on else theme.green, 1.1 * s);
            };
        };
        const planes: [2]?doc.Plane = switch (q.kind) {
            .tilt => |x| .{ x.plane orelse q.foot(app), null },
            .split => |x| .{ x.plane, null },
            .mirror => |x| .{ x.plane, null },
            .datum => |x| .{ x.a, if (x.way == .middle) x.b else null },
            else => .{ null, null },
        };
        for (planes) |p| if (p) |x| if (app.doc.planeAt(q.limit(app), x)) |f| app.drawDatum(f, on, 0.12);
        if (q.kind == .datum and q.ready()) if (app.doc.datumAt(q.limit(app), q.kind.datum) catch null) |f| app.drawDatum(f, theme.accent, 0.3);
        if (q.kind == .move) if (q.span(app)) |b| q.gizmo.draw(app, q.kind.move.place.at(m.scale(b[0] + b[1], 0.5)), m.scale(b[1] - b[0], 0.5));
        if (q.arrow(app)) |w| {
            const a = app.cam.project(w.o);
            const t = tip(app, w);
            c.line(@floatCast(a[0]), @floatCast(a[1]), @floatCast(t[0]), @floatCast(t[1]), 1.3 * s, theme.accent, 1);
            c.dot(@floatCast(t[0]), @floatCast(t[1]), 10 * s, 0xFFFFFF);
            c.dot(@floatCast(t[0]), @floatCast(t[1]), 7.5 * s, theme.accent);
            var b: [40]u8 = undefined;
            app.label(@floatCast(t[0] + 16 * s), @floatCast(t[1] - 12 * s), m.show(&b, w.v.*));
        }
    }

    pub fn hint(q: *const Tooler) []const u8 {
        return switch (q.slot orelse return "Enter: OK   Esc: cancel") {
            .profile => "Click areas of a sketch, or a flat face",
            .axis => "Click a straight edge, a sketch line, or something round",
            .across => "Click a straight edge for the direction of the second row",
            .path => "Click the sketch to follow, or edges of the part",
            .sections => "Click areas of sketches one after another",
            .edges => "Click edges, or a face for all its edges",
            .faces => switch (q.kind) {
                .shell => "Click the faces to leave open",
                .tilt => "Click the faces to tilt",
                .thread => "Click a round shaft or hole",
                else => "Click faces",
            },
            .bodies => switch (q.kind) {
                .split => "Click the bodies to split. None: all of them",
                .combine => if (q.kind.combine.op == .cut) "Click the body to cut" else "Click the first body",
                else => "Click bodies",
            },
            .tools => switch (q.kind.combine.op) {
                .cut => "Click the bodies to cut away from it",
                .intersect => "Click the other body: what both share stays",
                else => "Click the bodies to join to it",
            },
            .plane => switch (q.kind) {
                .tilt => "Click the face to tilt from: the edge on it stays in place",
                .split => "Click a face or a plane to cut along. To cut elsewhere, first make one: Sketch > Plane at a distance",
                .text => "Click where the text goes on a flat face",
                else => "Click a flat face or a plane",
            },
            .second => "Click the other face or plane",
            .step => "Click a step in the history, or a face it made",
        };
    }
    fn caption(q: *const Tooler, s: Slot) []const u8 {
        return switch (s) {
            .profile => "Shape",
            .axis => if (q.kind == .pattern and !q.kind.pattern.round) "Direction" else "Axis",
            .across => "Second way",
            .path => "Path",
            .sections => "Shapes",
            .edges => "Edges",
            .faces => if (q.kind == .shell) "Open faces" else "Faces",
            .bodies => if (q.kind != .combine) "Bodies" else if (q.kind.combine.op == .cut) "Body to cut" else "First body",
            .tools => switch (q.kind.combine.op) {
                .cut => "Cut away",
                .intersect => "Common with",
                else => "Join with",
            },
            .plane => if (q.kind == .tilt) "Tilt from" else if (q.kind == .split) "Cut along" else if (q.kind == .text) "Place" else "Plane",
            .second => "Other plane",
            .step => "Step",
        };
    }
    fn value(q: *const Tooler, app: *const App, s: Slot, b: []u8) []const u8 {
        const n = q.count(s);
        switch (s) {
            .step => switch (q.kind) {
                inline .mirror, .pattern => |x| if (x.step) |id| if (app.doc.find(id)) |i| return app.doc.features[i].name,
                else => {},
            },
            .axis, .across, .plane, .second => return if (n == 0) (if (q.kind == .revolve) "Z axis" else if (q.kind == .tilt) "Automatic" else "Choose") else "Chosen",
            else => {},
        }
        if (q.kind == .fillet and q.chain.items.len > q.edges.items.len) return std.fmt.bufPrint(b, "{d} connected", .{q.chain.items.len}) catch "";
        if (n == 0) return if (q.kind == .split and s == .bodies) "All" else "Choose";
        return std.fmt.bufPrint(b, "{d} chosen", .{n}) catch "";
    }
    fn clear(q: *Tooler, s: Slot) void {
        switch (s) {
            .profile => {
                q.picks.clearRetainingCapacity();
                switch (q.kind) {
                    inline .revolve, .sweep => |*x| x.face = null,
                    else => {},
                }
            },
            .path, .edges => {
                q.edges.clearRetainingCapacity();
                if (s == .edges) q.faces.clearRetainingCapacity() else q.kind.sweep.path = null;
            },
            .sections => q.sections.clearRetainingCapacity(),
            .faces => q.faces.clearRetainingCapacity(),
            .bodies => q.bodies.clearRetainingCapacity(),
            .tools => q.tools.clearRetainingCapacity(),
            .plane => q.kind.tilt.plane = null,
            else => return,
        }
        q.stale = true;
    }

    pub fn panel(q: *Tooler, app: *App, p: *App.Panel) void {
        const u = &app.ui;
        const s = u.s;
        var changed = false;
        if (q.fonting) {
            if (q.fontPanel(app, p)) q.stale = true;
            return;
        }
        p.title(q.kind.title());
        switch (q.kind) {
            inline .mirror, .pattern => {
                var what: usize = @intFromBool(q.steps);
                if (u.choice(p.row(28), &.{ "Bodies", "A step" }, &what)) {
                    q.steps = what == 1;
                    q.slot = q.next(app);
                    changed = true;
                }
            },
            .sweep => |*x| {
                var way: usize = @intFromBool(x.round > 0);
                if (u.choice(p.row(28), &.{ "A shape", "Round wire" }, &way)) {
                    x.round = if (way == 1) 1 else 0;
                    q.slot = q.next(app);
                    changed = true;
                }
            },
            .datum => |*x| {
                var way: usize = @intFromEnum(x.way);
                if (u.choice(p.row(28), &.{ "Offset", "Angle", "Middle" }, &way)) {
                    x.way = @enumFromInt(way);
                    q.slot = q.next(app);
                    changed = true;
                }
            },
            else => {},
        }
        var all: [4]Slot = undefined;
        for (q.slots(&all)) |z| {
            const r = p.row(28);
            const on = q.slot == z;
            u.c.round(r, 5 * s, if (on) theme.accent else if (u.over(r)) theme.raised else theme.field, if (on) 0.4 else 1);
            u.c.textIn(.{ .x = r.x + 8 * s, .y = r.y, .w = r.w, .h = r.h }, 14 * s, q.caption(z), theme.text);
            var b: [40]u8 = undefined;
            const t = q.value(app, z, &b);
            const removable = on and switch (z) {
                .profile, .path, .sections, .edges, .faces, .bodies, .tools => q.count(z) > 0,
                .plane => q.kind == .tilt and q.count(z) > 0,
                else => false,
            };
            const end = r.x + r.w - (if (removable) 30 * s else 8 * s);
            u.c.textIn(.{ .x = end - u.c.width(14 * s, t), .y = r.y, .w = r.w, .h = r.h }, 14 * s, t, if (q.count(z) < q.needs(z)) theme.orange else theme.dim);
            if (removable) {
                const x: ui.Rect = .{ .x = r.x + r.w - 26 * s, .y = r.y + 3 * s, .w = 22 * s, .h = 22 * s };
                ui.icon(&u.c, .trash, x.x + 3 * s, x.y + 3 * s, 16 * s, if (u.over(x)) theme.text else theme.dim);
                if (u.clicked(x)) q.clear(z);
            }
            if (u.clicked(r)) q.slot = z;
            if (!on) continue;
            if (z == .axis or z == .across) {
                const h = p.row(26);
                for ([_][]const u8{ "X", "Y", "Z" }, [_][3]f64{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } }, 0..) |name, d, i| {
                    const w = h.w / 3;
                    if (u.button(.{ .x = h.x + w * @as(f32, @floatFromInt(i)), .y = h.y, .w = w - 4 * s, .h = h.h }, name, .plain)) q.setAxis(app, .{ .d = d });
                }
            } else if (z == .plane or z == .second) {
                const h = p.row(26);
                for (app_.mains, 0..) |x, i| {
                    const w = h.w / 3;
                    if (u.button(.{ .x = h.x + w * @as(f32, @floatFromInt(i)), .y = h.y, .w = w - 4 * s, .h = h.h }, x.short, .plain)) q.setPlane(app, doc.Plane.of(m.Frame.on(.{ 0, 0, 0 }, x.n), null), null);
                }
            }
        }
        switch (q.kind) {
            .revolve => |*x| {
                changed = p.number(1000, "Angle", &x.angle, "°") or changed;
                changed = p.check("Both directions", &x.both) or changed;
                changed = q.operation(app, p, &x.op) or changed;
            },
            .sweep => |*x| {
                if (x.round > 0) {
                    const was = x.round;
                    changed = p.number(1000, "Diameter", &x.round, "mm") or changed;
                    if (x.round <= 0) x.round = was;
                } else changed = p.check("Move the shape onto the path", &x.onto) or changed;
                changed = q.operation(app, p, &x.op) or changed;
            },
            .loft => |*x| {
                changed = p.check("Straight sides", &x.ruled) or changed;
                changed = q.operation(app, p, &x.op) or changed;
            },
            .fillet => |*x| {
                var way: usize = @intFromBool(x.chamfer);
                if (u.choice(p.row(28), &.{ "Round", "Flat" }, &way)) {
                    x.chamfer = way == 1;
                    changed = true;
                }
                changed = p.number(1000, if (x.chamfer) "Width" else "Radius", &x.size, "mm") or changed;
            },
            .tilt => |*x| changed = p.number(1000, "Angle", &x.angle, "°") or changed,
            .shell => |*x| {
                changed = p.number(1000, "Wall", &x.wall, "mm") or changed;
                changed = p.check("Grow outward", &x.outside) or changed;
                if (p.check("Leave it closed", &q.closed)) {
                    q.slot = if (q.closed) .bodies else .faces;
                    changed = true;
                    if (q.closed and q.bodies.items.len == 0) if (q.mesh(app)) |g| if (g.part_count == 1) toggleFace(app, &q.bodies, g, 0, true);
                }
            },
            .push => |*x| changed = p.number(1000, "Distance", &x.distance, "mm") or changed,
            .thread => |*x| changed = q.threadPanel(app, p, x) or changed,
            .text => |*x| {
                if (u.textField(1000, p.row(28), &q.words)) {
                    q.cutLetters(app);
                    changed = true;
                }
                changed = p.number(1001, "Height", &x.size, "mm") or changed;
                changed = p.number(1002, "Depth", &x.depth, "mm") or changed;
                changed = p.number(1003, "Turn", &x.turn, "°") or changed;
                const r = p.row(28);
                u.c.round(r, 5 * s, if (u.over(r)) theme.raised else theme.field, 1);
                u.c.textIn(.{ .x = r.x + 8 * s, .y = r.y, .w = 60 * s, .h = r.h }, 14 * s, "Font", theme.text);
                const name = if (x.font.len > 0) x.font else if (x.fixed) "Fixed width" else "Sans";
                const room = r.w - 70 * s;
                const w = @min(room, u.c.width(14 * s, name));
                u.c.textIn(.{ .x = r.x + r.w - w - 8 * s, .y = r.y, .w = w + 4 * s, .h = r.h }, 14 * s, name, theme.dim);
                if (u.clicked(r)) {
                    q.fonting = true;
                    q.search.set("");
                    u.want = 1010;
                }
                var way: usize = @intFromBool(x.op == .join);
                if (u.choice(p.row(28), &.{ "Cut in", "Raised" }, &way)) {
                    x.op = if (way == 1) .join else .cut;
                    changed = true;
                }
            },
            .split => |*x| {
                var keep: usize = @intFromEnum(x.keep);
                p.caption("Keep");
                if (u.choice(p.row(28), &.{ "Both", "Front", "Back" }, &keep)) {
                    x.keep = @enumFromInt(keep);
                    changed = true;
                }
            },
            .combine => |*x| {
                var op: usize = @intCast(@intFromEnum(x.op));
                if (u.choice(p.row(28), &.{ "Join", "Cut", "Common" }, &op)) {
                    x.op = @enumFromInt(op);
                    changed = true;
                }
                changed = p.check("Keep the other bodies too", &x.keep) or changed;
            },
            .mirror => |*x| if (!q.steps) {
                changed = p.check("Join where they touch", &x.join) or changed;
            },
            .pattern => |*x| {
                var way: usize = @intFromBool(x.round);
                if (u.choice(p.row(28), &.{ "Row", "Circle" }, &way)) {
                    x.round = way == 1;
                    x.axis = if (x.round) .{} else .{ .d = .{ 1, 0, 0 } };
                    changed = true;
                }
                changed = whole_(p, 1000, "Count", &x.count) or changed;
                if (x.round) {
                    changed = p.number(1001, "Angle", &x.angle, "°") or changed;
                } else {
                    changed = p.number(1001, "Spacing", &x.gap, "mm") or changed;
                    changed = whole_(p, 1002, "Rows", &x.rows) or changed;
                    if (x.rows > 1) changed = p.number(1003, "Row spacing", &x.row_gap, "mm") or changed;
                }
                if (!q.steps) changed = p.check("Join where they touch", &x.join) or changed;
            },
            .move => |*x| if (q.pivot(app)) |o| {
                if (p.place(1000, &x.place, o)) changed = true;
                p.step();
                changed = p.check("Leave a copy behind", &x.copy) or changed;
            },
            .datum => |*x| switch (x.way) {
                .offset => {
                    changed = p.number(1000, "Distance", &x.distance, "mm") or changed;
                    if (p.number(1001, "Then tilt by", &x.tilt, "°")) {
                        q.slot = q.next(app);
                        changed = true;
                    }
                },
                .angle => {
                    changed = p.number(1000, "Angle", &x.angle, "°") or changed;
                    changed = p.number(1001, "Then offset by", &x.shift, "mm") or changed;
                },
                .middle => {},
            },
            else => {},
        }
        if (changed) q.stale = true;
        if (q.problem.n > 0) p.wrapped(q.problem.get(), theme.orange);
        p.okCancel("OK");
    }
    fn operation(q: *Tooler, app: *App, p: *App.Panel, op: *k.Op) bool {
        if (q.base(app) == null) return false;
        var at: usize = @intCast(@intFromEnum(op.*));
        if (!app.ui.choice(p.row(30), &.{ "Join", "Cut", "Common", "New" }, &at)) return false;
        op.* = @enumFromInt(at);
        return true;
    }
    fn whole_(p: *App.Panel, id: u32, name: []const u8, v: *u32) bool {
        var x: f64 = @floatFromInt(v.*);
        if (!p.number(id, name, &x, "")) return false;
        v.* = @intFromFloat(std.math.clamp(@round(x), 1, 500));
        return true;
    }
};
