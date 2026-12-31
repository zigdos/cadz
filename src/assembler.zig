const std = @import("std");
const m = @import("math.zig");
const k = @import("kernel.zig");
const ui = @import("ui.zig");
const doc = @import("doc.zig");
const project = @import("project.zig");
const inspect = @import("inspect.zig");
const settings = @import("settings.zig");
const work = @import("work.zig");
const bar = @import("bar.zig");
const joints = @import("joints.zig");
const Key = ui.Key;
const Gizmo = @import("gizmo.zig").Gizmo;
const App = @import("app.zig").App;
const V3 = m.V3;
const theme = ui.theme;
const Rect = ui.Rect;

pub const unseen = 0x69717C;

pub const Items = struct {
    ids: std.ArrayListUnmanaged(u32) = .empty,
    gizmo: Gizmo = .{},
    turned: V3 = .{ 0, 0, 0 },
    titling: bool = false,
    title: ui.Text = .{},
    held: std.ArrayListUnmanaged(u32) = .empty,
    hot: ?u32 = null,
    top: f32 = 0,
    name: ui.Text = .{},
    named: u32 = 0,
    rows: std.ArrayListUnmanaged(Row) = .empty,
    on: std.ArrayListUnmanaged(bool) = .empty,
    open: std.AutoHashMapUnmanaged(u32, void) = .empty,
    folded: std.AutoHashMapUnmanaged(u32, void) = .empty,
    mark: ?Mark = null,
    group: ?u32 = null,
    spot: ?Spot = null,
    pointed: ?Row = null,
    show: ?u32 = null,
    last: ?u32 = null,
    step: u32 = 0,
    lifted: ?Lifted = null,
    tapped: ?Lifted = null,
    said: ?struct { t: [200]u8, n: usize, y: ?Rect } = null,

    const Lifted = struct { kind: Kind, id: u32, from: [2]f32, moving: bool = false, double: bool = false };
    const Kind = enum { group, item, sketch, body, folder, datum, guide };
    const Row = struct { kind: Kind, id: u32, n: usize, depth: usize, item: u32 = 0, more: bool = false, e: usize = 0 };
    const Mark = struct { id: u32, e: usize };
    const Spot = struct { item: u32, face: usize };

    pub fn deinit(q: *Items, a: std.mem.Allocator) void {
        q.ids.deinit(a);
        q.held.deinit(a);
        q.rows.deinit(a);
        q.on.deinit(a);
        q.open.deinit(a);
        q.folded.deinit(a);
    }
    pub fn forget(q: *Items) void {
        q.clear();
        q.open.clearRetainingCapacity();
        q.folded.clearRetainingCapacity();
        q.mark = null;
        q.rows.clearRetainingCapacity();
        q.pointed = null;
        q.last = null;
        q.top = 0;
    }
    pub fn clear(q: *Items) void {
        q.ids.clearRetainingCapacity();
        q.group = null;
        q.spot = null;
    }
    pub fn face(q: *const Items, app: *const App) ?Spot {
        const f = q.spot orelse return null;
        if (q.ids.items.len != 1 or q.ids.items[0] != f.item) return null;
        const i = app.project.state.items[app.project.item(f.item) orelse return null];
        const g = (app.project.of(i.part).solid() orelse return null).mesh() catch return null;
        return if (f.face < g.face_count) f else null;
    }
    pub fn flat(q: *const Items, app: *const App) bool {
        const f = q.face(app) orelse return false;
        const i = app.project.state.items[app.project.item(f.item).?];
        const g = app.project.of(i.part).solid().?.mesh() catch return false;
        return g.faces[f.face].kind == k.c.CZ_PLANE;
    }
    pub fn isOver(_: *const Items, app: *const App, row: ?Row, item: usize) bool {
        const r = row orelse return false;
        const i = app.project.state.items[item];
        return if (r.kind == .group) app.project.inside(i.group, r.id) else i.id == r.item;
    }
    pub fn points(q: *const Items, app: *const App, kind: Kind, id: u32) bool {
        const r = q.pointed orelse return false;
        return r.kind == kind and r.id == id and r.item == app.item;
    }
    pub fn chosenGroup(q: *const Items, app: *const App) ?u32 {
        const g = q.group orelse return null;
        if (app.project.group(g) == null) return null;
        var n: usize = 0;
        for (app.project.state.items) |i| if (app.project.inside(i.group, g)) {
            if (!q.has(i.id)) return null;
            n += 1;
        };
        return if (n == q.ids.items.len) g else null;
    }
    pub fn chooseGroup(q: *Items, app: *App, g: u32, add: bool) void {
        const all = app.project.members(app.a, g) catch return;
        defer app.a.free(all);
        const had = for (all) |id| {
            if (!q.has(id)) break false;
        } else true;
        if (!add) q.clear();
        for (all) |id| if (add and had) {
            _ = q.ids.orderedRemove(std.mem.indexOfScalar(u32, q.ids.items, id).?);
        } else if (!q.has(id)) q.ids.append(app.a, id) catch {};
        q.group = if (add) null else g;
    }
    pub fn reveal(q: *Items, app: *App, id: u32) void {
        const n = app.project.item(id) orelse return;
        var g = app.project.state.items[n].group;
        while (g) |x| {
            q.open.put(app.a, x, {}) catch {};
            g = (app.project.group(x) orelse break).parent;
        }
        q.show = id;
    }
    pub fn list(q: *Items, app: *App) !void {
        const p = &app.project;
        q.rows.clearRetainingCapacity();
        try q.on.resize(app.a, p.state.items.len);
        for (q.on.items, p.state.items) |*o, i| o.* = if (app.whole) q.has(i.id) else app.item == i.id;
        if (app.whole) q.last = null else if (q.last != app.item) {
            q.last = app.item;
            if (p.item(app.item)) |n| if (inner(app, p.state.items[n].part) <= 20) try q.open.put(app.a, app.item, {});
        }
        try q.below(app, null, 0);
    }
    fn below(q: *Items, app: *App, parent: ?u32, depth: usize) !void {
        for (app.project.state.groups, 0..) |g, n| if (g.parent == parent) {
            try q.rows.append(app.a, .{ .kind = .group, .more = true, .id = g.id, .n = n, .depth = depth });
            if (q.open.contains(g.id)) try q.below(app, g.id, depth + 1);
        };
        for (app.project.state.items, 0..) |i, n| if (i.group == parent) {
            const more = inner(app, i.part) > 0;
            try q.rows.append(app.a, .{ .kind = .item, .id = i.id, .n = n, .depth = depth, .item = i.id, .more = more });
            if (!more or !q.open.contains(i.id)) continue;
            const d = app.project.of(i.part);
            for (d.features, 0..) |f, x| if (f.kind == .sketch) try q.rows.append(app.a, .{ .kind = .sketch, .id = f.id, .n = x, .depth = depth + 1, .item = i.id });
            const bodies = d.bodyCount();
            if (bodies > 1) for (0..bodies) |x| try q.rows.append(app.a, .{ .kind = .body, .id = @intCast(x), .n = x, .depth = depth + 1, .item = i.id });
            if (aids(d) == 0) continue;
            try q.rows.append(app.a, .{ .kind = .folder, .id = i.id, .n = 0, .depth = depth + 1, .item = i.id, .more = true });
            if (!q.unfolded(d, i.id)) continue;
            for (d.features, 0..) |f, x| if (f.kind == .datum) try q.rows.append(app.a, .{ .kind = .datum, .id = f.id, .n = x, .depth = depth + 2, .item = i.id });
            for (d.features, 0..) |f, x| if (f.kind == .sketch) for (f.kind.sketch.entities, 0..) |e, y| if (e == .line and f.kind.sketch.guide(y)) {
                try q.rows.append(app.a, .{ .kind = .guide, .id = f.id, .n = x, .depth = depth + 2, .item = i.id, .e = y });
            };
        };
    }
    fn unfolded(q: *const Items, d: *const doc.Doc, id: u32) bool {
        return (aids(d) <= 8) != q.folded.contains(id);
    }
    fn aids(d: *const doc.Doc) usize {
        var n: usize = 0;
        for (d.features) |f| switch (f.kind) {
            .datum => n += 1,
            .sketch => |x| for (x.entities, 0..) |e, i| {
                n += @intFromBool(e == .line and x.guide(i));
            },
            else => {},
        };
        return n;
    }
    pub fn marked(q: *const Items, app: *const App) ?Mark {
        if (q.pointed) |r| if (r.kind == .guide and r.item == app.item) return .{ .id = r.id, .e = r.e };
        const x = q.mark orelse return null;
        const i = app.feature orelse return null;
        return if (app.mode == .model and app.doc.features[i].id == x.id) x else null;
    }
    fn inner(app: *const App, part: u32) usize {
        const d = app.project.of(part);
        const n = d.bodyCount();
        var all = (if (n > 1) n else 0) + @intFromBool(aids(d) > 0);
        for (d.features) |f| all += @intFromBool(f.kind == .sketch);
        return all;
    }

    pub fn has(q: *const Items, id: u32) bool {
        return std.mem.indexOfScalar(u32, q.ids.items, id) != null;
    }
    pub fn choose(q: *Items, app: *App, id: u32, add: bool) void {
        if (std.mem.indexOfScalar(u32, q.ids.items, id)) |i| {
            if (add) _ = q.ids.orderedRemove(i);
            if (add or q.ids.items.len == 1) return;
        }
        if (!add) q.clear();
        q.ids.append(app.a, id) catch {};
    }
    pub fn tidy(q: *Items, app: *App) void {
        var i: usize = 0;
        while (i < q.ids.items.len) if (app.project.item(q.ids.items[i]) == null) {
            _ = q.ids.orderedRemove(i);
        } else {
            i += 1;
        };
    }
    pub fn box(app: *const App, ids: []const u32) ?[2]V3 {
        var lo: V3 = @splat(1e300);
        var hi: V3 = @splat(-1e300);
        for (app.project.state.items) |i| {
            if (ids.len > 0 and std.mem.indexOfScalar(u32, ids, i.id) == null) continue;
            const g = (app.project.of(i.part).solid() orelse continue).mesh() catch continue;
            for (0..8) |c| {
                const v = i.at.at(.{ if (c & 1 == 0) g.lo[0] else g.hi[0], if (c & 2 == 0) g.lo[1] else g.hi[1], if (c & 4 == 0) g.lo[2] else g.hi[2] });
                lo = @min(lo, v);
                hi = @max(hi, v);
            }
        }
        return if (lo[0] > hi[0]) null else .{ lo, hi };
    }
    fn pivot(q: *const Items, app: *const App) ?V3 {
        if (q.ids.items.len == 0) return null;
        const b = box(app, q.ids.items) orelse return null;
        if (app.project.mover(q.ids.items)) |j| {
            const f = axisOf(app, j);
            return f.o + m.scale(f.n, m.dot(m.scale(b[0] + b[1], 0.5) - f.o, f.n));
        }
        return m.scale(b[0] + b[1], 0.5);
    }
    fn axisOf(app: *const App, j: joints.Joint) m.Frame {
        const base = app.project.state.items[app.project.item(j.b).?].at;
        return .{ .o = base.at(j.o), .n = m.unit(base.turn(j.d)) };
    }
    pub fn moving(q: *Items, app: *App) []const u32 {
        if (q.gizmo.by.still()) return &.{};
        q.held.clearRetainingCapacity();
        const all = (if (app.project.mover(q.ids.items)) |j| app.project.carried(app.a, j.a) else app.project.joined(app.a, q.ids.items)) catch return q.ids.items;
        defer app.a.free(all);
        q.held.appendSlice(app.a, all) catch return q.ids.items;
        return q.held.items;
    }
    pub fn grab(q: *Items, app: *App, press: bool) bool {
        const o = q.pivot(app) orelse return false;
        const j = app.project.mover(q.ids.items);
        if (q.gizmo.grip == .none) q.gizmo.joint = if (j) |x| .{ .slide = x.kind == .slider, .d = axisOf(app, x).n, .v = x.v, .lo = x.lo, .hi = x.hi } else null;
        const was = q.gizmo.grip != .none;
        if (q.gizmo.update(app, o, press) == .released) {
            if (j) |x| {
                var to = x;
                to.v += q.gizmo.v;
                app.project.setJoint(to, 0) catch app.say("Out of memory", .{}, true);
            } else app.project.setPlaces(q.ids.items, q.gizmo.by, 0) catch app.say("Out of memory", .{}, true);
            q.gizmo.by = .{};
            app.ui.renew();
        }
        return was or q.gizmo.grip != .none;
    }
    pub fn nudge(q: *Items, app: *App, by: App.Nudge, tag: u64) void {
        if (app.project.mover(q.ids.items)) |j| {
            var to = j;
            to.v = joints.clamp(j.v + if (j.kind == .slider) by.v else std.math.radiansToDegrees(by.angle), j.lo, j.hi);
            return app.project.setJoint(to, tag) catch app.say("Out of memory", .{}, true);
        }
        app.project.setPlaces(q.ids.items, by.at(q.pivot(app) orelse return), tag) catch app.say("Out of memory", .{}, true);
    }
    fn several(q: *Items, app: *App, p: *App.Panel) void {
        const o = q.pivot(app) orelse return;
        const id = 1220;
        const focus = app.ui.focus;
        const turning = focus >= id + 3 and focus < id + 6;
        const tag = tagOf(app, q.ids.items[0]);
        var by: ?m.Place = null;
        p.caption("Center of all:");
        for (0..3) |i| {
            var v = o[i];
            if (!p.number(id + @as(u32, @intCast(i)), ([_][]const u8{ "X", "Y", "Z" })[i], &v, "mm")) continue;
            var d: V3 = .{ 0, 0, 0 };
            d[i] = v - o[i];
            by = m.Place.moving(d);
        }
        for (0..3) |i| {
            if (!turning or focus != id + 3 + i) q.turned[i] = 0;
            var v = q.turned[i];
            if (!p.number(id + 3 + @as(u32, @intCast(i)), ([_][]const u8{ "Turn X by", "Turn Y by", "Turn Z by" })[i], &v, "°")) continue;
            var d: V3 = .{ 0, 0, 0 };
            d[i] = 1;
            by = m.Place.turning(o, d, std.math.degreesToRadians(v - q.turned[i]));
            q.turned[i] = v;
        }
        if (by) |x| app.project.setPlaces(q.ids.items, x, tag) catch app.say("Out of memory", .{}, true);
    }
    pub fn draw(q: *Items, app: *App) void {
        const o = q.pivot(app) orelse return;
        const b = box(app, q.ids.items) orelse return;
        q.gizmo.draw(app, q.gizmo.by.at(o), m.scale(b[1] - b[0], 0.5));
    }

    pub fn aside(app: *const App, ids: []const u32) V3 {
        const mine = box(app, ids) orelse return .{ 0, 0, 0 };
        var others: V3 = @splat(-1e300);
        for (app.project.state.items) |i| if (std.mem.indexOfScalar(u32, ids, i.id) == null) if (box(app, &.{i.id})) |b| {
            others = @max(others, b[1]);
        };
        if (others[0] < -1e299) return .{ 0, 0, 0 };
        const room = mine[1][0] - mine[0][0];
        return .{ others[0] - mine[0][0] + @max(5, @round(room * 0.15)), 0, 0 };
    }

    pub fn beside(app: *const App, ids: []const u32) V3 {
        const b = box(app, ids) orelse return .{ 10, 0, 0 };
        const w = b[1][0] - b[0][0];
        return .{ w + @max(5, @round(w * 0.15)), 0, 0 };
    }
    pub fn treeRect(app: *const App) ?Rect {
        const n = app.items.rows.items.len;
        if (app.project.state.items.len < 2 and !app.whole and app.doc.features.len == 0) return null;
        if (app.mode == .sketch) return null;
        const s = app.ui.s;
        const y = app.barHeight() + 12 * s;
        const room = app.high() - app.lineHeight() - y - 60 * s;
        return .{ .x = 12 * s, .y = y, .w = 264 * s, .h = @max(60 * s, @min(room, (42 + 26 * @as(f32, @floatFromInt(@max(1, n)))) * s)) };
    }
    pub fn retitle(q: *Items, app: *App) void {
        q.titling = true;
        q.title.set(app.name);
        app.ui.focusOn(1203, app.name);
    }
    pub fn tree(q: *Items, app: *App) void {
        q.list(app) catch return;
        const r = treeRect(app) orelse return;
        const u = &app.ui;
        const s = u.s;
        u.c.round(r.inset(-1), 9 * s, 0x15181C, 0.6);
        u.c.round(r, 8 * s, theme.panel, 1);
        const head: Rect = .{ .x = r.x + 4 * s, .y = r.y + 4 * s, .w = r.w - 8 * s, .h = 28 * s };
        const free = app.mode == .model or app.mode == .assembly;
        const plus: Rect = .{ .x = head.x + head.w - 28 * s, .y = head.y, .w = 28 * s, .h = head.h };
        const others: Rect = .{ .x = plus.x - 28 * s, .y = head.y, .w = 28 * s, .h = head.h };
        if (app.whole) u.c.round(head, 5 * s, theme.accent, 0.35) else if (free and u.over(head)) u.c.round(head, 5 * s, theme.raised, 1);
        ui.icon(&u.c, .home, head.x + 6 * s, head.y + 5 * s, 18 * s, theme.text);
        if (q.titling) {
            _ = u.textField(1203, .{ .x = head.x + 28 * s, .y = head.y + 1 * s, .w = head.w - 58 * s, .h = head.h - 2 * s }, &q.title);
            const done = u.focus != 1203 or u.in.key(Key.enter) or u.in.key(Key.pad_enter);
            if (done) {
                q.titling = false;
                u.focus = 0;
                if (!u.in.key(Key.esc)) app.call(q.title.get());
            }
            u.in.pressed = u.in.pressed and !u.over(head);
        } else u.c.textIn(.{ .x = head.x + 30 * s, .y = head.y, .w = head.w - 90 * s, .h = head.h }, 14 * s, app.name, theme.text);
        if (!app.whole and app.project.state.items.len > 1) {
            ui.icon(&u.c, .eye, others.x + 6 * s, others.y + 6 * s, 16 * s, if (app.prefs.around) theme.accent else theme.dim);
            if (u.over(others)) app.label(r.x + r.w + 6 * s, head.y, if (app.prefs.around) "Hide the other parts" else "Show the other parts");
            if (free and u.clicked(others)) {
                app.prefs.around = !app.prefs.around;
                return app.savePrefs();
            }
        }
        const c: m.V2 = .{ plus.x + plus.w / 2, plus.y + plus.h / 2 };
        const color: u32 = if (free) theme.text else theme.line;
        if (free and u.over(plus)) {
            u.c.round(plus.inset(2 * s), 4 * s, theme.accent, 0.6);
            app.label(r.x + r.w + 6 * s, head.y, "Add a file as a new part (Ctrl+I)");
        }
        const half = 6 * s;
        const x0: f32 = @floatCast(c[0]);
        const y0: f32 = @floatCast(c[1]);
        u.c.line(x0 - half, y0, x0 + half, y0, 0.9 * s, color, 1);
        u.c.line(x0, y0 - half, x0, y0 + half, 0.9 * s, color, 1);
        if (free and u.clicked(plus)) return bar.hurry(app, .add_file);
        if (free and !q.titling and u.clicked(head)) {
            if (app.whole) return q.retitle(app);
            return app.showWhole();
        }
        if (app.whole and free and !q.titling and u.over(head) and !u.over(plus)) app.label(r.x + r.w + 6 * s, head.y, "Click to rename (F2)");

        const area: Rect = .{ .x = r.x + 4 * s, .y = r.y + 36 * s, .w = r.w - 8 * s, .h = r.h - 40 * s };
        const row = 26 * s;
        const all = row * @as(f32, @floatFromInt(q.rows.items.len));
        if (u.over(area)) q.top -= u.in.wheel * 3 * row + u.in.pan[1];
        if (q.show) |id| for (q.rows.items, 0..) |x, n| if (x.kind == .item and x.id == id) {
            const y = row * @as(f32, @floatFromInt(n));
            if (y < q.top or y + row > q.top + area.h) q.top = y - area.h / 2;
            q.show = null;
            break;
        };
        q.top = std.math.clamp(q.top, 0, @max(0, all - area.h));
        const long = all > area.h;
        if (long) _ = u.scrollbar(1204, .{ .x = r.x + r.w - 14 * s, .y = area.y, .w = 14 * s, .h = area.h }, &q.top, all, area.h);
        q.carry(app, head, area, row, free);
        q.pointed = null;
        const from: usize = @min(q.rows.items.len, @as(usize, @intFromFloat(@round(q.top / row))));
        const fits: usize = @intFromFloat(@max(1, @floor(area.h / row)));
        for (q.rows.items[from..@min(q.rows.items.len, from + fits)], 0..) |x, at| {
            const z: Rect = .{ .x = area.x, .y = area.y + row * @as(f32, @floatFromInt(at)), .w = if (long) area.w - 10 * s else area.w, .h = row };
            if (q.line(app, x, z, free)) return;
        }
        q.drawCarried(app);
    }
    fn carry(q: *Items, app: *App, head: Rect, area: Rect, row: f32, free: bool) void {
        const u = &app.ui;
        const s = u.s;
        const p = &app.project;
        q.tapped = null;
        const at = [2]f32{ u.in.x, u.in.y };
        const hit: ?Row = if (!u.over(area)) null else blk: {
            const n: usize = @intFromFloat(@max(0, @floor((at[1] - area.y) / row) + @round(q.top / row)));
            break :blk if (n < q.rows.items.len) q.rows.items[n] else null;
        };
        if (free and u.in.pressed and !q.titling) if (hit) |x| if (x.kind == .item or x.kind == .group) {
            q.lifted = .{ .kind = x.kind, .id = x.id, .from = at, .double = u.in.double };
        };
        const l = &(q.lifted orelse return);
        if (!free or u.in.key(Key.esc)) {
            q.lifted = null;
            return;
        }
        if (std.math.hypot(at[0] - l.from[0], at[1] - l.from[1]) > 6 * s) l.moving = true;
        if (!l.moving) {
            if (u.in.left) return;
            if (!u.in.right) q.tapped = l.*;
            q.lifted = null;
            return;
        }
        const many = app.whole and (if (l.kind == .item) q.has(l.id) else q.chosenGroup(app) == l.id) and q.ids.items.len > 1;
        const one = [1]u32{l.id};
        const ids: []const u32 = if (l.kind == .group) &.{} else if (many) q.ids.items else &one;
        const groups: []const u32 = if (l.kind == .group) &one else &.{};
        const Goal = union(enum) { none, out, group: u32, item: u32 };
        var goal: Goal = .none;
        if (u.over(head)) goal = .out else if (hit) |x| switch (x.kind) {
            .group => if (p.canPut(groups, x.id)) {
                goal = .{ .group = x.id };
            },
            .item => if (std.mem.indexOfScalar(u32, ids, x.id) == null and p.canPut(groups, p.state.items[x.n].group)) {
                goal = .{ .item = x.id };
            },
            else => {},
        } else if (at[0] < area.x + area.w and at[1] > area.y and at[1] < area.y + area.h + 60 * s) {
            goal = .out;
        }
        const name = if (l.kind == .group) (if (p.group(l.id)) |g| g.name else "") else if (ids.len > 1) "parts" else if (p.item(l.id)) |n| p.state.items[n].name else "";
        var b: [260]u8 = undefined;
        var c: [160]u8 = undefined;
        const what = if (ids.len > 1) std.fmt.bufPrint(&c, "{d} parts", .{ids.len}) catch "" else name[0..@min(name.len, 100)];
        q.said = .{ .t = undefined, .n = 0, .y = if (goal == .none or goal == .out and !u.over(head)) null else if (goal == .out) head else .{ .x = area.x, .y = area.y + row * @floor((at[1] - area.y) / row), .w = area.w, .h = row } };
        const text = switch (goal) {
            .none => what,
            .out => std.fmt.bufPrint(&b, "{s}: out, to the top", .{what}) catch what,
            .group => |g| std.fmt.bufPrint(&b, "{s}: into {s}", .{ what, p.group(g).?.name }) catch what,
            .item => |i| std.fmt.bufPrint(&b, "{s}: together with {s}", .{ what, p.state.items[p.item(i).?].name }) catch what,
        };
        q.said.?.n = @min(text.len, q.said.?.t.len);
        @memcpy(q.said.?.t[0..q.said.?.n], text[0..q.said.?.n]);
        if (u.in.left) return;
        q.said = null;
        q.lifted = null;
        const done: anyerror!void = switch (goal) {
            .none => {},
            .out => p.putInto(ids, groups, null),
            .group => |g| blk: {
                q.open.put(app.a, g, {}) catch {};
                break :blk p.putInto(ids, groups, g);
            },
            .item => |i| if (p.putOnto(ids, groups, i)) |g| {
                q.open.put(app.a, g, {}) catch {};
            } else |e| e,
        };
        done catch app.say("Out of memory", .{}, true);
        q.list(app) catch {};
    }
    pub fn drawCarried(q: *const Items, app: *App) void {
        const x = q.said orelse return;
        const s = app.ui.s;
        if (x.y) |r| app.ui.c.round(r, 4 * s, theme.green, 0.35);
        app.label(app.ui.in.x + 14 * s, app.ui.in.y + 12 * s, x.t[0..x.n]);
    }
    fn line(q: *Items, app: *App, x: Row, z: Rect, free: bool) bool {
        const u = &app.ui;
        const s = u.s;
        const p = &app.project;
        const takes = !app.whole and x.item == app.item and switch (x.kind) {
            .datum => app.mode == .plane or app.mode == .tool and app.mode.tool.takesPlane(),
            .guide => app.mode == .tool and app.mode.tool.takesLine(),
            .body => app.moving(),
            .folder => true,
            else => false,
        };
        const over = (free or takes) and u.over(z);
        if (over) q.pointed = x;
        const left = z.x + 30 * s + @min(6, @as(f32, @floatFromInt(x.depth))) * 14 * s;
        const eye: Rect = .{ .x = z.x + 2 * s, .y = z.y, .w = 26 * s, .h = z.h };
        if (x.kind == .folder) {
            const open = q.unfolded(p.of(p.state.items[p.item(x.item) orelse return false].part), x.item);
            if (over) u.c.round(z, 4 * s, theme.raised, 1);
            arrow(u, left, z, open);
            u.c.textIn(.{ .x = left + 22 * s, .y = z.y, .w = z.x + z.w - left - 26 * s, .h = z.h }, 14 * s, "Construction", theme.dim);
            if (!over or !u.clicked(z)) return false;
            if (!q.folded.remove(x.item)) q.folded.put(app.a, x.item, {}) catch {};
            return true;
        }
        if (x.kind == .datum or x.kind == .guide) return q.aidLine(app, x, z, eye, left, over, takes and !free);
        if (x.kind == .sketch or x.kind == .body) return q.innerLine(app, x, z, eye, left, over, free);

        const group = x.kind == .group;
        var on = !group and q.on.items[x.n];
        var hidden = !group and p.state.items[x.n].hidden;
        if (group) {
            on = true;
            hidden = true;
            for (p.state.items, q.on.items) |i, o| if (p.inside(i.group, x.id)) {
                on = on and o;
                hidden = hidden and i.hidden;
            };
        }
        const lit = if (q.hot) |id| (if (p.item(id)) |n| q.isOver(app, x, n) else false) else false;
        if (on) u.c.round(z, 4 * s, theme.accent, 0.5) else if (over or lit) u.c.round(z, 4 * s, theme.raised, 1);
        ui.icon(&u.c, .eye, eye.x + 5 * s, eye.y + 5 * s, 16 * s, if (hidden) unseen else theme.text);
        const fold: Rect = .{ .x = left, .y = z.y, .w = 18 * s, .h = z.h };
        const name = if (group) p.state.groups[x.n].name else p.state.items[x.n].name;
        const linked = !group and p.copies(p.state.items[x.n].part) > 1;
        const loose = !group and isLoose(p, p.state.items[x.n].part);
        const held = if (group) null else p.holder(x.id);
        const color: u32 = if (hidden) theme.dim else theme.text;
        var at = left;
        if (x.more) {
            arrow(u, left, z, q.open.contains(x.id));
            at += 18 * s;
        }
        if (!group) {
            const paint: u32 = if (p.part(p.state.items[x.n].part).material) |v| v.color else 0xCDD1D7;
            if (loose) ui.icon(&u.c, .loose, at + s, z.y + 5 * s, 16 * s, paint) else u.c.round(.{ .x = at + 3 * s, .y = z.y + 7 * s, .w = 12 * s, .h = 12 * s }, 3 * s, paint, 1);
            at += 18 * s;
        }
        const room: Rect = .{ .x = at + 4 * s, .y = z.y, .w = z.x + z.w - at - (8 + @as(f32, if (linked) 18 else 0) + @as(f32, if (held != null) 18 else 0)) * s, .h = z.h };
        if (group) u.c.boldIn(room, 14 * s, name, color) else u.c.textIn(room, 14 * s, name, color);
        if (linked) ui.icon(&u.c, .link, z.x + z.w - 20 * s, z.y + 6 * s, 14 * s, theme.dim);
        if (held) |j| ui.icon(&u.c, if (j.kind == .fixed) .fix else .joint, z.x + z.w - @as(f32, if (linked) 38 else 20) * s, z.y + 6 * s, 14 * s, theme.dim);
        if (over and loose) app.label(z.x + z.w + 10 * s, z.y, "Loose triangles: for reference, not to edit") else if (over and u.c.width(14 * s, name) > room.w) app.label(z.x + z.w + 10 * s, z.y, name);
        const tap: ?Lifted = if (q.tapped) |t| (if (t.id == x.id and t.kind == x.kind) t else null) else null;
        const marks = u.over(eye) or x.more and u.over(fold);
        if (!free or !(if (marks) u.clicked(z) else over and tap != null)) return false;
        const double = tap != null and tap.?.double;
        if (marks) {
            q.lifted = null;
            q.tapped = null;
        }
        if (u.over(eye)) {
            const ids = if (group) p.members(app.a, x.id) catch return true else app.a.dupe(u32, &.{x.id}) catch return true;
            defer app.a.free(ids);
            p.hide(ids, !hidden) catch app.say("Out of memory", .{}, true);
        } else if (marks or group and (double or !app.whole)) {
            if (!q.open.remove(x.id)) q.open.put(app.a, x.id, {}) catch {};
        } else if (group) {
            q.chooseGroup(app, x.id, u.in.ctrl or u.in.shift);
        } else if (!app.whole and app.item == x.id) {
            app.showWhole();
        } else if (double or !app.whole) {
            app.openPart(x.id);
        } else {
            q.choose(app, x.id, u.in.ctrl or u.in.shift);
            q.spot = null;
        }
        return true;
    }
    fn arrow(u: *ui.Ui, left: f32, z: Rect, open: bool) void {
        const c: m.V2 = .{ left + 8 * u.s, z.y + z.h / 2 };
        const d: m.V2 = .{ 4 * u.s, 4 * u.s };
        u.c.triangle(if (open) .{ c + d * m.V2{ -1, -0.6 }, c + d * m.V2{ 1, -0.6 }, c + d * m.V2{ 0, 0.8 } } else .{ c + d * m.V2{ -0.6, -1 }, c + d * m.V2{ 0.8, 0 }, c + d * m.V2{ -0.6, 1 } }, theme.dim, 1);
    }
    fn aidLine(q: *Items, app: *App, x: Row, z: Rect, eye: Rect, left: f32, over: bool, takes: bool) bool {
        const u = &app.ui;
        const s = u.s;
        const here = !app.whole and app.item == x.item;
        const d = app.project.of(app.project.state.items[app.project.item(x.item) orelse return false].part);
        const f = d.features[x.n];
        const plane = x.kind == .datum;
        const on = here and app.mode == .model and app.feature == x.n and (plane or q.mark != null and q.mark.?.id == x.id and q.mark.?.e == x.e);
        if (on) u.c.round(z, 4 * s, theme.accent, 0.5) else if (over or here and plane and app.hot_datum == x.n) u.c.round(z, 4 * s, theme.raised, 1);
        const shown = !f.off and (f.show orelse true);
        if (plane) ui.icon(&u.c, .eye, eye.x + 5 * s, eye.y + 5 * s, 16 * s, if (shown) theme.text else unseen);
        ui.icon(&u.c, if (plane) .plane else .guide, left + 1 * s, z.y + 5 * s, 16 * s, if (f.problem.len > 0) theme.orange else theme.dim);
        var b: [160]u8 = undefined;
        const name = if (plane) f.name else blk: {
            var n: usize = 0;
            for (f.kind.sketch.entities[0 .. x.e + 1], 0..) |e, i| n += @intFromBool(e == .line and f.kind.sketch.guide(i));
            break :blk std.fmt.bufPrint(&b, "Line {d}, {s}", .{ n, f.name }) catch f.name;
        };
        const room: Rect = .{ .x = left + 22 * s, .y = z.y, .w = z.x + z.w - left - 26 * s, .h = z.h };
        u.c.textIn(room, 14 * s, name, if (f.off) theme.dim else theme.text);
        if (over and u.c.width(14 * s, name) > room.w) app.label(z.x + z.w + 10 * s, z.y, name);
        if (!over or !u.clicked(z)) return false;
        if (takes) {
            if (app.mode == .plane) app.sketchOnDatum(x.n) else if (plane) app.mode.tool.takeChip(app, x.n) else app.mode.tool.takeLine(app, x.n, x.e);
            return true;
        }
        if (plane and u.over(eye)) {
            d.reveal(x.n, !shown) catch app.say("Out of memory", .{}, true);
            return true;
        }
        if (!here) app.openPart(x.item);
        if (u.in.double) app.edit(x.n) else app.findSketch(x.id);
        q.mark = if (plane) null else .{ .id = x.id, .e = x.e };
        return true;
    }
    fn innerLine(q: *Items, app: *App, x: Row, z: Rect, eye: Rect, left: f32, over: bool, free: bool) bool {
        const u = &app.ui;
        const s = u.s;
        const here = !app.whole and app.item == x.item;
        const d = app.project.of(app.project.state.items[app.project.item(x.item) orelse return false].part);
        const sketch = x.kind == .sketch;
        var on = false;
        var lit = over;
        if (here) if (sketch) {
            on = app.feature == x.n;
            if (app.hot_region) |r| lit = lit or r.feature == x.n;
        } else if (app.shownMesh()) |g| {
            if (app.moving()) on = app.mode.tool.holds(g, x.n);
            for (app.faces.items) |f| {
                if (f >= g.face_count or k.partOf(g, f) != x.n) continue;
                on = on or app.bodies;
                lit = true;
            }
            if (app.hot_face) |f| lit = lit or f < g.face_count and k.partOf(g, f) == x.n;
        };
        if (on) u.c.round(z, 4 * s, theme.accent, 0.5) else if (lit) u.c.round(z, 4 * s, theme.raised, 1);
        var b: [32]u8 = undefined;
        const name = if (sketch) d.features[x.n].name else std.fmt.bufPrint(&b, "Body {d}", .{x.n + 1}) catch return false;
        const shown = sketch and !d.features[x.n].off and (d.features[x.n].show orelse !d.used(x.id));
        if (sketch) ui.icon(&u.c, .eye, eye.x + 5 * s, eye.y + 5 * s, 16 * s, if (shown) theme.text else unseen);
        ui.icon(&u.c, if (sketch) .sketch else .cube, left + 1 * s, z.y + 5 * s, 16 * s, if (sketch and d.features[x.n].problem.len > 0) theme.orange else theme.dim);
        const room: Rect = .{ .x = left + 22 * s, .y = z.y, .w = z.x + z.w - left - 26 * s, .h = z.h };
        u.c.textIn(room, 14 * s, name, if (sketch and d.features[x.n].off) theme.dim else theme.text);
        if (over and u.c.width(14 * s, name) > room.w) app.label(z.x + z.w + 10 * s, z.y, name);
        if (!free and (sketch or !over) or !u.clicked(z)) return false;
        if (sketch and u.over(eye)) {
            d.reveal(x.n, !shown) catch app.say("Out of memory", .{}, true);
            return true;
        }
        const add = u.in.ctrl or u.in.shift;
        q.mark = null;
        if (!here) app.openPart(x.item);
        if (!sketch) app.findBody(x.n, add) else if (u.in.double) app.edit(x.n) else app.findSketch(x.id);
        return true;
    }

    fn middle(app: *const App, part: u32) V3 {
        const g = (app.project.of(part).solid() orelse return .{ 0, 0, 0 }).mesh() catch return .{ 0, 0, 0 };
        return m.scale(@as(V3, g.lo) + @as(V3, g.hi), 0.5);
    }
    pub fn panel(q: *Items, app: *App, p: *App.Panel) void {
        const u = &app.ui;
        const j = &app.project;
        if (q.ids.items.len == 0) {
            p.title("Assembly");
            p.value("Parts", "{d}", .{j.state.parts.len});
            p.value("Placed", "{d}", .{j.state.items.len});
            p.note("Click a face of a part to work on it, or a part in the list to place it.");
            const h = p.halves(32);
            if (u.button(h[0], "Add a part", .main)) return app.dialog(.part);
            if (u.button(h[1], "New part", .plain)) return app.newPart();
            return;
        }
        const chosen = q.chosenGroup(app);
        if (chosen) |g| {
            if (q.named != g or u.focus != 1201) {
                q.name.set(j.group(g).?.name);
                q.named = g;
            }
            if (u.textField(1201, p.row(30), &q.name)) if (q.name.n > 0) j.call(g, q.name.get(), tagOf(app, g)) catch {};
            p.value("Parts", "{d}", .{q.ids.items.len});
            if (u.button(p.row(30), "Ungroup", .plain)) {
                j.unbind(g) catch app.say("Out of memory", .{}, true);
                return;
            }
        } else if (q.ids.items.len > 1) {
            var b: [40]u8 = undefined;
            p.title(std.fmt.bufPrint(&b, "{d} parts", .{q.ids.items.len}) catch "");
            if (u.button(p.row(30), "Group", .plain)) {
                const g = j.bind(q.ids.items) catch return app.say("Out of memory", .{}, true);
                q.open.put(app.a, g, {}) catch {};
                q.group = g;
                return;
            }
        } else {
            const n = j.item(q.ids.items[0]) orelse return;
            const i = j.state.items[n];
            if (q.named != i.id or u.focus != 1200) {
                q.name.set(i.name);
                q.named = i.id;
            }
            if (u.textField(1200, p.row(30), &q.name)) {
                var o = i;
                o.name = q.name.get();
                if (o.name.len > 0) j.setItem(n, o, tagOf(app, i.id)) catch {};
            }
            const copies = j.copies(i.part);
            if (copies > 1) p.value("Linked copies", "{d}", .{copies});
            if (app.propsOf(i.part)) |v| if (j.part(i.part).material) |x| p.value("Mass", "{d:.2} g", .{v.volume * x.density / 1000});
            const bodies = j.of(i.part).bodyCount();
            if (bodies > 1) p.value("Bodies", "{d}", .{bodies});
            var at = i.at;
            if (j.mover(q.ids.items) == null and p.place(1210, &at, middle(app, i.part))) j.setPlace(n, at, tagOf(app, i.id)) catch {};
            const loose = isLoose(j, i.part);
            if (loose) p.note("Loose triangles, for reference: place it and work beside it. It can't be cut or drilled.");
            if (!loose and q.flat(app)) {
                p.caption("The face you clicked:");
                const w = p.halves(30);
                if (u.button(w[0], "Sketch  (S)", .main)) return bar.hurry(app, .sketch);
                if (u.button(w[1], "Extrude  (E)", .plain)) return bar.hurry(app, .extrude);
            }
            if (u.button(p.row(32), "Open the part", if (loose or q.flat(app)) .plain else .main)) return app.openPart(i.id);
        }
        if (j.mover(q.ids.items) == null and q.ids.items.len > 1) q.several(app, p);
        p.step();
        const held = j.mover(q.ids.items) orelse if (q.ids.items.len == 1) j.holder(q.ids.items[0]) else null;
        if (held) |x| if (jointPanel(app, p, x)) return;
        const h = p.halves(30);
        if (u.button(h[0], "Snap  (J)", .plain)) return app.startSnap(null);
        if (u.button(h[1], "Joint  (K)", .plain)) return app.startSnap(.hinge);
        if (u.button(p.row(30), "Material", .plain)) return app.startMaterial();
        const g = p.halves(30);
        if (u.button(g[0], "Linked copy", .plain)) return app.duplicate(true);
        if (u.button(g[1], "Own copy", .plain)) return app.duplicate(false);
        if (app.spreadable() != null) if (u.button(p.row(30), "Bodies to parts", .plain)) return app.spread();
        if (app.linkedItem() != null) if (u.button(p.row(30), "Make independent", .plain)) return app.separate();
        const w = p.halves(30);
        const seen = for (j.state.items) |i| {
            if (!i.hidden and q.has(i.id)) break true;
        } else false;
        if (u.button(w[0], if (seen) "Hide" else "Show", .plain)) j.hide(q.ids.items, seen) catch {};
        if (u.button(w[1], "Delete", .danger)) app.removeItems();
    }
};

pub fn tagOf(app: *const App, id: u32) u64 {
    const f: u64 = app.ui.focus;
    return if (f == 0) 0 else f << 32 | id;
}

fn limits(p: *App.Panel, id: u32, unit: []const u8, v: f64, lo: *?f64, hi: *?f64) bool {
    var on = lo.* != null or hi.* != null;
    var changed = p.check("Limits", &on);
    if (changed) {
        const room: f64 = if (unit.len == 2 and unit[0] != 'm') 90 else 50;
        lo.* = if (on) @min(v, 0) else null;
        hi.* = if (on) @max(v, room) else null;
    }
    if (!on) return changed;
    var a = lo.* orelse 0;
    var b = hi.* orelse 0;
    changed = p.number(id, "From", &a, unit) or changed;
    changed = p.number(id + 1, "To", &b, unit) or changed;
    if (changed) {
        lo.* = a;
        hi.* = b;
    }
    return changed;
}
fn jointPanel(app: *App, p: *App.Panel, x: joints.Joint) bool {
    const j = &app.project;
    const u = &app.ui;
    var b: [160]u8 = undefined;
    const base = j.state.items[j.item(x.b) orelse return false].name;
    p.caption(std.fmt.bufPrint(&b, "{s} {s}", .{ switch (x.kind) {
        .hinge => "Turns on",
        .slider => "Slides on",
        .fixed => "Fixed to",
    }, base }) catch "");
    if (x.kind != .fixed) {
        const unit: []const u8 = if (x.kind == .hinge) "°" else "mm";
        var to = x;
        var changed = p.number(1220, if (x.kind == .hinge) "Angle" else "Distance", &to.v, unit);
        changed = limits(p, 1221, unit, x.v, &to.lo, &to.hi) or changed;
        if (changed) j.setJoint(to, tagOf(app, x.id)) catch {};
    }
    if (!u.button(p.row(30), "Take apart", .plain)) return false;
    j.unjoin(x.id) catch app.say("Out of memory", .{}, true);
    return true;
}

const Pin = struct { item: u32, f: m.Frame, flat: bool, center: bool, pick: inspect.Pick };
pub const Snap = struct {
    a: ?Pin = null,
    b: ?Pin = null,
    hot: ?inspect.Pick = null,
    flip: bool = false,
    gap: f64 = 0,
    turn: f64 = 0,
    ids: std.ArrayListUnmanaged(u32) = .empty,
    with: std.ArrayListUnmanaged(u32) = .empty,
    by: m.Place = .{},
    joint: ?joints.Kind = null,
    put: bool = true,
    v: f64 = 0,
    lo: ?f64 = null,
    hi: ?f64 = null,

    pub fn deinit(q: *Snap, a: std.mem.Allocator) void {
        q.ids.deinit(a);
        q.with.deinit(a);
    }
    fn aligned(q: *const Snap) bool {
        const a = q.a.?.f;
        const b = q.b.?.f;
        const d = a.o - b.o;
        return @abs(m.dot(a.n, b.n)) > 0.99999 and (q.joint == .slider or m.len(d - m.scale(b.n, m.dot(d, b.n))) < 0.05);
    }
    fn axis(q: *const Snap) m.Frame {
        return if (q.put or q.aligned()) q.b.?.f else q.a.?.f;
    }
    pub fn shift(q: *const Snap) m.Place {
        const kind = q.joint orelse return q.by;
        if (q.b == null) return .{};
        const f = q.axis();
        return q.by.then(joints.Joint.motion(kind, f.o, f.n, q.v));
    }
    pub fn finish(q: *Snap, app: *App) !void {
        const b = q.b orelse return;
        const kind = q.joint orelse return app.project.setPlaces(q.ids.items, q.by, 0);
        const f = q.axis();
        try app.project.join(q.with.items, q.a.?.item, b.item, q.by, .{ .kind = kind, .o = f.o, .d = f.n, .v = q.v, .lo = q.lo, .hi = q.hi });
        app.say("{s}", .{switch (kind) {
            .hinge => "Joined. Drag the ring to turn it",
            .slider => "Joined. Drag the arrow to slide it",
            .fixed => "Joined. The parts move together now",
        }}, false);
    }

    fn pinOf(app: *const App, p: inspect.Pick) ?Pin {
        const g = app.shownMesh() orelse return null;
        const o = app.scene.owner(p.spot) orelse return null;
        const id = app.project.state.items[o.item].id;
        if (p.spot.edge) {
            const e = g.edges[p.spot.i];
            if (e.kind == k.c.CZ_CIRCLE) return .{ .item = id, .f = .{ .o = e.center, .n = e.axis }, .flat = false, .center = true, .pick = p };
            const f = doc.axisOfEdge(g, p.spot.i) orelse return null;
            return .{ .item = id, .f = .{ .o = k.middleOf(g, p.spot.i), .n = f.n }, .flat = false, .center = false, .pick = p };
        }
        const f = g.faces[p.spot.i];
        if (f.kind == k.c.CZ_PLANE) return .{ .item = id, .f = .{ .o = f.center, .n = f.normal }, .flat = true, .center = true, .pick = p };
        if (f.kind != k.c.CZ_CYLINDER) for (g.edges[0..g.edge_count]) |e| if (e.kind == k.c.CZ_CIRCLE and (e.faces[0] == p.spot.i or e.faces[1] == p.spot.i)) return .{ .item = id, .f = .{ .o = e.center, .n = e.axis }, .flat = false, .center = true, .pick = p };
        if (f.kind == k.c.CZ_CYLINDER) return .{ .item = id, .f = .{ .o = f.point + m.scale(f.normal, m.dot(f.center - @as(V3, f.point), f.normal)), .n = f.normal }, .flat = false, .center = false, .pick = p };
        return null;
    }
    pub fn hover(q: *Snap, app: *App) void {
        q.hot = null;
        const p = inspect.under(app, true) orelse return;
        const pin = pinOf(app, p) orelse return;
        if (q.a != null and q.b == null and std.mem.indexOfScalar(u32, q.ids.items, pin.item) != null) return;
        q.hot = p;
    }
    pub fn click(q: *Snap, app: *App) void {
        const p = pinOf(app, q.hot orelse return) orelse return;
        if (q.a == null or q.b != null) {
            q.a = p;
            q.b = null;
            q.by = .{};
            q.gap = 0;
            q.turn = 0;
            q.flip = false;
            q.v = 0;
            q.ids.clearRetainingCapacity();
            q.with.clearRetainingCapacity();
            if (app.items.has(p.item)) q.with.appendSlice(app.a, app.items.ids.items) catch {} else q.with.append(app.a, p.item) catch {};
            const all = app.project.joined(app.a, q.with.items) catch return;
            defer app.a.free(all);
            q.ids.appendSlice(app.a, all) catch {};
            return;
        }
        q.b = p;
        q.put = q.joint == null or !q.aligned();
        q.solve();
        app.ui.want = if (q.joint == null) 1300 else 1302;
    }
    fn solve(q: *Snap) void {
        const a = q.a orelse return;
        const b = q.b orelse return;
        q.by = .{};
        if (!q.put) return;
        const facing = a.flat and b.flat;
        var to = if (facing or m.dot(a.f.n, b.f.n) < 0) -b.f.n else b.f.n;
        const out = if (facing) b.f.n else to;
        if (q.flip) to = -to;
        const turn = m.Place.onto(a.f.n, to, a.f.o).then(m.Place.turning(a.f.o, to, std.math.degreesToRadians(q.turn)));
        var d = b.f.o - a.f.o;
        if (!(a.center and b.center)) d -= m.scale(to, m.dot(d, to));
        q.by = turn.then(m.Place.moving(d + m.scale(out, q.gap)));
    }
    pub fn panel(q: *Snap, _: *App, p: *App.Panel) void {
        p.title(if (q.joint == null) "Snap" else "Joint");
        if (q.joint) |*kind| {
            var at: usize = @intFromEnum(kind.*);
            if (p.app.ui.choice(p.row(28), &.{ "Rotor", "Slider", "Fixed" }, &at)) {
                kind.* = @enumFromInt(at);
                q.v = 0;
                q.lo = null;
                q.hi = null;
                q.solve();
            }
        }
        p.note(if (q.a == null) (if (q.joint == null) "Click a face, a hole, or an edge of the part to move." else if (q.joint == .slider) "Click the part that will slide: an edge along the way, or a face." else "Click the part that will move: a hole, a round edge, or a face.") else if (q.b == null) (if (q.joint == null) "Now click where it goes, on another part." else "Now click the matching place on the part that holds it.") else "Click again to start over with another pair.");
        if (q.b != null) {
            var changed = false;
            if (q.joint) |kind| {
                const unit: []const u8 = if (kind == .hinge) "°" else "mm";
                if (kind != .fixed) {
                    _ = p.number(1302, if (kind == .hinge) "Angle" else "Distance", &q.v, unit);
                    _ = limits(p, 1303, unit, q.v, &q.lo, &q.hi);
                    q.v = joints.clamp(q.v, q.lo, q.hi);
                }
                changed = p.check("Move the part into place", &q.put);
            }
            if (q.put) {
                changed = p.number(1300, "Gap", &q.gap, "mm") or changed;
                if (q.joint == null) changed = p.number(1301, "Turn", &q.turn, "°") or changed;
                changed = p.check("The other way around", &q.flip) or changed;
            }
            if (changed) q.solve();
        }
        p.okCancel("OK");
    }
    pub fn draw(q: *Snap, app: *App) void {
        if (q.a) |a| inspect.light(app, a.pick, theme.orange);
        if (q.b) |b| inspect.light(app, b.pick, theme.green);
        if (q.hot) |h| inspect.light(app, h, theme.accent);
    }
};

fn isLoose(p: anytype, part: u32) bool {
    return (p.of(part).solid() orelse return false).loose() != null;
}
const swatches = [_]u32{ 0xF0F0EC, 0xCDD1D7, 0x8E959E, 0x34383D, 0xC8453C, 0xE8963A, 0xE8CF4A, 0x4FA35C, 0x3F7FC4, 0x7B57B2 };
pub fn materialPanel(app: *App, p: *App.Panel) void {
    const u = &app.ui;
    const s = u.s;
    const id = app.materialPart() orelse return app.leave();
    const part = app.project.part(id);
    p.title("Material");
    const n = app.project.copies(id);
    if (n > 1) p.note("All its linked copies change together.");
    var to: ?project.Material = part.material;
    var changed = false;
    const none = p.row(24);
    if (choiceRow(u, none, "As in the file", null, part.material == null)) {
        to = null;
        changed = true;
    }
    p.y -= 6 * s;
    for (project.materials) |x| {
        const r = p.row(24);
        p.y -= 6 * s;
        if (choiceRow(u, r, x.name, x.color, if (part.material) |now| std.mem.eql(u8, now.name, x.name) else false)) {
            to = x;
            changed = true;
        }
    }
    p.y += 8 * s;
    if (to) |*x| {
        changed = p.number(1400, "Density", &x.density, "g/cm³") or changed;
        const r = p.row(22);
        const w = r.w / @as(f32, swatches.len);
        for (swatches, 0..) |c, i| {
            const z: Rect = .{ .x = r.x + w * @as(f32, @floatFromInt(i)), .y = r.y, .w = w - 4 * s, .h = r.h };
            if (x.color == c or u.over(z)) u.c.round(z.inset(-2 * s), 6 * s, if (x.color == c) theme.accent else theme.dim, 1);
            u.c.round(z, 4 * s, c, 1);
            if (u.clicked(z)) {
                x.color = c;
                changed = true;
            }
        }
        if (app.propsOf(id)) |v| p.value("Mass", "{d:.2} g", .{v.volume * x.density / 1000});
    }
    if (changed) {
        if (app.items.ids.items.len > 1 and app.whole) {
            for (app.items.ids.items) |i| if (app.project.item(i)) |at| app.project.setMaterial(app.project.state.items[at].part, to, 0) catch {};
        } else app.project.setMaterial(id, to, tagOf(app, id)) catch {};
        app.seen = null;
    }
    if (u.button(p.row(32), "Done", .main)) app.leave();
}
fn choiceRow(u: *ui.Ui, r: Rect, name: []const u8, color: ?u32, on: bool) bool {
    const s = u.s;
    if (on) u.c.round(r, 4 * s, theme.accent, 0.5) else if (u.over(r)) u.c.round(r, 4 * s, theme.raised, 1);
    if (color) |c| u.c.round(.{ .x = r.x + 6 * s, .y = r.y + 5 * s, .w = 14 * s, .h = 14 * s }, 3 * s, c, 1);
    u.c.textIn(.{ .x = r.x + 28 * s, .y = r.y, .w = r.w - 28 * s, .h = r.h }, 14 * s, name, theme.text);
    return u.clicked(r);
}

pub fn clashPanel(app: *App, p: *App.Panel) void {
    const u = &app.ui;
    const s = u.s;
    const all = app.clashes.items;
    p.title("Overlaps");
    if (all.len == 0) p.note("No parts overlap.") else {
        var b: [60]u8 = undefined;
        p.caption(std.fmt.bufPrint(&b, "{d} {s} space, in mm³:", .{ all.len, if (all.len == 1) "pair shares" else "pairs share" }) catch "");
    }
    for (all[0..@min(all.len, 12)], 0..) |c, n| {
        const r = p.row(24);
        p.y -= 4 * s;
        if (app.clash == n) u.c.round(r, 4 * s, theme.accent, 0.5) else if (u.over(r)) u.c.round(r, 4 * s, theme.raised, 1);
        const x = app.project.item(c.a) orelse continue;
        const y = app.project.item(c.b) orelse continue;
        var b: [200]u8 = undefined;
        var v: [40]u8 = undefined;
        const t = m.show(&v, c.volume);
        const w = u.c.width(13 * s, t) + 8 * s;
        u.c.textIn(.{ .x = r.x + 6 * s, .y = r.y, .w = r.w - w - 10 * s, .h = r.h }, 13 * s, std.fmt.bufPrint(&b, "{s} + {s}", .{ app.project.state.items[x].name, app.project.state.items[y].name }) catch "", theme.text);
        u.c.textIn(.{ .x = r.x + r.w - w, .y = r.y, .w = w, .h = r.h }, 13 * s, t, theme.orange);
        if (u.clicked(r)) app.clash = n;
    }
    if (all.len > 12) p.caption("and more, all smaller");
    p.y += 6 * s;
    if (u.button(p.row(32), "Done", .main)) app.leave();
}
