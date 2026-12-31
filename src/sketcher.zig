const std = @import("std");
const m = @import("math.zig");
const k = @import("kernel.zig");
const sk = @import("sketch.zig");
const doc = @import("doc.zig");
const ui = @import("ui.zig");
const solver = @import("solver.zig");
const shaping = @import("shaping.zig");
const drawing = @import("drawing.zig");
const pick = @import("pick.zig");
const App = @import("app.zig").App;
const V2 = m.V2;
const Ref = solver.Ref;
const Rule = solver.Rule;
const Key = ui.Key;
const theme = ui.theme;

const blue = 0x1E6FD0;
const settled_color = 0x17805A;

pub const Cmd = enum {
    line,
    rect,
    circle,
    arc,
    slot,
    centered,
    polygon,
    gear,
    drawing,
    select,
    trim,
    offset,
    corner,
    mirror,
    guide,
    size,
    together,
    flat,
    upright,
    parallel,
    square,
    equal,
    tangent,
    middle,
    symmetric,
    fix,
    loosen,

    fn draws(c: Cmd) bool {
        return switch (c) {
            .line, .rect, .centered, .circle, .arc, .slot, .polygon, .gear => true,
            else => false,
        };
    }
    fn ties(c: Cmd) bool {
        return switch (c) {
            .together, .flat, .upright, .parallel, .square, .equal, .tangent, .middle, .symmetric, .fix => true,
            else => false,
        };
    }
};
pub const Group = struct { name: []const u8, all: []const Cmd };
pub const groups = [_]Group{
    .{ .name = "Draw", .all = &.{ .rect, .centered, .line, .circle, .arc, .slot, .polygon, .gear, .drawing } },
    .{ .name = "Change", .all = &.{ .select, .trim, .corner, .offset, .mirror, .guide } },
    .{ .name = "Constrain", .all = &.{ .size, .together, .flat, .upright, .parallel, .square, .equal, .tangent, .middle, .symmetric, .fix, .loosen } },
};
const Look = struct { name: []const u8, icon: ui.Icon, key: []const u8 = "" };

const Drag = union(enum) { none, handle: struct { entity: usize, at: usize }, move: struct { entity: usize, last: V2 }, radius: usize, label: usize };
const Snap = struct { p: V2, exact: bool = false, ref: ?Ref = null, middle: bool = false, beside: ?usize = null };
const Moment = struct { set: shaping.Set, outline: bool };

pub const Sketcher = struct {
    a: std.mem.Allocator,
    index: ?usize,
    plane: doc.Plane,
    frame: m.Frame,
    set: shaping.Set,
    past: std.ArrayListUnmanaged(Moment) = .empty,
    future: std.ArrayListUnmanaged(Moment) = .empty,
    outline: bool = false,
    beyond: []k.Curve = &.{},
    part: []k.Curve = &.{},
    spots: std.ArrayListUnmanaged(V2) = .empty,
    regions: ?*k.Shape = null,
    changed: bool = false,
    settled: std.ArrayListUnmanaged(bool) = .empty,
    free: usize = 0,
    edits: u64 = 0,

    tool: Cmd = .select,
    guiding: bool = false,
    points: [3]Snap = undefined,
    count: usize = 0,
    chain: V2 = .{ 0, 0 },
    locked: [2]bool = .{ false, false },
    sizes: [2]f64 = .{ 0, 0 },
    chosen: std.ArrayListUnmanaged(Ref) = .empty,
    hot: ?Ref = null,
    drag: Drag = .none,
    kept: ?Moment = null,
    apart: std.ArrayListUnmanaged(Ref) = .empty,
    snap: ?Snap = null,
    editing: ?usize = null,
    radius: f64 = 3,
    distance: f64 = 3,
    sides: f64 = 6,
    teeth: f64 = 20,
    module: f64 = 1,
    bore: f64 = 5,
    held: bool = false,
    axis: bool = false,

    pub fn init(app: *App, index: ?usize, s: doc.Sketch, frame: m.Frame) !Sketcher {
        var q: Sketcher = .{ .a = app.a, .index = index, .plane = s.plane, .frame = frame, .outline = s.outline, .set = .{ .a = app.a } };
        errdefer q.deinit();
        q.tool = if (s.entities.len == 0) .rect else .select;
        for (s.entities, 0..) |e, i| _ = try q.set.add(e, s.guide(i));
        try q.set.rules.appendSlice(q.a, s.rules);
        if (q.solid(app)) |b| {
            const g = try b.mesh();
            q.part = try sk.outline(g, frame, q.a);
            for (q.part) |c| {
                const p: V2 = c.p;
                try q.spots.append(q.a, p);
                if (c.kind == k.c.CZ_CIRCLE) continue;
                try q.spots.append(q.a, c.q);
                if (c.kind == k.c.CZ_LINE) try q.spots.append(q.a, m.scale2(p + @as(V2, c.q), 0.5));
            }
            for (g.edges[0..g.edge_count]) |e| if (e.kind == k.c.CZ_CIRCLE and @abs(frame.height(e.center)) < 1e-3) try q.spots.append(q.a, frame.of(e.center));
        }
        if (app.around_mesh) |g| q.beyond = try sk.outline(g, frame, q.a);
        q.refresh(app);
        return q;
    }
    fn besideSnap(q: *const Sketcher, app: *App, raw: V2, best: *Snap, d: *f64) void {
        const g = app.around_mesh orelse return;
        if (!app.still or !(q.tool.draws() or q.drag == .handle)) return;
        const Try = struct {
            fn at(o: *Snap, dist: *f64, p: V2, r: V2, i: usize) void {
                const l = m.dist2(p, r);
                if (l >= dist.* - 1e-6) return;
                dist.* = l;
                o.* = .{ .p = p, .exact = true, .beside = i };
            }
        };
        if (app.centerBeside(q.frame, raw, d.*)) |c| Try.at(best, d, c.p, raw, c.edge);
        const i = pick.edgeThrough(g, app.cam, app.ui.in.x, app.ui.in.y, 9 * app.ui.s) orelse return;
        const e = g.edges[i];
        for ([_]usize{ 0, @intCast(e.count - 1) }) |n| Try.at(best, d, q.frame.of(k.lineOf(g, e, n)), raw, i);
        Try.at(best, d, q.frame.of(k.middleOf(g, i)), raw, i);
    }
    pub fn boxed(q: *Sketcher, app: *App, r: pick.Area, add: bool) void {
        if (!add) q.chosen.clearRetainingCapacity();
        q.stop();
        q.tool = .select;
        var c: std.ArrayListUnmanaged(k.Curve) = .empty;
        defer c.deinit(q.a);
        for (q.set.entities.items, 0..) |e, i| {
            c.clearRetainingCapacity();
            e.curves(&c, q.a) catch return;
            var some = false;
            var every = true;
            for (c.items) |x| {
                const arc = if (x.kind == k.c.CZ_LINE) null else sk.arcOf(x);
                const n: usize = if (arc == null) 1 else 24;
                var from = app.cam.project(q.frame.at(if (arc) |a| a.at(0) else x.p));
                for (1..n + 1) |j| {
                    const t = @as(f64, @floatFromInt(j)) / @as(f64, @floatFromInt(n));
                    const to = app.cam.project(q.frame.at(if (arc) |a| a.at(t) else x.q));
                    defer from = to;
                    some = some or r.crossed(from, to);
                    every = every and r.has(from) and r.has(to);
                }
            }
            const ref: Ref = .{ .e = @intCast(i), .at = solver.curve };
            if ((if (r.touch) some else every) and q.has(ref) == null) q.chosen.append(q.a, ref) catch {};
        }
    }
    pub fn deinit(q: *Sketcher) void {
        for ([_]*std.ArrayListUnmanaged(Moment){ &q.past, &q.future }) |l| {
            for (l.items) |*h| h.set.deinit();
            l.deinit(q.a);
        }
        if (q.kept) |*h| h.set.deinit();
        q.set.deinit();
        q.spots.deinit(q.a);
        q.settled.deinit(q.a);
        q.chosen.deinit(q.a);
        q.apart.deinit(q.a);
        q.a.free(q.part);
        q.a.free(q.beyond);
        if (q.regions) |r| r.drop();
    }
    pub fn solid(q: *const Sketcher, app: *App) ?*k.Shape {
        return app.doc.before(q.index orelse app.doc.features.len);
    }
    pub fn result(q: *const Sketcher) doc.Sketch {
        return .{ .plane = q.plane, .entities = q.set.entities.items, .outline = q.outline, .guides = q.set.guides.items, .rules = q.set.rules.items };
    }
    pub fn draft(q: *const Sketcher, app: *App, a: std.mem.Allocator) ![]const doc.Feature {
        const now = q.result();
        const kind: doc.Kind = .{ .sketch = .{ .plane = now.plane, .entities = try a.dupe(sk.Entity, now.entities), .outline = now.outline, .guides = try a.dupe(bool, now.guides), .rules = try a.dupe(Rule, now.rules) } };
        const was = app.doc.features;
        const all = try a.alloc(doc.Feature, @max(was.len, (q.index orelse was.len) + 1));
        @memcpy(all[0..was.len], was);
        if (q.index) |i| all[i].kind = kind else all[was.len] = .{ .id = app.doc.next, .name = "Sketch", .kind = kind };
        return all;
    }
    fn refresh(q: *Sketcher, app: *App) void {
        q.edits += 1;
        if (q.regions) |r| r.drop();
        q.regions = app.doc.regionsOf(q.result(), q.frame, q.solid(app)) catch null;
        const n = q.set.entities.items.len;
        q.settled.resize(q.a, n) catch return;
        @memset(q.settled.items, false);
        if (q.set.settle(null)) |s| q.free = s.free else |_| return;
        solver.settled(q.a, q.set.entities.items, q.set.rules.items, q.settled.items) catch {};
    }

    fn moment(q: *Sketcher) !Moment {
        return .{ .set = try q.set.clone(), .outline = q.outline };
    }
    fn remember(q: *Sketcher) void {
        const now = q.moment() catch return;
        q.push(now);
    }
    fn push(q: *Sketcher, now: Moment) void {
        var h = now;
        q.past.append(q.a, h) catch return h.set.deinit();
        for (q.future.items) |*f| f.set.deinit();
        q.future.clearRetainingCapacity();
        q.changed = true;
    }
    fn restore(q: *Sketcher, to: Moment) void {
        q.set.deinit();
        q.set = to.set;
        q.outline = to.outline;
        q.chosen.clearRetainingCapacity();
        q.hot = null;
        q.editing = null;
    }
    fn revert(q: *Sketcher) void {
        q.restore(q.past.pop() orelse return);
    }
    pub fn undo(q: *Sketcher, app: *App, back: bool) void {
        if (back and q.count > 0) return q.stop();
        const from = if (back) &q.past else &q.future;
        const to = if (back) &q.future else &q.past;
        if (from.items.len == 0) return;
        var now = q.moment() catch return;
        to.append(q.a, now) catch return now.set.deinit();
        q.restore(from.pop().?);
        q.changed = true;
        q.refresh(app);
    }
    pub fn canUndo(q: *const Sketcher, back: bool) bool {
        return if (back) q.past.items.len > 0 or q.count > 0 else q.future.items.len > 0;
    }
    fn attempt(q: *Sketcher, app: *App, done: anyerror!void) bool {
        if (done) |_| {
            q.refresh(app);
            return true;
        } else |e| {
            q.revert();
            q.refresh(app);
            app.say("{s}", .{switch (e) {
                error.Known => "The sketch already has this",
                error.Clash => "This does not fit the other sizes and constraints",
                error.TooBig => "The radius is too big for this corner",
                error.NoCorner => "There is no corner here",
                error.Nothing => "Nothing to cut here",
                error.OutOfMemory => "Out of memory",
                else => "This can't be done here",
            }}, e != error.Known);
            return false;
        }
    }

    pub fn look(q: *const Sketcher, c: Cmd) Look {
        return switch (c) {
            .line => .{ .name = "Line", .icon = .line, .key = "L" },
            .rect => .{ .name = "Rectangle", .icon = .rect, .key = "R" },
            .circle => .{ .name = "Circle", .icon = .circle, .key = "C" },
            .arc => .{ .name = "Arc", .icon = .arc, .key = "A" },
            .slot => .{ .name = "Slot", .icon = .slot, .key = "O" },
            .centered => .{ .name = "Rectangle from the center", .icon = .centered },
            .polygon => .{ .name = "Polygon", .icon = .polygon },
            .gear => .{ .name = "Gear", .icon = .gear },
            .drawing => .{ .name = "Add a DXF drawing", .icon = .file },
            .select => .{ .name = "Select and drag", .icon = .select, .key = "V" },
            .trim => .{ .name = "Trim", .icon = .trim, .key = "T" },
            .corner => .{ .name = "Round a corner", .icon = .corner, .key = "B" },
            .offset => .{ .name = "Offset", .icon = .offset, .key = "P" },
            .mirror => .{ .name = "Mirror", .icon = .mirror, .key = "M" },
            .guide => .{ .name = if (q.chosen.items.len > 0) "Construction or real line" else if (q.guiding) "Draw real lines" else "Draw construction lines", .icon = .guide, .key = "X" },
            .size => .{ .name = "Dimension", .icon = .size, .key = "D" },
            .together => .{ .name = "Coincident", .icon = .together },
            .flat => .{ .name = "Horizontal", .icon = .flat },
            .upright => .{ .name = "Vertical", .icon = .upright },
            .parallel => .{ .name = "Parallel", .icon = .parallel },
            .square => .{ .name = "Perpendicular", .icon = .square },
            .equal => .{ .name = "Equal", .icon = .equal },
            .tangent => .{ .name = "Tangent", .icon = .tangent },
            .middle => .{ .name = "Midpoint", .icon = .middle },
            .symmetric => .{ .name = "Symmetric", .icon = .symmetric },
            .fix => .{ .name = "Fixed", .icon = .fixed },
            .loosen => .{ .name = "Remove constraints", .icon = .trash },
        };
    }
    pub fn letter(q: *Sketcher, app: *App, code: u8) void {
        q.run(app, switch (code) {
            38 => .line,
            19 => .rect,
            46 => .circle,
            30 => .arc,
            24 => .slot,
            47 => .select,
            20 => .trim,
            48 => .corner,
            25 => .offset,
            50 => .mirror,
            45 => .guide,
            32 => .size,
            else => return,
        });
    }
    pub fn run(q: *Sketcher, app: *App, c: Cmd) void {
        for (groups, 0..) |g, i| if (std.mem.indexOfScalar(Cmd, g.all, c)) |at| {
            app.last_sketch[i] = at;
        };
        switch (c) {
            .drawing => return app.dialog(.drawing),
            .guide => {
                if (q.chosen.items.len == 0) {
                    q.guiding = !q.guiding;
                    return app.say("{s}", .{if (q.guiding) "New shapes are construction lines" else "New shapes are real lines"}, false);
                }
                q.remember();
                const to = for (q.chosen.items) |r| {
                    if (r.e >= 0 and !q.set.guides.items[@intCast(r.e)]) break true;
                } else false;
                for (q.chosen.items) |r| if (r.e >= 0) {
                    q.set.guides.items[@intCast(r.e)] = to;
                };
                return q.refresh(app);
            },
            .loosen => {
                q.remember();
                var n: usize = 0;
                var gone: usize = 0;
                while (n < q.set.rules.items.len) {
                    const hit = for (q.chosen.items) |r| {
                        if (r.e >= 0 and q.set.rules.items[n].uses(@intCast(r.e))) break true;
                    } else false;
                    if (hit) {
                        _ = q.set.rules.orderedRemove(n);
                        gone += 1;
                    } else n += 1;
                }
                if (gone == 0) {
                    q.revert();
                    return app.say("Choose shapes that have constraints first", .{}, false);
                }
                app.say("{d} constraints removed", .{gone}, false);
                return q.refresh(app);
            },
            else => {},
        }
        const picks = q.a.dupe(Ref, q.chosen.items) catch return;
        defer q.a.free(picks);
        q.stop();
        q.editing = null;
        q.axis = c == .mirror and picks.len > 0;
        q.tool = c;
        if (c != .mirror) q.chosen.clearRetainingCapacity();
        if (c.ties() and picks.len > 0) {
            q.chosen.appendSlice(q.a, picks) catch {};
            if (q.tie(app)) q.tool = .select;
        }
        if (c == .size and picks.len > 0 and picks.len < 3) q.chosen.appendSlice(q.a, picks) catch {};
        if (c == .corner or c == .offset) app.ui.want = 940;
    }
    fn stop(q: *Sketcher) void {
        q.count = 0;
        q.locked = .{ false, false };
    }
    pub fn escape(q: *Sketcher) bool {
        if (q.editing != null) q.editing = null else if (q.count > 0) q.stop() else if (q.tool != .select) {
            q.tool = .select;
            q.axis = false;
            q.chosen.clearRetainingCapacity();
        } else if (q.chosen.items.len > 0) q.chosen.clearRetainingCapacity() else return false;
        return true;
    }
    pub fn idle(q: *const Sketcher) bool {
        return q.tool == .select and q.drag == .none;
    }
    pub fn hint(q: *const Sketcher) []const u8 {
        return switch (q.tool) {
            .select => if (q.chosen.items.len > 0) "Ctrl+click: choose more   Delete: remove   X: construction line   Esc: clear" else "Drag points and shapes   Space + drag: move the view   Right drag: turn   Esc: finish",
            .line => "Click point after point, or drag one line   Double-click or Esc: stop the line",
            .arc => "Click or drag the start and the end, then a point on the arc",
            .centered => "Click the center, then a corner, or type sizes and press Enter   Esc: stop",
            .polygon => "Click the center, then a corner, or type a size and press Enter   Esc: stop",
            .gear => "Set the teeth on the right, then click where its center goes   Esc: stop",
            .rect, .circle, .slot => "Click twice or drag, or type sizes and press Enter   Esc: stop",
            .trim => "Click the piece to cut off   Esc: done",
            .corner => "Click a corner to round it   Esc: done",
            .offset => "Click a shape   Enter: OK   Esc: done",
            .mirror => if (q.axis) "Click the mirror line" else "Click the shapes to mirror, then Enter",
            .size => "Click one or two shapes, then an empty place for the number",
            else => "Click the shapes to constrain   Esc: done",
        };
    }

    pub fn step(q: *const Sketcher, app: *App) f64 {
        _ = q;
        return nice(9 * app.ui.s / app.cam.scale);
    }
    fn isApart(q: *const Sketcher, r: Ref) bool {
        return for (q.apart.items) |x| {
            if (x.same(r)) break true;
        } else false;
    }
    fn snapped(q: *Sketcher, app: *App, raw: V2) Snap {
        if (app.ui.in.shift) return .{ .p = raw };
        const near = 9 * app.ui.s / app.cam.scale;
        var best: Snap = .{ .p = raw };
        var d: f64 = near;
        const Try = struct {
            fn spot(b: *Snap, dist: *f64, p: V2, at: V2, ref: ?Ref, middle: bool) void {
                const l = m.dist2(p, at);
                if (l < dist.*) {
                    dist.* = l;
                    b.* = .{ .p = p, .exact = true, .ref = ref, .middle = middle };
                }
            }
        };
        Try.spot(&best, &d, .{ 0, 0 }, raw, .{ .e = -1 }, false);
        for (q.spots.items) |p| Try.spot(&best, &d, p, raw, null, false);
        const own: ?usize = switch (q.drag) {
            .handle => |h| h.entity,
            .move => |h| h.entity,
            .radius => |i| i,
            else => null,
        };
        for (q.set.entities.items, 0..) |e, i| {
            if (own == i) continue;
            var b: [5]V2 = undefined;
            for (e.handles(&b), 0..) |p, at| {
                const r: Ref = .{ .e = @intCast(i), .at = @intCast(at) };
                if (!q.isApart(r)) Try.spot(&best, &d, p, raw, r, false);
            }
            if (e == .polygon) for (1..e.polygon.count()) |n| Try.spot(&best, &d, e.polygon.corner(n), raw, null, false);
            for (e.middles(&b), 0..) |p, at| {
                const line: ?Ref = if (e == .line or e == .slot or e == .polygon and e.polygon.count() <= 10 or e == .rect and at < 4) .{ .e = @intCast(i), .at = @intCast(solver.side + at) } else null;
                Try.spot(&best, &d, p, raw, line, line != null);
            }
        }
        q.besideSnap(app, raw, &best, &d);
        if (best.exact) return best;
        const g = q.step(app);
        best.p = .{ @round(raw[0] / g) * g, @round(raw[1] / g) * g };
        if (q.count == 1 and (q.tool == .line or q.tool == .slot)) {
            for (0..2) |i| if (@abs(raw[i] - q.points[0].p[i]) < near) {
                best.p[i] = q.points[0].p[i];
            };
        }
        if (app.prefs.tangent) q.tangentSnap(raw, near, &best);
        return best;
    }
    fn tangentSnap(q: *const Sketcher, raw: V2, near: f64, best: *Snap) void {
        const a = q.points[0].p;
        var d = 1.5 * near;
        if (q.tool == .line and q.count == 1) for (q.set.entities.items) |e| {
            if (e != .arc) continue;
            const way = sk.leaving(e, a) orelse continue;
            const off = raw - a;
            const side = @abs(way[0] * off[1] - way[1] * off[0]);
            if (off[0] * way[0] + off[1] * way[1] < near or side >= @min(d, near)) continue;
            d = side;
            const to = best.p - a;
            best.* = .{ .p = a + m.scale2(way, to[0] * way[0] + to[1] * way[1]), .exact = true };
        };
        if (q.tool == .arc and q.count == 2) for ([_][2]V2{ .{ a, q.points[1].p }, .{ q.points[1].p, a } }) |ends| for (q.set.entities.items) |e| {
            const way = sk.leaving(e, ends[0]) orelse continue;
            const p = sk.middleAlong(ends[0], way, ends[1]) orelse continue;
            const off = (sk.arcThrough(ends[0], p, ends[1]) orelse continue).distance(raw);
            if (off >= d) continue;
            d = off;
            best.* = .{ .p = p, .exact = true };
        };
    }

    fn pending(q: *const Sketcher, p: V2) ?sk.Entity {
        if (q.tool == .gear) return .{ .gear = .{ .c = p, .n = @intFromFloat(q.teeth), .module = q.module, .bore = q.bore } };
        if (q.count == 0) return null;
        const a = q.points[0].p;
        if (q.tool == .centered) {
            var half = p - a;
            for (0..2) |i| if (q.locked[i]) {
                half[i] = std.math.copysign(q.sizes[i] / 2, half[i]);
            };
            return .{ .rect = .{ .a = a - half, .b = a + half } };
        }
        var e: sk.Entity = switch (q.tool) {
            .line => .{ .line = .{ .a = a, .b = p } },
            .rect => .{ .rect = .{ .a = a, .b = p } },
            .circle => .{ .circle = .{ .c = a, .r = m.dist2(a, p) } },
            .polygon => blk: {
                var g: sk.Polygon = .{ .c = a, .r = m.dist2(a, p), .n = @intFromFloat(q.sides) };
                if (g.r > 1e-6) g.turn = std.math.atan2(p[1] - a[1], p[0] - a[0]);
                break :blk .{ .polygon = g };
            },
            .arc => if (q.count == 1) .{ .line = .{ .a = a, .b = p } } else return sk.arcThrough(a, p, q.points[1].p),
            .slot => .{ .slot = .{ .a = a, .b = if (q.count == 1) p else q.points[1].p, .r = if (q.count == 1) 0 else m.toSegment(p, a, q.points[1].p) } },
            else => return null,
        };
        const first = q.firstSize();
        for (q.locked, q.sizes, 0..) |on, v, i| if (on) e.setSize(first + i, v);
        return e;
    }
    fn firstSize(q: *const Sketcher) usize {
        return if (q.tool == .slot and q.count == 1) 1 else 0;
    }
    fn sizeCount(q: *const Sketcher) usize {
        if (q.tool == .gear or q.tool == .arc and q.count == 2) return 0;
        return if (q.tool == .circle or (q.tool == .slot and q.count == 2)) 1 else 2;
    }
    fn end(e: sk.Entity) V2 {
        return switch (e) {
            .line => |l| l.b,
            .slot => |l| l.b,
            else => .{ 0, 0 },
        };
    }

    fn put(q: *Sketcher, app: *App, s: Snap) void {
        if (q.count == 0 and q.tool != .gear) {
            q.points[0] = s;
            q.chain = s.p;
            q.count = 1;
            return;
        }
        const e = q.pending(s.p) orelse return;
        const locked = q.locked;
        q.locked = .{ false, false };
        if ((q.tool == .slot or q.tool == .arc) and q.count == 1) {
            const at = end(e);
            if (m.dist2(q.points[0].p, at) < 1e-6) return;
            q.points[1] = if (m.dist2(at, s.p) < 1e-9) s else .{ .p = at };
            q.count = 2;
            return;
        }
        if (e.nothing()) return;
        q.points[q.count] = s;
        q.remember();
        const i = q.set.add(e, q.guiding) catch return;
        const had = q.set.rules.items.len;
        if (!app.prefs.attach) for (q.points[0 .. q.count + 1]) |*p| if (p.ref) |r| {
            if (p.middle or !q.isEnd(.{ .e = @intCast(i) }) or !q.isEnd(r)) p.ref = null;
        };
        q.bind(i, q.points[0 .. q.count + 1], locked, app.ui.in.shift or !app.prefs.attach);
        if (app.prefs.tangent and !app.ui.in.shift) q.smooth(i);
        for (q.set.rules.items[@min(had, q.set.rules.items.len)..]) |*r| for (0..2) |n| q.name(r, &app.ui, @intCast(900 + n));
        app.ui.link(900, "");
        app.ui.link(901, "");
        q.refresh(app);
        q.count = 0;
        const now = q.set.entities.items[i];
        if (now == .line and m.dist2(now.line.b, q.chain) > 1e-6) {
            q.points[0] = .{ .p = now.line.b, .exact = true, .ref = .{ .e = @intCast(i), .at = 1 } };
            q.count = 1;
        }
    }
    fn isEnd(q: *const Sketcher, r: Ref) bool {
        if (r.e < 0 or r.at > 1) return false;
        const e = q.set.entities.items[@intCast(r.e)];
        return e == .line or e == .arc;
    }
    fn bind(q: *Sketcher, i: usize, points: []const Snap, locked: [2]bool, loose: bool) void {
        const mine: i32 = @intCast(i);
        const e = q.set.entities.items[i];
        var b: [5]V2 = undefined;
        const handles = e.handles(&b);
        for (points) |s| if (s.ref) |r| {
            const at = for (handles, 0..) |h, n| {
                if (m.dist2(h, s.p) < 1e-6) break n;
            } else null;
            if (at) |n| {
                q.set.rule(.{ .kind = if (s.middle) .middle else .together, .a = .{ .e = mine, .at = @intCast(n) }, .b = r }) catch {};
            } else if (!s.middle and (e == .circle or e == .arc) and e.distance(s.p) < 1e-6) {
                q.set.rule(.{ .kind = .on, .a = r, .b = .{ .e = mine, .at = solver.curve } }) catch {};
            }
        };
        switch (e) {
            .line => |l| {
                const side: Ref = .{ .e = mine, .at = solver.side };
                if (!loose and @abs(l.a[1] - l.b[1]) < 1e-9) q.set.rule(.{ .kind = .flat, .a = side }) catch {};
                if (!loose and @abs(l.a[0] - l.b[0]) < 1e-9) q.set.rule(.{ .kind = .upright, .a = side }) catch {};
                if (locked[0]) q.measured(.{ .kind = .length, .a = side });
            },
            .rect => {
                if (q.tool == .centered and points.len > 0) if (points[0].ref) |r| if (!points[0].middle) {
                    q.set.rule(.{ .kind = .middle, .a = r, .b = .{ .e = mine }, .c = .{ .e = mine, .at = 2 } }) catch {};
                };
                const from: Ref = .{ .e = mine, .at = 0 };
                const to: Ref = .{ .e = mine, .at = 2 };
                if (locked[0]) q.measured(.{ .kind = .width, .a = from, .b = to });
                if (locked[1]) q.measured(.{ .kind = .height, .a = from, .b = to });
            },
            .circle, .slot => if (locked[0]) q.measured(.{ .kind = .diameter, .a = .{ .e = mine, .at = solver.curve } }),
            .polygon => if (locked[1]) q.measured(.{ .kind = .diameter, .a = .{ .e = mine, .at = solver.curve } }),
            .arc, .gear => {},
        }
    }
    fn smooth(q: *Sketcher, i: usize) void {
        var b: [5]V2 = undefined;
        const e = q.set.entities.items[i];
        if (e != .line and e != .arc) return;
        for (e.handles(&b)[0..2], 0..) |p, at| for (0..i) |n| {
            const o = q.set.entities.items[n];
            const v = sk.leaving(e, p) orelse continue;
            const w = sk.leaving(o, p) orelse continue;
            if (o == .line and e == .line or m.dist2(v, -w) > 1e-6) continue;
            const mine: Ref = .{ .e = @intCast(i), .at = if (e == .line) solver.side else solver.curve };
            const other: Ref = .{ .e = @intCast(n), .at = if (o == .line) solver.side else solver.curve };
            const first = if (e == .line) mine else other;
            q.set.rule(.{ .kind = .tangent, .a = first, .b = if (e == .line) other else mine, .c = .{ .e = @intCast(i), .at = @intCast(at) } }) catch {};
        };
    }
    fn measured(q: *Sketcher, r: Rule) void {
        var o = r;
        const all = q.set.entities.items;
        o.v = solver.now(all, r);
        const e = all[@intCast(r.a.e)];
        var b: [5]V2 = undefined;
        var lo: V2 = @splat(std.math.inf(f64));
        var hi: V2 = @splat(-std.math.inf(f64));
        for (e.handles(&b)) |h| {
            lo = @min(lo, h);
            hi = @max(hi, h);
        }
        const c = m.scale2(lo + hi, 0.5);
        const gap = @max(2, 0.12 * @max(m.dist2(lo, hi), o.v));
        o.label = switch (r.kind) {
            .width => .{ c[0], lo[1] - gap },
            .height => .{ hi[0] + gap, c[1] },
            .length => blk: {
                const l = solver.line(all, r.a);
                const d = m.scale2(l[1] - l[0], 1 / @max(1e-9, m.dist2(l[0], l[1])));
                break :blk c + m.scale2(V2{ d[1], -d[0] }, gap);
            },
            else => solver.circle(all, r.a).c + m.scale2(V2{ 0.7071, 0.7071 }, solver.circle(all, r.a).r + gap),
        };
        q.set.rule(o) catch {};
    }

    fn under(q: *Sketcher, app: *App, p: V2, points: bool) ?Ref {
        const near = 8 * app.ui.s / app.cam.scale;
        var best: ?Ref = null;
        var d = near;
        const all = q.set.entities.items;
        if (points) {
            if (m.len2(p) < d) {
                best = .{ .e = -1 };
                d = m.len2(p);
            }
            for (all, 0..) |e, i| {
                var b: [5]V2 = undefined;
                for (e.handles(&b), 0..) |h, at| if (m.dist2(h, p) < d) {
                    d = m.dist2(h, p);
                    best = .{ .e = @intCast(i), .at = @intCast(at) };
                };
            }
            if (best != null) return best;
        }
        for (all, 0..) |e, i| if (e.distance(p) < d) {
            d = e.distance(p);
            best = .{ .e = @intCast(i), .at = solver.curve };
            if (e == .line) best.?.at = solver.side;
            const sides: usize = if (e == .rect) 4 else if (e == .polygon and e.polygon.count() <= 10) e.polygon.count() else 0;
            if (sides > 0) {
                var side: usize = 0;
                for (1..sides) |n| {
                    const l = solver.line(all, .{ .e = @intCast(i), .at = @intCast(solver.side + n) });
                    const was = solver.line(all, .{ .e = @intCast(i), .at = @intCast(solver.side + side) });
                    if (m.toSegment(p, l[0], l[1]) < m.toSegment(p, was[0], was[1])) side = n;
                }
                best.?.at = @intCast(solver.side + side);
            }
        };
        if (best == null and (q.tool.ties() or q.tool == .mirror and q.axis or q.tool == .size)) {
            if (@abs(p[1]) < near / 2) best = .{ .e = -1, .at = solver.side } else if (@abs(p[0]) < near / 2) best = .{ .e = -1, .at = solver.side + 1 };
        }
        return best;
    }
    fn has(q: *const Sketcher, r: Ref) ?usize {
        for (q.chosen.items, 0..) |x, i| if (x.same(r)) return i;
        return null;
    }
    fn toggle(q: *Sketcher, r: Ref) void {
        if (q.has(r)) |i| {
            _ = q.chosen.orderedRemove(i);
        } else q.chosen.append(q.a, r) catch {};
    }
    fn entitiesChosen(q: *const Sketcher, out: *std.ArrayListUnmanaged(usize)) void {
        for (q.chosen.items) |r| if (r.e >= 0) {
            const i: usize = @intCast(r.e);
            if (std.mem.indexOfScalar(usize, out.items, i) == null) out.append(q.a, i) catch {};
        };
        std.sort.block(usize, out.items, {}, std.sort.desc(usize));
    }
    fn onlyEntity(q: *const Sketcher) ?usize {
        if (q.chosen.items.len == 0) return null;
        const e = q.chosen.items[0].e;
        for (q.chosen.items) |r| if (r.e != e) return null;
        return if (e >= 0 and e < q.set.entities.items.len) @intCast(e) else null;
    }
    pub fn removeChosen(q: *Sketcher, app: *App) void {
        var all: std.ArrayListUnmanaged(usize) = .empty;
        defer all.deinit(q.a);
        q.entitiesChosen(&all);
        if (all.items.len == 0) return;
        q.remember();
        for (all.items) |i| q.set.remove(i);
        q.chosen.clearRetainingCapacity();
        q.hot = null;
        q.refresh(app);
    }

    fn joint(q: *const Sketcher, a: Ref, b: Ref) ?Ref {
        const all = q.set.entities.items;
        if (a.e < 0 or b.e < 0) return null;
        const e = all[@intCast(a.e)];
        const f = all[@intCast(b.e)];
        if (e != .line and e != .arc or f != .line and f != .arc) return null;
        for (0..2) |x| for (0..2) |y| {
            const r: Ref = .{ .e = b.e, .at = @intCast(y) };
            if (m.dist2(solver.point(all, .{ .e = a.e, .at = @intCast(x) }), solver.point(all, r)) < 1e-6) return r;
        };
        return null;
    }
    fn tie(q: *Sketcher, app: *App) bool {
        const p = q.chosen.items;
        if (p.len == 0) return false;
        const full = p.len >= @as(usize, if (q.tool == .symmetric) 3 else 2);
        var points: [3]Ref = undefined;
        var lines: [3]Ref = undefined;
        var rounds: [3]Ref = undefined;
        var n = [3]usize{ 0, 0, 0 };
        for (p[0..@min(3, p.len)]) |r| if (r.isPoint()) {
            points[n[0]] = r;
            n[0] += 1;
        } else if (r.isLine()) {
            lines[n[1]] = r;
            n[1] += 1;
        } else {
            rounds[n[2]] = r;
            n[2] += 1;
        };
        const rule: ?Rule = switch (q.tool) {
            .together => if (n[0] == 2) .{ .kind = .together, .a = points[0], .b = points[1] } else if (n[0] == 1 and n[1] + n[2] == 1) .{ .kind = .on, .a = points[0], .b = if (n[1] == 1) lines[0] else rounds[0] } else null,
            .flat, .upright => blk: {
                const kind: solver.Kind = if (q.tool == .flat) .flat else .upright;
                break :blk if (n[1] == 1) .{ .kind = kind, .a = lines[0] } else if (n[0] == 2) .{ .kind = kind, .a = points[0], .b = points[1] } else null;
            },
            .parallel, .square => if (n[1] == 2) .{ .kind = if (q.tool == .parallel) .parallel else .square, .a = lines[0], .b = lines[1] } else null,
            .equal => if (n[1] == 2) .{ .kind = .equal, .a = lines[0], .b = lines[1] } else if (n[2] == 2) .{ .kind = .equal, .a = rounds[0], .b = rounds[1] } else null,
            .tangent => if (n[2] == 2) .{ .kind = .tangent, .a = rounds[0], .b = rounds[1], .c = q.joint(rounds[0], rounds[1]) } else if (n[1] == 1 and n[2] == 1) .{ .kind = .tangent, .a = lines[0], .b = rounds[0], .c = q.joint(lines[0], rounds[0]) } else null,
            .middle => if (n[0] == 1 and n[1] == 1) .{ .kind = .middle, .a = points[0], .b = lines[0] } else null,
            .symmetric => if (n[0] == 2 and n[1] == 1) .{ .kind = .mirrored, .a = points[0], .b = points[1], .c = lines[0] } else null,
            .fix => {
                const first = p[0];
                q.chosen.clearRetainingCapacity();
                if (first.e < 0) return true;
                q.remember();
                return q.attempt(app, q.pin(first));
            },
            else => return false,
        };
        const r = rule orelse {
            if (full) {
                app.say("{s}", .{switch (q.tool) {
                    .parallel, .square => "This needs two straight lines",
                    .equal => "This needs two lines, or two circles or arcs",
                    .tangent => "This needs a circle or an arc, and a line or another arc",
                    .middle => "This needs a point and a straight line",
                    .symmetric => "This needs two points and a straight line",
                    .together => "This needs two points, or a point and a line or circle",
                    else => "This needs a straight line or two points",
                }}, false);
                q.chosen.clearRetainingCapacity();
            }
            return false;
        };
        q.chosen.clearRetainingCapacity();
        q.remember();
        return q.attempt(app, q.set.rule(r));
    }
    fn pin(q: *Sketcher, r: Ref) !void {
        const all = q.set.entities.items;
        if (r.isPoint()) {
            const p = solver.point(all, r);
            return q.set.rule(.{ .kind = .fixed, .a = r, .v = p[0], .w = p[1] });
        }
        var b: [5]V2 = undefined;
        var some = false;
        for (all[@intCast(r.e)].handles(&b), 0..) |p, at| {
            q.set.rule(.{ .kind = .fixed, .a = .{ .e = r.e, .at = @intCast(at) }, .v = p[0], .w = p[1] }) catch |e| if (e == error.Known) continue else return e;
            some = true;
        }
        if (!some) return error.Known;
    }

    fn sizing(q: *const Sketcher, at: V2) ?Rule {
        const p = q.chosen.items;
        const all = q.set.entities.items;
        if (p.len == 0 or p.len > 2) return null;
        var r: Rule = undefined;
        if (p.len == 1) {
            if (p[0].e < 0 or p[0].isPoint()) return null;
            r = if (p[0].isLine()) .{ .kind = .length, .a = p[0] } else .{ .kind = .diameter, .a = p[0] };
        } else {
            var a = p[0];
            var b = p[1];
            const points = @as(usize, @intFromBool(!a.isLine())) + @intFromBool(!b.isLine());
            if (points == 0) {
                const s = solver.line(all, a);
                const t = solver.line(all, b);
                const w = solver.between(s, t);
                r = if (@abs(@sin(w)) < 1e-6) .{ .kind = .gap, .a = a, .b = b } else .{ .kind = .angle, .a = a, .b = b };
            } else if (points == 1) {
                if (a.isLine()) std.mem.swap(Ref, &a, &b);
                if (!a.isPoint()) a = middleOf(all, a);
                r = .{ .kind = .gap, .a = a, .b = b };
            } else {
                if (!a.isPoint()) a = middleOf(all, a);
                if (!b.isPoint()) b = middleOf(all, b);
                r = .{ .kind = .length, .a = a, .b = b };
            }
        }
        if (r.kind == .length) {
            const e: [2]V2 = if (r.b) |b| .{ solver.point(all, r.a), solver.point(all, b) } else solver.line(all, r.a);
            const lo = @min(e[0], e[1]);
            const hi = @max(e[0], e[1]);
            const slim = 1e-6;
            const over = at[0] > lo[0] and at[0] < hi[0];
            const beside = at[1] > lo[1] and at[1] < hi[1];
            if (hi[0] - lo[0] > slim and hi[1] - lo[1] > slim and over != beside) {
                r.kind = if (over) .width else .height;
            }
        }
        r.v = solver.now(all, r);
        r.label = at;
        return r;
    }
    fn middleOf(all: []const sk.Entity, r: Ref) Ref {
        return .{ .e = r.e, .at = if (all[@intCast(@max(0, r.e))] == .arc) 2 else 0 };
    }
    fn retune(q: *Sketcher, app: *App, i: usize, v: f64) void {
        const r = &q.set.rules.items[i];
        if (r.kind != .angle and v <= 0) return app.say("A size must be more than zero", .{}, true);
        q.remember();
        r.v = if (r.kind == .angle) std.math.copysign(v, r.v) else v;
        const done: anyerror!void = if (q.set.settle(null)) |_| {} else |e| e;
        _ = q.attempt(app, done);
    }
    fn name(q: *Sketcher, r: *Rule, u: *const ui.Ui, id: u32) void {
        if (!r.sized()) return;
        const t = u.linkOf(id) orelse {
            if (id == 960 and u.focus == 960 and r.text.len > 0) r.text = "";
            return;
        };
        const names = @import("names.zig");
        if (u.gives(t, @abs(r.v))) {
            if (!std.mem.eql(u8, r.text, t)) {
                r.text = names.keep(t) catch return;
                q.changed = true;
            }
        } else if (q.isRadius(r.*) and u.gives(t, r.v / 2)) {
            var b: [540]u8 = undefined;
            r.text = names.keep(std.fmt.bufPrint(&b, "({s})*2", .{t}) catch return) catch return;
            q.changed = true;
        }
    }
    fn fitting(q: *Sketcher, app: *App, i: usize, n: usize, v: f64) void {
        q.remember();
        const all = q.set.entities.items;
        const rules = q.set.rules.items;
        const was = q.a.alloc(f64, rules.len) catch return;
        defer q.a.free(was);
        for (rules, was) |r, *w| w.* = solver.now(all, r);
        all[i].setSize(n, v);
        for (rules, was) |*r, w| {
            const own = r.sized() and r.a.e == i and (r.b == null or r.b.?.e == i);
            if (own and @abs(solver.now(all, r.*) - w) > 1e-9) r.v = solver.now(all, r.*);
        }
        const done: anyerror!void = if (q.set.settle(.{ .e = i })) |_| {} else |e| e;
        if (!q.attempt(app, done)) return;
        if (i < q.set.entities.items.len) {
            const id: u32 = @intCast(920 + n);
            if (n < 2 and app.ui.linkOf(id) != null) {
                const sized = for (q.set.rules.items) |r| {
                    if (r.sized() and r.a.e == i and app.ui.gives(app.ui.linkOf(id).?, @abs(r.v))) break true;
                } else false;
                if (!sized) q.bind(i, &.{}, .{ n == 0, n == 1 }, true);
                for (q.set.rules.items) |*r| if (r.a.e == i and (r.b == null or r.b.?.e == i)) q.name(r, &app.ui, id);
            }
            var b: [8]sk.Size = undefined;
            const now = q.set.entities.items[i].sizes(&b)[n].v;
            if (@abs(now - v) > 1e-3 * @max(1, @abs(v))) app.say("Other constraints keep this at {d:.3}", .{now}, false);
        }
    }

    pub fn interact(q: *Sketcher, app: *App, inside: bool) void {
        const u = &app.ui;
        const in = &u.in;
        const raw = app.cam.onPlane(in.x, in.y, q.frame);
        const pulling = q.tool.draws() and q.count > 0 and q.held;
        if (!in.left) q.held = false;
        q.snap = if (raw != null and (inside or q.drag != .none or pulling)) q.snapped(app, raw.?) else null;
        q.hot = null;
        if (!u.typing()) {
            if (in.key(Key.delete) or in.key(Key.back)) q.removeChosen(app);
            if (in.key(Key.enter) or in.key(Key.pad_enter)) q.enter(app);
        } else if (q.tool == .offset and in.key(Key.enter)) {
            u.focus = 0;
            q.enter(app);
        }
        const s = q.snap orelse return;
        const p = raw.?;
        if (q.tool.draws()) {
            if (in.pressed) {
                if (in.double and q.tool == .line and q.count == 1) return q.stop();
                q.put(app, s);
                q.held = true;
            } else if (in.released and pulling and @max(@abs(in.x - app.down[0]), @abs(in.y - app.down[1])) > 8 * u.s) {
                q.put(app, s);
                if (q.tool == .line) q.stop();
            }
            return;
        }
        if (q.drag == .none) q.hot = switch (q.tool) {
            .select, .size => q.under(app, p, true),
            .trim, .offset => q.under(app, p, false),
            .mirror => if (q.under(app, p, false)) |r| (if (!q.axis or r.isLine()) r else null) else null,
            .corner => null,
            else => q.under(app, p, true),
        };
        switch (q.tool) {
            .select => {},
            .trim => {
                if (in.pressed) if (q.hot) |r| {
                    q.remember();
                    q.hot = null;
                    _ = q.attempt(app, q.set.trim(@intCast(r.e), p));
                };
                return;
            },
            .corner => {
                if (in.pressed) if (q.set.cornerAt(p, 14 * u.s / app.cam.scale)) |c| {
                    q.remember();
                    _ = q.attempt(app, q.set.corner(c, q.radius));
                };
                return;
            },
            .offset => {
                if (in.pressed) if (q.hot) |r| {
                    var all: std.ArrayListUnmanaged(usize) = .empty;
                    defer all.deinit(q.a);
                    q.set.chain(@intCast(r.e), &all) catch return;
                    q.chosen.clearRetainingCapacity();
                    for (all.items) |i| q.chosen.append(q.a, .{ .e = @intCast(i), .at = solver.curve }) catch {};
                    u.want = 940;
                };
                return;
            },
            .mirror => {
                if (in.pressed) if (q.hot) |r| if (q.axis) q.reflect(app, r) else {
                    const e: Ref = .{ .e = r.e, .at = solver.curve };
                    if (r.e >= 0) q.toggle(e);
                };
                return;
            },
            .size => {
                if (!in.pressed) return;
                if (q.hot) |r| {
                    if (q.chosen.items.len >= 2) q.chosen.clearRetainingCapacity();
                    if (q.chosen.items.len == 0 or q.has(r) == null) return q.chosen.append(q.a, r) catch {};
                }
                const rule = q.sizing(p) orelse return q.chosen.clearRetainingCapacity();
                q.chosen.clearRetainingCapacity();
                q.remember();
                if (q.attempt(app, q.set.rule(rule))) {
                    q.editing = q.set.rules.items.len - 1;
                    u.want = 960;
                }
                return;
            },
            else => {
                if (in.pressed) if (q.hot) |r| {
                    q.toggle(r);
                    _ = q.tie(app);
                };
                return;
            },
        }
        if (in.pressed) q.grab(app, p);
        if (in.left and q.drag != .none) q.pull(app, p, s);
        if (in.released and q.drag != .none) q.release(app, s);
    }
    fn enter(q: *Sketcher, app: *App) void {
        switch (q.tool) {
            .offset => q.addOffset(app),
            .mirror => if (q.chosen.items.len > 0) {
                q.axis = true;
            },
            else => {},
        }
    }
    fn addOffset(q: *Sketcher, app: *App) void {
        var some: std.ArrayListUnmanaged(usize) = .empty;
        defer some.deinit(q.a);
        q.entitiesChosen(&some);
        if (some.items.len == 0) return;
        const new = q.set.offset(some.items, q.distance) catch return app.say("The offset does not fit here", .{}, true);
        defer q.a.free(new);
        if (new.len == 0) return app.say("Nothing is left at this distance", .{}, true);
        q.remember();
        const from = q.set.entities.items.len;
        const guide = q.set.guides.items[some.items[0]];
        for (new) |e| _ = q.set.add(e, guide) catch return;
        q.set.join(from);
        q.chosen.clearRetainingCapacity();
        q.refresh(app);
    }
    fn reflect(q: *Sketcher, app: *App, axis: Ref) void {
        var some: std.ArrayListUnmanaged(usize) = .empty;
        defer some.deinit(q.a);
        q.entitiesChosen(&some);
        std.mem.reverse(usize, some.items);
        if (axis.e >= 0) if (std.mem.indexOfScalar(usize, some.items, @intCast(axis.e))) |i| {
            _ = some.orderedRemove(i);
        };
        if (some.items.len == 0) return app.say("Choose the shapes first", .{}, true);
        q.remember();
        if (!q.attempt(app, q.set.mirror(some.items, axis))) return;
        q.chosen.clearRetainingCapacity();
        q.axis = false;
        q.tool = .select;
    }

    fn grab(q: *Sketcher, app: *App, p: V2) void {
        q.drag = .none;
        q.apart.clearRetainingCapacity();
        if (q.labelUnder(app)) |i| {
            q.drag = .{ .label = i };
            q.kept = q.moment() catch null;
            return;
        }
        q.editing = null;
        const add = app.ui.in.ctrl;
        const r = q.under(app, p, true) orelse {
            if (!add) q.chosen.clearRetainingCapacity();
            return;
        };
        if (add) return q.toggle(r);
        q.chosen.clearRetainingCapacity();
        q.chosen.append(q.a, r) catch return;
        if (r.e < 0) return;
        const i: usize = @intCast(r.e);
        const all = q.set.entities.items;
        if (r.isPoint()) {
            const o = solver.point(all, r);
            for (all, 0..) |e, n| {
                var b: [5]V2 = undefined;
                for (e.handles(&b), 0..) |h, at| if (m.dist2(h, o) < 1e-6) q.apart.append(q.a, .{ .e = @intCast(n), .at = @intCast(at) }) catch {};
            }
            q.drag = .{ .handle = .{ .entity = i, .at = r.at } };
        } else q.drag = if (all[i] == .circle or all[i] == .slot) .{ .radius = i } else .{ .move = .{ .entity = i, .last = p } };
        q.kept = q.moment() catch null;
    }
    fn pull(q: *Sketcher, app: *App, p: V2, s: Snap) void {
        if (!app.moved) return;
        if (q.drag == .label) {
            q.set.rules.items[q.drag.label].label = p;
            return;
        }
        const all = q.set.entities.items;
        const was = q.a.dupe(sk.Entity, all) catch return;
        defer q.a.free(was);
        const held: solver.Held = switch (q.drag) {
            .handle => |h| blk: {
                all[h.entity].setHandle(h.at, s.p);
                break :blk .{ .e = h.entity, .handle = h.at };
            },
            .radius => |i| blk: {
                all[i].setSize(0, 2 * switch (all[i]) {
                    .circle => |c| m.dist2(c.c, s.p),
                    .slot => |c| m.toSegment(s.p, c.a, c.b),
                    else => 1,
                });
                break :blk .{ .e = i };
            },
            .move => |*d| blk: {
                const g = q.step(app);
                const by = p - d.last;
                const whole: V2 = .{ @round(by[0] / g) * g, @round(by[1] / g) * g };
                if (whole[0] == 0 and whole[1] == 0) return;
                all[d.entity].move(whole);
                d.last += whole;
                break :blk .{ .e = d.entity };
            },
            else => return,
        };
        _ = q.set.settle(held) catch @memcpy(all, was);
    }
    fn release(q: *Sketcher, app: *App, s: Snap) void {
        const drag = q.drag;
        q.drag = .none;
        q.apart.clearRetainingCapacity();
        const before = q.kept;
        q.kept = null;
        if (!app.moved) {
            if (before) |b| {
                var h = b;
                h.set.deinit();
            }
            if (drag == .label) {
                q.editing = drag.label;
                app.ui.want = 960;
            }
            return;
        }
        if (before) |b| q.push(b);
        if (drag == .handle) if (s.ref) |r| {
            const mine: Ref = .{ .e = @intCast(drag.handle.entity), .at = @intCast(drag.handle.at) };
            if ((app.prefs.attach or q.isEnd(mine) and q.isEnd(r) and !s.middle) and m.dist2(solver.point(q.set.entities.items, mine), s.p) < 1e-3) q.set.rule(.{ .kind = if (s.middle) .middle else .together, .a = mine, .b = r }) catch {};
        };
        q.refresh(app);
    }

    pub fn import(q: *Sketcher, app: *App, data: []const u8) void {
        const got = drawing.readDxf(q.a, data) catch |e| return app.say("{s}", .{if (e == error.Binary) "This is a binary DXF. Save it as a text DXF first" else "This is not a DXF drawing"}, true);
        defer q.a.free(got.entities);
        if (got.entities.len == 0) return app.say("There are no lines, arcs, or circles in this drawing", .{}, true);
        q.remember();
        const from = q.set.entities.items.len;
        for (got.entities) |e| _ = q.set.add(e, false) catch return app.say("Out of memory", .{}, true);
        q.set.join(from);
        q.tool = .select;
        q.chosen.clearRetainingCapacity();
        q.refresh(app);
        if (got.skipped > 0) app.say("{d} shapes added, {d} of other kinds left out", .{ got.entities.len, got.skipped }, false) else app.say("{d} shapes added", .{got.entities.len}, false);
    }

    fn screen(q: *const Sketcher, app: *App, p: V2) [2]f32 {
        const o = app.cam.project(q.frame.at(p));
        return .{ @floatCast(o[0]), @floatCast(o[1]) };
    }
    fn isRadius(q: *const Sketcher, r: Rule) bool {
        return r.kind == .diameter and q.set.entities.items[@intCast(r.a.e)] == .arc;
    }
    fn written(q: *const Sketcher, r: Rule) f64 {
        return @round(@abs(r.v) * (if (q.isRadius(r)) @as(f64, 500) else 1000)) / 1000;
    }
    fn sizeText(q: *const Sketcher, b: []u8, r: Rule) []const u8 {
        var t: [64]u8 = undefined;
        const sign: []const u8 = if (q.isRadius(r)) "R" else if (r.kind == .diameter) "Ø" else "";
        return std.fmt.bufPrint(b, "{s}{s}{s}", .{ sign, m.show(&t, q.written(r)), if (r.kind == .angle) "°" else "" }) catch "";
    }
    fn labelRect(q: *const Sketcher, app: *App, r: Rule) ui.Rect {
        const s = app.ui.s;
        const p = q.screen(app, r.label);
        var b: [80]u8 = undefined;
        const w = app.ui.c.width(14 * s, q.sizeText(&b, r)) + 10 * s;
        return .{ .x = p[0] - w / 2, .y = p[1] - 10 * s, .w = w, .h = 20 * s };
    }
    fn labelUnder(q: *const Sketcher, app: *App) ?usize {
        const in = &app.ui.in;
        for (q.set.rules.items, 0..) |r, i| if (r.sized() and q.labelRect(app, r).has(in.x, in.y)) return i;
        return null;
    }
    fn dash(q: *Sketcher, app: *App, e: sk.Entity, color: u32, half: f32) void {
        var c: std.ArrayListUnmanaged(k.Curve) = .empty;
        defer c.deinit(q.a);
        e.curves(&c, q.a) catch return;
        const long = 9 * app.ui.s / app.cam.scale;
        for (c.items) |x| {
            const arc = if (x.kind == k.c.CZ_LINE) null else sk.arcOf(x);
            const l = if (arc) |a| a.r * @abs(a.turn) else m.dist2(x.p, x.q);
            const n: usize = @intFromFloat(std.math.clamp(@ceil(l / long), 1, 400));
            for (0..n) |i| {
                const from = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n));
                const to = from + 0.6 / @as(f64, @floatFromInt(n));
                const at = struct {
                    fn at(a: ?sk.Arc, z: k.Curve, t: f64) V2 {
                        return if (a) |v| v.at(t) else @as(V2, z.p) + m.scale2(@as(V2, z.q) - @as(V2, z.p), t);
                    }
                }.at;
                app.stroke(q.frame.at(at(arc, x, from)), q.frame.at(at(arc, x, to)), color, half);
            }
        }
    }
    fn drawRef(q: *Sketcher, app: *App, r: Ref, color: u32, half: f32) void {
        const all = q.set.entities.items;
        if (r.e >= @as(i32, @intCast(all.len))) return;
        if (r.isPoint()) return app.drawDot(q.frame.at(solver.point(all, r)), 5 * app.ui.s, color);
        if (r.isLine()) {
            var l = solver.line(all, r);
            if (r.e < 0) {
                const far = 4000 * app.ui.s / app.cam.scale;
                l = .{ m.scale2(l[1], -far), m.scale2(l[1], far) };
            }
            return app.stroke(q.frame.at(l[0]), q.frame.at(l[1]), color, half);
        }
        app.drawEntity(q.frame, all[@intCast(r.e)], color, half);
    }
    pub fn draw(q: *Sketcher, app: *App) void {
        const u = &app.ui;
        const half = 0.9 * u.s;
        const all = q.set.entities.items;
        if (q.regions) |r| app.drawRegions(r, q.frame, theme.accent, 0.16, null, &.{});
        for (q.beyond) |c| app.drawCurve(q.frame, c, 0xA9A3B8, half * 0.8);
        for (q.part) |c| app.drawCurve(q.frame, c, 0x9A7BD8, half);
        for (all, 0..) |e, i| {
            const color: u32 = if (i < q.settled.items.len and q.settled.items[i]) settled_color else blue;
            if (q.set.guides.items[i]) q.dash(app, e, color, half) else app.drawEntity(q.frame, e, color, half);
            var b: [5]V2 = undefined;
            if (!q.tool.draws()) for (e.handles(&b)) |h| app.drawDot(q.frame.at(h), 3.5 * u.s, color);
        }
        if (q.tool == .trim) if (q.hot) |r| if (app.cam.onPlane(u.in.x, u.in.y, q.frame)) |p| q.drawTrim(app, @intCast(r.e), p);
        for (q.chosen.items) |r| q.drawRef(app, r, theme.orange, half * 1.6);
        if (q.tool != .trim) if (q.hot) |r| q.drawRef(app, r, theme.accent, half * 1.6);
        q.drawRules(app);
        if (q.tool == .corner) if (app.cam.onPlane(u.in.x, u.in.y, q.frame)) |p| if (q.set.cornerAt(p, 14 * u.s / app.cam.scale)) |c| {
            const o = q.screen(app, solver.point(all, c.a));
            ui.ring(&u.c, o[0], o[1], 8 * u.s, 1.3 * u.s, theme.orange, 1);
        };
        if (q.tool == .offset and q.chosen.items.len > 0) {
            var some: std.ArrayListUnmanaged(usize) = .empty;
            defer some.deinit(q.a);
            q.entitiesChosen(&some);
            if (q.set.offset(some.items, q.distance)) |new| {
                defer q.a.free(new);
                for (new) |e| app.drawEntity(q.frame, e, theme.orange, half);
            } else |_| {}
        }
        const o = q.screen(app, .{ 0, 0 });
        ui.ring(&u.c, o[0], o[1], 5 * u.s, 0.8 * u.s, theme.red, 1);
        const s = q.snap orelse return;
        if (q.tool == .size) if (q.sizing(app.cam.onPlane(u.in.x, u.in.y, q.frame) orelse s.p)) |r| q.drawSize(app, r, theme.orange);
        if (q.pending(s.p)) |e| app.drawEntity(q.frame, e, theme.orange, half * 1.3);
        if (s.exact and (q.tool.draws() or q.drag == .handle)) {
            const p = q.screen(app, s.p);
            ui.ring(&u.c, p[0], p[1], 7 * u.s, 1.2 * u.s, theme.green, 1);
            if (s.beside) |i| if (app.around.owner(.{ .edge = true, .i = i })) |w| app.label(p[0] - 14 * u.s, p[1] - 38 * u.s, app.project.state.items[w.item].name);
        }
        if (q.tool.draws()) q.drawSizes(app, s);
    }
    fn drawTrim(q: *Sketcher, app: *App, i: usize, p: V2) void {
        var set = q.set.clone() catch return;
        defer set.deinit();
        const half = 1.5 * app.ui.s;
        app.drawEntity(q.frame, q.set.entities.items[i], theme.red, half);
        set.rules.clearRetainingCapacity();
        set.trim(i, p) catch return;
        for (set.entities.items) |e| app.drawEntity(q.frame, e, blue, half);
    }
    fn drawRules(q: *Sketcher, app: *App) void {
        const u = &app.ui;
        const s = u.s;
        const rules = q.set.rules.items;
        const all = q.set.entities.items;
        for (rules, 0..) |r, i| {
            if (r.sized()) {
                if (q.editing != i) q.drawSize(app, r, if (q.labelRect(app, r).has(u.in.x, u.in.y) and q.tool == .select) theme.accent else 0x55606E);
                continue;
            }
            if (r.kind == .together) continue;
            for ([2]?Ref{ r.a, if (r.kind == .on or r.kind == .middle or r.kind == .mirrored) null else r.b }) |some| {
                const a = some orelse continue;
                if (a.e < 0) continue;
                var slot: f32 = 0;
                for (rules[0..i]) |x| if (!x.sized() and x.kind != .together and (x.a.same(a) or x.b != null and x.b.?.same(a))) {
                    slot += 1;
                };
                const at: V2 = if (a.isPoint()) solver.point(all, a) else if (a.isLine()) blk: {
                    const l = solver.line(all, a);
                    break :blk m.scale2(l[0] + l[1], 0.5);
                } else blk: {
                    var b: [5]V2 = undefined;
                    break :blk all[@intCast(a.e)].middles(&b)[0];
                };
                const p = q.screen(app, at);
                const box: ui.Rect = .{ .x = p[0] + (6 + slot * 17) * s, .y = p[1] + 6 * s, .w = 15 * s, .h = 15 * s };
                u.c.round(box, 3 * s, theme.bar, 0.75);
                ui.icon(&u.c, glyph(r.kind), box.x + 1.5 * s, box.y + 1.5 * s, 12 * s, 0xBFE3C9);
            }
        }
        if (q.editing) |i| if (i < rules.len) {
            const r = rules[i];
            q.drawSize(app, r, theme.orange);
            const p = q.screen(app, r.label);
            var v = q.written(r);
            const box: ui.Rect = .{ .x = p[0] - 52 * s, .y = p[1] - 14 * s, .w = 104 * s, .h = 28 * s };
            u.c.round(box.inset(-2 * s), 5 * s, theme.panel, 1);
            if (u.focus != 960) u.link(960, r.text);
            if (u.number(960, box, &v, if (r.kind == .angle) "°" else "mm")) q.retune(app, i, if (q.isRadius(r)) v * 2 else v);
            if (i < q.set.rules.items.len) q.name(&q.set.rules.items[i], u, 960);
            if (u.in.key(Key.enter) or u.in.key(Key.pad_enter) or u.in.key(Key.esc)) {
                q.editing = null;
                u.focus = 0;
            }
        } else {
            q.editing = null;
        };
    }
    fn glyph(kind: solver.Kind) ui.Icon {
        return switch (kind) {
            .together, .on => .together,
            .flat => .flat,
            .upright => .upright,
            .parallel => .parallel,
            .square => .square,
            .equal => .equal,
            .tangent => .tangent,
            .middle => .middle,
            .fixed => .fixed,
            .mirrored => .symmetric,
            else => .size,
        };
    }
    fn arrow(q: *Sketcher, app: *App, at: V2, dir: V2, color: u32) void {
        const n = 7 * app.ui.s / app.cam.scale;
        const d = m.scale2(dir, n / @max(1e-12, m.len2(dir)));
        const side: V2 = .{ -d[1] * 0.35, d[0] * 0.35 };
        app.stroke(q.frame.at(at), q.frame.at(at + d + side), color, 0.6 * app.ui.s);
        app.stroke(q.frame.at(at), q.frame.at(at + d - side), color, 0.6 * app.ui.s);
    }
    fn drawSize(q: *Sketcher, app: *App, r: Rule, color: u32) void {
        const all = q.set.entities.items;
        const thin = 0.5 * app.ui.s;
        const at: V2 = r.label;
        const f = q.frame;
        const dot = struct {
            fn dot(a: V2, b: V2) f64 {
                return @reduce(.Add, a * b);
            }
        }.dot;
        switch (r.kind) {
            .length, .width, .height, .gap => {
                var a: V2 = undefined;
                var b: V2 = undefined;
                if (r.kind == .gap) {
                    a = if (r.a.isLine()) m.scale2(solver.line(all, r.a)[0] + solver.line(all, r.a)[1], 0.5) else if (r.a.isPoint()) solver.point(all, r.a) else solver.circle(all, r.a).c;
                    const l = solver.line(all, r.b.?);
                    const d = m.scale2(l[1] - l[0], 1 / @max(1e-12, m.dist2(l[0], l[1])));
                    b = l[0] + m.scale2(d, dot(a - l[0], d));
                } else if (r.b) |e| {
                    a = solver.point(all, r.a);
                    b = solver.point(all, e);
                } else {
                    const l = solver.line(all, r.a);
                    a = l[0];
                    b = l[1];
                }
                const d: V2 = if (r.kind == .width) .{ 1, 0 } else if (r.kind == .height) .{ 0, 1 } else m.scale2(b - a, 1 / @max(1e-12, m.dist2(a, b)));
                const p = at + m.scale2(d, dot(a - at, d));
                const z = at + m.scale2(d, dot(b - at, d));
                app.stroke(f.at(a), f.at(p), color, thin * 0.8);
                app.stroke(f.at(b), f.at(z), color, thin * 0.8);
                app.stroke(f.at(p), f.at(z), color, thin);
                const t = dot(at - p, z - p) / @max(1e-12, dot(z - p, z - p));
                if (t < 0) app.stroke(f.at(p), f.at(at), color, thin);
                if (t > 1) app.stroke(f.at(z), f.at(at), color, thin);
                q.arrow(app, p, z - p, color);
                q.arrow(app, z, p - z, color);
            },
            .diameter => {
                const c = solver.circle(all, r.a);
                const v = at - c.c;
                const d = if (m.len2(v) < 1e-9) V2{ 1, 0 } else m.scale2(v, 1 / m.len2(v));
                const p = c.c - m.scale2(d, c.r);
                const z = c.c + m.scale2(d, c.r);
                app.stroke(f.at(p), f.at(if (m.len2(v) > c.r) at else z), color, thin);
                q.arrow(app, p, d, color);
                q.arrow(app, z, -d, color);
            },
            .angle => {
                const a = solver.line(all, r.a);
                const b = solver.line(all, r.b.?);
                const s = a[1] - a[0];
                const t = b[1] - b[0];
                const x = s[0] * t[1] - s[1] * t[0];
                if (@abs(x) < 1e-12) return;
                const w = b[0] - a[0];
                const o = a[0] + m.scale2(s, (w[0] * t[1] - w[1] * t[0]) / x);
                const radius = m.dist2(o, at);
                const from = std.math.atan2(s[1], s[0]);
                const turn = solver.between(a, b);
                const n = 24;
                var last = sk.polar(o, radius, from);
                for (1..n + 1) |i| {
                    const p = sk.polar(o, radius, from + turn * @as(f64, @floatFromInt(i)) / n);
                    app.stroke(f.at(last), f.at(p), color, thin);
                    last = p;
                }
                for ([2][2]V2{ a, b }, [2]f64{ from, from + turn }) |l, z| {
                    const p = sk.polar(o, radius, z);
                    const near = if (m.dist2(p, l[0]) < m.dist2(p, l[1])) l[0] else l[1];
                    if (m.toSegment(p, l[0], l[1]) > 1e-6) app.stroke(f.at(near), f.at(p), color, thin * 0.8);
                }
            },
            else => return,
        }
        var b: [80]u8 = undefined;
        const box = q.labelRect(app, r);
        app.ui.c.round(box, 4 * app.ui.s, theme.bar, 0.9);
        app.ui.c.centered(box, 14 * app.ui.s, q.sizeText(&b, r), if (color == theme.orange) theme.orange else theme.text);
    }
    fn drawSizes(q: *Sketcher, app: *App, s: Snap) void {
        const u = &app.ui;
        const e = q.pending(s.p) orelse return;
        const n = q.sizeCount();
        if (n == 0) return;
        for (u.in.typed) |ch| if (!u.typing() and (ch >= '0' and ch <= '9' or ch == '.' or ch == '-' or ch == '(')) {
            u.focusOn(900, "");
        };
        if (u.tab == .no and !u.typing() and u.in.key(Key.tab)) u.want = 900;
        var b: [8]sk.Size = undefined;
        const all = e.sizes(&b);
        const first = q.firstSize();
        for (all[first..][0..n], 0..) |z, i| {
            const r: ui.Rect = .{ .x = u.in.x + 22 * u.s, .y = u.in.y + 22 * u.s + 32 * u.s * @as(f32, @floatFromInt(i)), .w = 168 * u.s, .h = 28 * u.s };
            u.c.round(r, 4 * u.s, theme.panel, 1);
            u.c.textIn(.{ .x = r.x + 8 * u.s, .y = r.y, .w = 70 * u.s, .h = r.h }, 13 * u.s, z.name, if (q.locked[i]) theme.orange else theme.dim);
            var v = z.v;
            if (u.number(@intCast(900 + i), .{ .x = r.x + 74 * u.s, .y = r.y + 2 * u.s, .w = r.w - 76 * u.s, .h = r.h - 4 * u.s }, &v, z.unit)) {
                q.locked[i] = true;
                q.sizes[i] = v;
            }
        }
        if (u.in.key(Key.enter) or u.in.key(Key.pad_enter)) {
            u.focus = 0;
            const typed = q.locked[0] or q.locked[1];
            q.put(app, if (typed) .{ .p = s.p } else s);
        }
    }

    fn ruleName(kind: solver.Kind) []const u8 {
        return switch (kind) {
            .together => "Coincident",
            .on => "Point on a line",
            .flat => "Horizontal",
            .upright => "Vertical",
            .parallel => "Parallel",
            .square => "Perpendicular",
            .equal => "Equal",
            .tangent => "Tangent",
            .middle => "Midpoint",
            .fixed => "Fixed",
            .mirrored => "Symmetric",
            .length, .width, .height, .gap => "Distance",
            .diameter => "Diameter",
            .angle => "Angle",
        };
    }
    pub fn panel(q: *Sketcher, app: *App, p: *App.Panel) void {
        const u = &app.ui;
        const s = u.s;
        switch (q.tool) {
            .corner => {
                _ = p.number(940, "Radius", &q.radius, "mm");
                return p.note("Click a corner of the sketch. Double-click a radius later to change it.");
            },
            .offset => {
                _ = p.number(940, "Distance", &q.distance, "mm");
                if (q.chosen.items.len == 0) return p.note("Click a shape. A chain of lines and arcs goes together.");
                const h = p.halves(32);
                if (u.button(h[0], "Other side", .plain)) q.distance = -q.distance;
                if (u.button(h[1], "Add", .main)) q.addOffset(app);
                return;
            },
            .mirror => {
                p.value("Shapes", "{d}", .{q.chosen.items.len});
                if (!q.axis) {
                    if (q.chosen.items.len > 0 and u.button(p.row(32), "Next: the mirror line", .main)) q.axis = true;
                    return p.note("Click the shapes to mirror.");
                }
                const h = p.halves(32);
                if (u.button(h[0], "Across X axis", .plain)) return q.reflect(app, .{ .e = -1, .at = solver.side });
                if (u.button(h[1], "Across Y axis", .plain)) return q.reflect(app, .{ .e = -1, .at = solver.side + 1 });
                return p.note("Or click a straight line of the sketch.");
            },
            .trim => return p.note("Click a piece between two crossings to cut it off."),
            .size => return p.note("Click a line, a circle, or two shapes. Then click where the number goes and type it."),
            else => {},
        }
        if (q.tool == .polygon) {
            if (p.number(941, "Sides", &q.sides, "")) q.sides = @round(std.math.clamp(q.sides, 3, 100));
        }
        if (q.tool == .gear) {
            if (p.number(941, "Teeth", &q.teeth, "")) q.teeth = @round(std.math.clamp(q.teeth, 5, 300));
            if (p.number(942, "Module", &q.module, "mm")) q.module = std.math.clamp(q.module, 0.05, 100);
            if (p.number(943, "Bore", &q.bore, "mm")) q.bore = @max(0, q.bore);
            var t: [40]u8 = undefined;
            p.value("Pitch diameter", "{s} mm", .{m.show(&t, q.teeth * q.module)});
            p.value("Outside", "{s} mm", .{m.show(&t, (q.teeth + 2) * q.module)});
            _ = p.check("Construction lines", &q.guiding);
            _ = p.check("Attach to points", &app.prefs.attach);
            return p.note("Gears that run together need the same module. Tangent puts two gears at the right distance.");
        }
        if (q.tool.ties()) return p.note("Click the shapes. Lines, circles, points, and the axes can be used.");
        if (q.onlyEntity()) |i| {
            const e = q.set.entities.items[i];
            p.caption(switch (e) {
                .line => "Line",
                .rect => "Rectangle",
                .circle => "Circle",
                .slot => "Slot",
                .arc => "Arc",
                .polygon => "Polygon",
                .gear => "Gear",
            });
            var b: [8]sk.Size = undefined;
            const all = e.sizes(&b);
            for (all, 0..) |z, n| {
                var v = z.v;
                if (p.number(@intCast(920 + n), z.name, &v, z.unit)) return q.fitting(app, i, n, v);
            }
            var guide = q.set.guides.items[i];
            if (p.check("Construction line", &guide)) {
                q.remember();
                q.set.guides.items[i] = guide;
                q.refresh(app);
            }
            if (u.button(p.row(30), "Delete", .plain)) return q.removeChosen(app);
            var shown: usize = 0;
            for (q.set.rules.items, 0..) |r, n| if (r.uses(i)) {
                if (shown == 0) p.caption("Constraints");
                shown += 1;
                if (shown > 8) break;
                const line = p.row(20);
                ui.icon(&u.c, glyph(r.kind), line.x, line.y + 2 * s, 16 * s, theme.dim);
                u.c.textIn(.{ .x = line.x + 24 * s, .y = line.y, .w = line.w, .h = line.h }, 14 * s, if (r.kind == .middle and r.c != null) "Centered" else ruleName(r.kind), theme.text);
                const x: ui.Rect = .{ .x = line.x + line.w - 22 * s, .y = line.y, .w = 22 * s, .h = line.h };
                ui.icon(&u.c, .trash, x.x + 3 * s, x.y + 2 * s, 16 * s, if (u.over(x)) theme.red else theme.dim);
                if (u.clicked(x)) {
                    q.remember();
                    _ = q.set.rules.orderedRemove(n);
                    return q.refresh(app);
                }
            };
            return;
        }
        if (q.chosen.items.len > 1) {
            p.value("Chosen", "{d}", .{q.chosen.items.len});
            if (u.button(p.row(30), "Delete", .plain)) return q.removeChosen(app);
            return p.note("Pick a constraint above, or D for a dimension.");
        }
        if (q.part.len > 0) {
            var on = q.outline;
            if (p.check("Close areas with part edges", &on)) {
                q.remember();
                q.outline = on;
                q.refresh(app);
            }
        }
        if (q.set.rules.items.len > 0) {
            if (q.free == 0) p.wrapped("Every shape is fully defined.", theme.green) else p.value("Still free to move", "{d}", .{q.free});
        }
        if (q.tool.draws()) _ = p.check("Construction lines", &q.guiding);
        if (q.tool.draws()) _ = p.check("Attach to points", &app.prefs.attach);
        if (q.tool == .line or q.tool == .arc) _ = p.check("Snap to tangent", &app.prefs.tangent);
        p.note(switch (q.tool) {
            .select => "Drag points and shapes, or click one to type its sizes.",
            else => "Click to place, or type sizes while drawing. Shift: no snapping.",
        });
    }
};

pub fn nice(least: f64) f64 {
    const e = std.math.pow(f64, 10, @floor(std.math.log10(least)));
    for ([_]f64{ 1, 2, 5, 10 }) |n| if (n * e >= least * 0.999) return n * e;
    return 10 * e;
}
