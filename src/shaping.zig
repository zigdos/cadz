const std = @import("std");
const m = @import("math.zig");
const k = @import("kernel.zig");
const sk = @import("sketch.zig");
const solver = @import("solver.zig");
const V2 = m.V2;
const Entity = sk.Entity;
const Rule = solver.Rule;
const Ref = solver.Ref;
const Curves = std.ArrayListUnmanaged(k.Curve);

const tiny = 1e-6;
fn ref(i: usize, at: u8) Ref {
    return .{ .e = @intCast(i), .at = at };
}
fn near(p: V2, q: V2) bool {
    return m.dist2(p, q) < tiny;
}

pub const Set = struct {
    a: std.mem.Allocator,
    entities: std.ArrayListUnmanaged(Entity) = .empty,
    guides: std.ArrayListUnmanaged(bool) = .empty,
    rules: std.ArrayListUnmanaged(Rule) = .empty,

    pub fn deinit(s: *Set) void {
        s.entities.deinit(s.a);
        s.guides.deinit(s.a);
        s.rules.deinit(s.a);
    }
    pub fn clone(s: *const Set) !Set {
        var o: Set = .{ .a = s.a };
        errdefer o.deinit();
        o.entities = try s.entities.clone(s.a);
        o.guides = try s.guides.clone(s.a);
        o.rules = try s.rules.clone(s.a);
        return o;
    }
    pub fn add(s: *Set, e: Entity, guide: bool) !usize {
        try s.entities.append(s.a, e);
        errdefer _ = s.entities.pop();
        try s.guides.append(s.a, guide);
        return s.entities.items.len - 1;
    }
    pub fn remove(s: *Set, i: usize) void {
        _ = s.entities.orderedRemove(i);
        _ = s.guides.orderedRemove(i);
        var n: usize = 0;
        while (n < s.rules.items.len) {
            const r = &s.rules.items[n];
            if (r.uses(i)) {
                _ = s.rules.orderedRemove(n);
                continue;
            }
            const shift = struct {
                fn shift(q: Ref, gone: usize) Ref {
                    return .{ .e = if (q.e > @as(i32, @intCast(gone))) q.e - 1 else q.e, .at = q.at };
                }
            }.shift;
            r.a = shift(r.a, i);
            if (r.b) |b| r.b = shift(b, i);
            if (r.c) |c| r.c = shift(c, i);
            n += 1;
        }
    }

    pub fn settle(s: *Set, held: ?solver.Held) !solver.State {
        return solver.solve(s.a, s.entities.items, s.rules.items, held);
    }
    pub fn rule(s: *Set, r: Rule) !void {
        const was = try s.settle(null);
        try s.rules.append(s.a, r);
        errdefer _ = s.rules.pop();
        const all = try s.a.dupe(Entity, s.entities.items);
        defer s.a.free(all);
        const now = try s.settle(null);
        if (now.rank == was.rank) {
            @memcpy(s.entities.items, all);
            return error.Known;
        }
    }
    fn hint(s: *Set, r: Rule) void {
        s.rule(r) catch {};
    }

    fn moved(s: *const Set, q: Ref, gone: usize, first: usize) ?Ref {
        if (q.e != @as(i32, @intCast(gone))) return q;
        const all = s.entities.items;
        for (all[first..], first..) |e, i| {
            if (q.isPoint()) {
                var b: [5]V2 = undefined;
                for (e.handles(&b), 0..) |h, at| if (near(h, solver.point(all, q))) return ref(i, @intCast(at));
            } else if (q.isLine()) {
                if (e != .line) continue;
                const l = solver.line(all, q);
                if (m.toSegment(e.line.a, l[0], l[1]) < tiny and m.toSegment(e.line.b, l[0], l[1]) < tiny) return ref(i, solver.side);
            } else if (e == .arc or e == .circle) {
                const c = solver.circle(all, q);
                const o = solver.circle(all, ref(i, solver.curve));
                if (near(c.c, o.c) and @abs(c.r - o.r) < tiny) return ref(i, solver.curve);
            }
        }
        return null;
    }
    fn holds(s: *const Set, r: Rule) bool {
        const all = s.entities.items;
        return switch (r.kind) {
            .length, .width, .height, .gap, .diameter => @abs(solver.now(all, r) - r.v) < 1e-5,
            .equal => if (r.a.isLine()) blk: {
                const p = solver.line(all, r.a);
                const q = solver.line(all, r.b.?);
                break :blk @abs(m.dist2(p[0], p[1]) - m.dist2(q[0], q[1])) < 1e-5;
            } else true,
            .middle => m.dist2(solver.point(all, r.a), solver.halfway(all, r)) < 1e-5,
            else => true,
        };
    }
    fn replace(s: *Set, i: usize, news: []const Entity) !usize {
        const first = s.entities.items.len;
        const guide = s.guides.items[i];
        for (news) |e| _ = try s.add(e, guide);
        var n: usize = 0;
        while (n < s.rules.items.len) {
            var r = s.rules.items[n];
            const kept = blk: {
                r.a = s.moved(r.a, i, first) orelse break :blk false;
                if (r.b) |b| r.b = s.moved(b, i, first) orelse break :blk false;
                if (r.c) |c| r.c = s.moved(c, i, first) orelse break :blk false;
                break :blk s.holds(r);
            };
            if (!kept) {
                _ = s.rules.orderedRemove(n);
                continue;
            }
            s.rules.items[n] = r;
            n += 1;
        }
        s.remove(i);
        return first - 1;
    }
    pub fn join(s: *Set, from: usize) void {
        const all = s.entities.items;
        if (all.len - from > 80) return;
        for (all[from..], from..) |e, i| for (all[i + 1 ..], i + 1..) |f, j| {
            if (e != .line and e != .arc or f != .line and f != .arc) continue;
            for (0..2) |x| for (0..2) |y| {
                const p = ref(i, @intCast(x));
                const q = ref(j, @intCast(y));
                if (near(solver.point(s.entities.items, p), solver.point(s.entities.items, q))) s.hint(.{ .kind = .together, .a = p, .b = q });
            };
        };
    }
    pub fn explode(s: *Set, i: usize) !usize {
        const e = s.entities.items[i];
        if (e != .rect and e != .slot and e != .polygon and e != .gear) return i;
        var c: Curves = .empty;
        defer c.deinit(s.a);
        try e.curves(&c, s.a);
        const all = try s.a.alloc(Entity, c.items.len);
        defer s.a.free(all);
        for (c.items, all) |q, *o| o.* = fromCurve(q).?;
        const at = try s.replace(i, all);
        s.join(at);
        if (e == .rect) for (0..4) |n| s.hint(.{ .kind = if (n % 2 == 0) .flat else .upright, .a = ref(at + n, solver.side) });
        return at;
    }

    pub fn trim(s: *Set, which: usize, at: V2) !void {
        const from = try s.explode(which);
        var i = from;
        if (from != which or s.entities.items.len > from + 1) for (s.entities.items[from..], from..) |e, n| {
            if (e.distance(at) < s.entities.items[i].distance(at)) i = n;
        };
        var cuts: std.ArrayListUnmanaged(f64) = .empty;
        defer cuts.deinit(s.a);
        const e = s.entities.items[i];
        const mine = (try one(e)) orelse return error.Nothing;
        var c: Curves = .empty;
        defer c.deinit(s.a);
        for (s.entities.items, 0..) |o, n| if (n != i) try o.curves(&c, s.a);
        for (c.items) |q| try crossings(s.a, mine, q, &cuts);
        std.sort.block(f64, cuts.items, {}, std.sort.asc(f64));
        const t = param(mine, at);
        if (e == .circle) {
            var n: usize = 0;
            while (n + 1 < cuts.items.len) if (cuts.items[n + 1] - cuts.items[n] < 1e-7) {
                _ = cuts.orderedRemove(n);
            } else {
                n += 1;
            };
            if (cuts.items.len < 2) return s.remove(i);
            var lo = cuts.items[cuts.items.len - 1] - 1;
            var hi = cuts.items[0];
            for (cuts.items, 0..) |v, j| if (v <= t) {
                lo = v;
                hi = if (j + 1 < cuts.items.len) cuts.items[j + 1] else cuts.items[0] + 1;
            };
            const x = e.circle;
            _ = try s.replace(i, &.{.{ .arc = .{ .c = x.c, .r = x.r, .from = hi * std.math.tau, .to = (lo + 1) * std.math.tau } }});
            return;
        }
        var lo: f64 = 0;
        var hi: f64 = 1;
        for (cuts.items) |v| {
            if (v < 1e-7 or v > 1 - 1e-7) continue;
            if (v <= t) lo = v;
            if (v > t and hi == 1) hi = v;
        }
        var left: [2]Entity = undefined;
        var n: usize = 0;
        for ([2][2]f64{ .{ 0, lo }, .{ hi, 1 } }) |z| if (z[1] - z[0] > 1e-7) {
            left[n] = part(e, z[0], z[1]);
            n += 1;
        };
        if (n == 0) return s.remove(i);
        _ = try s.replace(i, left[0..n]);
    }

    pub const Corner = struct { a: Ref, b: Ref };
    pub fn cornerAt(s: *const Set, p: V2, within: f64) ?Corner {
        const all = s.entities.items;
        var best: ?Corner = null;
        var d = within;
        for (all, 0..) |e, i| {
            if (e == .rect) for (sk.corners(e.rect.a, e.rect.b), 0..) |c, n| if (m.dist2(c, p) < d) {
                d = m.dist2(c, p);
                best = .{ .a = ref(i, @intCast(n)), .b = ref(i, @intCast(n)) };
            };
            if (e != .line) continue;
            for (0..2) |x| {
                const c: V2 = if (x == 0) e.line.a else e.line.b;
                if (m.dist2(c, p) >= d) continue;
                for (all, 0..) |f, j| if (j != i and f == .line) for (0..2) |y| {
                    if (!near(c, if (y == 0) f.line.a else f.line.b)) continue;
                    d = m.dist2(c, p);
                    best = .{ .a = ref(i, @intCast(x)), .b = ref(j, @intCast(y)) };
                };
            }
        }
        return best;
    }
    pub fn corner(s: *Set, c: Corner, r: f64) !void {
        var a = c.a;
        var b = c.b;
        if (a.e == b.e) {
            const n = a.at;
            const at = try s.explode(@intCast(a.e));
            a = ref(at + (n + 3) % 4, 1);
            b = ref(at + n, 0);
        }
        const all = s.entities.items;
        const o = solver.point(all, a);
        const u = solver.point(all, .{ .e = a.e, .at = 1 - a.at }) - o;
        const v = solver.point(all, .{ .e = b.e, .at = 1 - b.at }) - o;
        const lu = m.len2(u);
        const lv = m.len2(v);
        const cos = std.math.clamp(@reduce(.Add, u * v) / (lu * lv), -1, 1);
        const half = std.math.acos(cos) / 2;
        if (half < 0.01 or half > std.math.pi / 2.0 - 0.001) return error.NoCorner;
        const back = r / @tan(half);
        if (r <= 0 or back > @min(lu, lv) - 1e-6) return error.TooBig;
        const p = o + m.scale2(u, back / lu);
        const q = o + m.scale2(v, back / lv);
        const way = m.scale2(u, 1 / lu) + m.scale2(v, 1 / lv);
        const center = o + m.scale2(way, r / @sin(half) / m.len2(way));
        const e = sk.arcThrough(p, center - m.scale2(way, r / m.len2(way)), q) orelse return error.NoCorner;
        const lines = [2]Ref{ .{ .e = a.e, .at = solver.side }, .{ .e = b.e, .at = solver.side } };
        const corners = [2]Ref{ a, b };
        var n: usize = 0;
        while (n < s.rules.items.len) {
            const x = &s.rules.items[n];
            const gone = for ([3]?Ref{ x.a, x.b, x.c }) |z| {
                if (z) |w| if (w.same(a) or w.same(b)) break true;
            } else false;
            const long = (x.kind == .length or x.kind == .equal or x.kind == .middle and x.c == null) and (x.uses(@intCast(a.e)) or x.uses(@intCast(b.e)));
            if ((gone or long) and !s.keepSize(x, corners, lines)) _ = s.rules.orderedRemove(n) else n += 1;
        }
        all[@intCast(a.e)].setHandle(a.at, p);
        all[@intCast(b.e)].setHandle(b.at, q);
        const i = try s.add(e, s.guides.items[@intCast(a.e)]);
        const swap = !near(solver.point(s.entities.items, ref(i, 0)), p);
        const ja = ref(i, if (swap) 1 else 0);
        const jb = ref(i, if (swap) 0 else 1);
        s.hint(.{ .kind = .together, .a = a, .b = ja });
        s.hint(.{ .kind = .together, .a = b, .b = jb });
        s.hint(.{ .kind = .tangent, .a = .{ .e = a.e, .at = solver.side }, .b = ref(i, solver.curve), .c = ja });
        s.hint(.{ .kind = .tangent, .a = .{ .e = b.e, .at = solver.side }, .b = ref(i, solver.curve), .c = jb });
        s.hint(.{ .kind = .diameter, .a = ref(i, solver.curve), .v = 2 * r, .label = center + m.scale2(way, r * 0.8 / m.len2(way)) });
    }

    fn keepSize(s: *const Set, x: *Rule, corners: [2]Ref, lines: [2]Ref) bool {
        const all = s.entities.items;
        const is = struct {
            fn is(q: Ref, two: [2]Ref) bool {
                return q.same(two[0]) or q.same(two[1]);
            }
        }.is;
        const way = struct {
            fn way(e: []const Entity, r: Ref) V2 {
                const l = solver.line(e, r);
                return m.scale2(l[1] - l[0], 1 / @max(1e-12, m.dist2(l[0], l[1])));
            }
        }.way;
        switch (x.kind) {
            .length => {
                if (x.b != null) return false;
                const n: usize = if (x.a.same(lines[0])) 0 else if (x.a.same(lines[1])) 1 else return false;
                if (@abs(@reduce(.Add, way(all, lines[0]) * way(all, lines[1]))) > 1e-9) return false;
                x.kind = .gap;
                x.a = .{ .e = lines[n].e, .at = 1 - corners[n].at };
                x.b = lines[1 - n];
                return true;
            },
            .width, .height => {
                const mine = is(x.a, corners);
                const far = if (mine) x.b.? else x.a;
                if (mine == is(x.b.?, corners)) return false;
                const axis: usize = if (x.kind == .width) 0 else 1;
                for (lines) |l| if (@abs(way(all, l)[axis]) < 1e-9 and l.e != far.e) {
                    x.* = .{ .kind = .gap, .a = far, .b = l, .v = x.v, .label = x.label };
                    return true;
                };
                return false;
            },
            .gap => {
                const to = x.b orelse return false;
                if (!is(x.a, corners)) return false;
                const u = way(all, to);
                for (lines) |l| {
                    const v = way(all, l);
                    if (!l.same(to) and @abs(u[0] * v[1] - u[1] * v[0]) < 1e-9) {
                        x.a = l;
                        return true;
                    }
                }
                return false;
            },
            else => return false,
        }
    }

    pub fn mirror(s: *Set, some: []const usize, axis: Ref) !void {
        const l = solver.line(s.entities.items, axis);
        const d = m.scale2(l[1] - l[0], 1 / @max(1e-12, m.dist2(l[0], l[1])));
        const flip = struct {
            fn flip(p: V2, o: V2, u: V2) V2 {
                const q = p - o;
                return o + m.scale2(u, 2 * @reduce(.Add, q * u)) - q;
            }
        }.flip;
        for (some) |i| {
            const e = s.entities.items[i];
            if (e == .rect and @min(@abs(d[0]), @abs(d[1])) > 1e-9) {
                for (0..4) |n| {
                    const q = solver.line(s.entities.items, ref(i, @intCast(solver.side + n)));
                    _ = try s.add(.{ .line = .{ .a = flip(q[0], l[0], d), .b = flip(q[1], l[0], d) } }, s.guides.items[i]);
                }
                s.join(s.entities.items.len - 4);
                continue;
            }
            var o = e;
            switch (o) {
                inline .line, .rect, .slot => |*x| {
                    x.a = flip(x.a, l[0], d);
                    x.b = flip(x.b, l[0], d);
                },
                .circle => |*x| x.c = flip(x.c, l[0], d),
                inline .polygon, .gear => |*x| {
                    x.c = flip(x.c, l[0], d);
                    x.turn = 2 * std.math.atan2(d[1], d[0]) - x.turn;
                },
                .arc => |*x| {
                    const turn = 2 * std.math.atan2(d[1], d[0]);
                    x.* = .{ .c = flip(x.c, l[0], d), .r = x.r, .from = turn - x.to, .to = turn - x.from };
                },
            }
            const n = try s.add(o, s.guides.items[i]);
            const pairs: []const [2]u8 = switch (e) {
                .line, .slot, .polygon, .gear => &.{ .{ 0, 0 }, .{ 1, 1 } },
                .rect => &.{ .{ 0, 0 }, .{ 2, 2 } },
                .circle => &.{.{ 0, 0 }},
                .arc => &.{ .{ 2, 2 }, .{ 0, 1 }, .{ 1, 0 } },
            };
            for (pairs) |p| s.hint(.{ .kind = .mirrored, .a = ref(i, p[0]), .b = ref(n, p[1]), .c = axis });
            if (e == .circle or e == .slot) s.hint(.{ .kind = .equal, .a = ref(i, solver.curve), .b = ref(n, solver.curve) });
        }
    }

    pub fn chain(s: *const Set, i: usize, out: *std.ArrayListUnmanaged(usize)) !void {
        const all = s.entities.items;
        try out.append(s.a, i);
        if (all[i] != .line and all[i] != .arc) return;
        var n: usize = 0;
        while (n < out.items.len) : (n += 1) for (all, 0..) |e, j| {
            if (e != .line and e != .arc or s.guides.items[j] != s.guides.items[i] or std.mem.indexOfScalar(usize, out.items, j) != null) continue;
            const touching = for (0..2) |x| {
                if (for (0..2) |y| {
                    if (near(solver.point(all, ref(out.items[n], @intCast(x))), solver.point(all, ref(j, @intCast(y))))) break true;
                } else false) break true;
            } else false;
            if (touching) try out.append(s.a, j);
        };
    }
    pub fn offset(s: *const Set, some: []const usize, by: f64) ![]Entity {
        if (some.len == 1) {
            var e = s.entities.items[some[0]];
            switch (e) {
                .rect => |*q| for (0..2) |i| {
                    const w = q.b[i] - q.a[i];
                    const d = std.math.sign(w) * by;
                    q.a[i] -= d;
                    q.b[i] += d;
                    if ((q.b[i] - q.a[i]) * w <= 1e-9) return error.Kernel;
                },
                inline .circle, .slot => |*q| {
                    q.r += by;
                    if (q.r <= 1e-6) return error.Kernel;
                },
                else => {},
            }
            if (e == .polygon) {
                e.polygon.offset(by);
                if (e.polygon.r <= 1e-6) return error.Kernel;
            }
            if (e != .line and e != .arc and e != .gear) return s.a.dupe(Entity, &.{e});
        }
        var c: Curves = .empty;
        defer c.deinit(s.a);
        for (some) |i| try s.entities.items[i].curves(&c, s.a);
        var out: k.Curves = .{ .a = s.a };
        defer out.deinit();
        try k.offset(c.items, by, &out);
        var all: std.ArrayListUnmanaged(Entity) = .empty;
        errdefer all.deinit(s.a);
        for (out.list.items) |q| if (fromCurve(q)) |e| if (!e.nothing()) try all.append(s.a, e);
        return all.toOwnedSlice(s.a);
    }
};

pub fn fromCurve(c: k.Curve) ?Entity {
    return switch (c.kind) {
        k.c.CZ_LINE => .{ .line = .{ .a = c.p, .b = c.q } },
        k.c.CZ_CIRCLE => .{ .circle = .{ .c = c.p, .r = c.r } },
        else => sk.arcThrough(c.p, c.m, c.q) orelse .{ .line = .{ .a = c.p, .b = c.q } },
    };
}
fn one(e: Entity) !?k.Curve {
    var b: [8 * @sizeOf(k.Curve)]u8 align(16) = undefined;
    var fixed = std.heap.FixedBufferAllocator.init(&b);
    var c = try Curves.initCapacity(fixed.allocator(), 4);
    try e.curves(&c, fixed.allocator());
    return if (c.items.len == 1) c.items[0] else null;
}
fn part(e: Entity, lo: f64, hi: f64) Entity {
    switch (e) {
        .line => |l| {
            const d = @as(V2, l.b) - @as(V2, l.a);
            return .{ .line = .{ .a = @as(V2, l.a) + m.scale2(d, lo), .b = @as(V2, l.a) + m.scale2(d, hi) } };
        },
        .arc => |c| {
            const turn = sk.sweepOf(c.from, c.to);
            return .{ .arc = .{ .c = c.c, .r = c.r, .from = c.from + turn * lo, .to = c.from + turn * hi } };
        },
        else => return e,
    }
}
fn param(c: k.Curve, p: V2) f64 {
    if (c.kind == k.c.CZ_LINE) {
        const d = @as(V2, c.q) - @as(V2, c.p);
        return @reduce(.Add, (p - @as(V2, c.p)) * d) / @max(1e-18, @reduce(.Add, d * d));
    }
    const arc = sk.arcOf(c).?;
    const v = p - arc.c;
    const w = @mod(std.math.atan2(v[1], v[0]) - arc.from, std.math.tau);
    const x = w / arc.turn;
    return if (x > 1 and std.math.tau - w < (std.math.tau - arc.turn) / 2) (w - std.math.tau) / arc.turn else x;
}
fn crossings(a: std.mem.Allocator, x: k.Curve, y: k.Curve, out: *std.ArrayListUnmanaged(f64)) !void {
    var p: [2]V2 = undefined;
    var n: usize = 0;
    const straight = k.c.CZ_LINE;
    if (x.kind == straight and y.kind == straight) {
        const u = @as(V2, x.q) - @as(V2, x.p);
        const v = @as(V2, y.q) - @as(V2, y.p);
        const d = u[0] * v[1] - u[1] * v[0];
        if (@abs(d) < 1e-12) return;
        const w = @as(V2, y.p) - @as(V2, x.p);
        p[0] = @as(V2, x.p) + m.scale2(u, (w[0] * v[1] - w[1] * v[0]) / d);
        n = 1;
    } else if (x.kind == straight or y.kind == straight) {
        const l = if (x.kind == straight) x else y;
        const c = sk.arcOf(if (x.kind == straight) y else x) orelse return;
        const u = @as(V2, l.q) - @as(V2, l.p);
        const w = @as(V2, l.p) - c.c;
        const uu = @reduce(.Add, u * u);
        const half = @reduce(.Add, u * w);
        const d = half * half - uu * (@reduce(.Add, w * w) - c.r * c.r);
        if (d < 0 or uu < 1e-18) return;
        for ([2]f64{ -@sqrt(d), @sqrt(d) }, &p) |q, *o| o.* = @as(V2, l.p) + m.scale2(u, (-half + q) / uu);
        n = 2;
    } else {
        const c = sk.arcOf(x) orelse return;
        const e = sk.arcOf(y) orelse return;
        const v = e.c - c.c;
        const d = m.len2(v);
        if (d < 1e-9 or d > c.r + e.r or d < @abs(c.r - e.r)) return;
        const along = (c.r * c.r - e.r * e.r + d * d) / (2 * d);
        const h = @sqrt(@max(0, c.r * c.r - along * along));
        const o = c.c + m.scale2(v, along / d);
        const q = m.scale2(V2{ -v[1], v[0] }, h / d);
        p = .{ o + q, o - q };
        n = 2;
    }
    for (p[0..n]) |q| {
        const s = param(x, q);
        const t = param(y, q);
        if (t < -1e-7 or t > 1 + 1e-7 or s < -1e-7 or s > 1 + 1e-7) continue;
        try out.append(a, s);
    }
}

const testing = std.testing;
fn lengths(s: *const Set) f64 {
    var sum: f64 = 0;
    for (s.entities.items) |e| switch (e) {
        .line => |l| sum += m.dist2(l.a, l.b),
        .arc => |c| sum += c.r * sk.sweepOf(c.from, c.to),
        else => {},
    };
    return sum;
}
test "trim lines, circles, rectangles" {
    var s: Set = .{ .a = testing.allocator };
    defer s.deinit();
    _ = try s.add(.{ .line = .{ .a = .{ -10, 0 }, .b = .{ 10, 0 } } }, false);
    _ = try s.add(.{ .circle = .{ .c = .{ 0, 0 }, .r = 5 } }, false);
    try s.trim(0, .{ 1, 0 });
    try testing.expectEqual(3, s.entities.items.len);
    try testing.expectApproxEqAbs(10, lengths(&s), 1e-9);
    try s.trim(0, .{ 0, 5 });
    try testing.expectEqual(3, s.entities.items.len);
    try testing.expectApproxEqAbs(10 + 5 * std.math.pi, lengths(&s), 1e-9);
    try testing.expect(s.entities.items[2].distance(.{ 0, -5 }) < 1e-9);
    try testing.expect(s.entities.items[2].distance(.{ 0, 5 }) > 1);
    var q: Set = .{ .a = testing.allocator };
    defer q.deinit();
    _ = try q.add(.{ .rect = .{ .a = .{ 0, 0 }, .b = .{ 20, 10 } } }, false);
    _ = try q.add(.{ .line = .{ .a = .{ 5, -5 }, .b = .{ 5, 15 } } }, false);
    try q.trim(0, .{ 2, 0 });
    try testing.expectApproxEqAbs(20 + 60 - 5, lengths(&q), 1e-9);
    try testing.expectEqual(5, q.entities.items.len);
    try testing.expect(q.rules.items.len >= 6);
    _ = try q.settle(null);
}
test "a centered rectangle stays centered, whole or in pieces" {
    const t = std.testing;
    var s: Set = .{ .a = t.allocator };
    defer s.deinit();
    _ = try s.add(.{ .rect = .{ .a = .{ -10, -5 }, .b = .{ 10, 5 } } }, false);
    try s.rule(.{ .kind = .middle, .a = .{ .e = -1 }, .b = ref(0, 0), .c = ref(0, 2) });
    try s.rule(.{ .kind = .width, .a = ref(0, 0), .b = ref(0, 2), .v = 30 });
    try t.expect(near(.{ s.entities.items[0].rect.a[0], s.entities.items[0].rect.b[0] }, .{ -15, 15 }));
    _ = try s.explode(0);
    for (s.rules.items) |*r| if (r.kind == .width) {
        r.v = 40;
    };
    _ = try s.settle(null);
    var lo: f64 = 0;
    var hi: f64 = 0;
    for (s.entities.items) |e| for ([2][2]f64{ e.line.a, e.line.b }) |p| {
        lo = @min(lo, p[0]);
        hi = @max(hi, p[0]);
    };
    try t.expect(near(.{ lo, hi }, .{ -20, 20 }));
}

test "corners get round and stay so" {
    var s: Set = .{ .a = testing.allocator };
    defer s.deinit();
    _ = try s.add(.{ .rect = .{ .a = .{ 0, 0 }, .b = .{ 20, 10 } } }, false);
    try s.corner(s.cornerAt(.{ 20.1, 9.9 }, 1).?, 3);
    try testing.expectEqual(5, s.entities.items.len);
    try testing.expectApproxEqAbs(60 - 6 + 1.5 * std.math.pi, lengths(&s), 1e-6);
    try testing.expect(s.cornerAt(.{ 20, 10 }, 1) == null);
    try testing.expectError(error.TooBig, s.corner(s.cornerAt(.{ 0, 0 }, 1).?, 30));
    for ([_]Ref{ ref(0, 0), ref(1, 0), ref(2, 1) }) |q| {
        const p = solver.point(s.entities.items, q);
        try s.rules.append(s.a, .{ .kind = .fixed, .a = q, .v = p[0], .w = p[1] });
    }
    for (s.rules.items) |*r| if (r.kind == .diameter) {
        r.v = 4;
    };
    _ = try s.settle(null);
    try testing.expectApproxEqAbs(60 - 4 + std.math.pi, lengths(&s), 1e-5);
}
test "rounding all corners keeps the size" {
    var s: Set = .{ .a = testing.allocator };
    defer s.deinit();
    _ = try s.add(.{ .rect = .{ .a = .{ 0, 0 }, .b = .{ 20, 10 } } }, false);
    try s.rule(.{ .kind = .width, .a = ref(0, 0), .b = ref(0, 2), .v = 20 });
    try s.rule(.{ .kind = .height, .a = ref(0, 0), .b = ref(0, 2), .v = 10 });
    for ([_]V2{ .{ 0, 0 }, .{ 20, 0 }, .{ 20, 10 }, .{ 0, 10 } }) |p| try s.corner(s.cornerAt(p, 1).?, 2);
    var sized: usize = 0;
    for (s.rules.items) |*r| if (r.kind == .gap) {
        sized += 1;
        r.v *= 2;
    };
    try testing.expectEqual(2, sized);
    _ = try s.settle(null);
    try testing.expectApproxEqAbs(120 - 16 + 4 * std.math.pi, lengths(&s), 1e-5);
}
test "mirror and offset" {
    var s: Set = .{ .a = testing.allocator };
    defer s.deinit();
    _ = try s.add(.{ .line = .{ .a = .{ 0, 0 }, .b = .{ 3, 10 } } }, true);
    _ = try s.add(.{ .arc = .{ .c = .{ 20, 0 }, .r = 5, .from = 0.2, .to = 2 } }, false);
    _ = try s.add(.{ .circle = .{ .c = .{ 9, 3 }, .r = 2 } }, false);
    try s.mirror(&.{ 1, 2 }, ref(0, solver.side));
    try testing.expectEqual(5, s.entities.items.len);
    s.entities.items[2].circle = .{ .c = .{ 12, 4 }, .r = 3 };
    _ = try s.settle(.{ .e = 2 });
    try testing.expectApproxEqAbs(3, s.entities.items[4].circle.r, 0.01);

    var q: Set = .{ .a = testing.allocator };
    defer q.deinit();
    _ = try q.add(.{ .rect = .{ .a = .{ 0, 0 }, .b = .{ 20, 10 } } }, false);
    const at = try q.explode(0);
    var all: std.ArrayListUnmanaged(usize) = .empty;
    defer all.deinit(testing.allocator);
    try q.chain(at, &all);
    try testing.expectEqual(4, all.items.len);
    var sum: f64 = 0;
    for ([_]f64{ 2, -2 }) |by| {
        const o = try q.offset(all.items, by);
        defer testing.allocator.free(o);
        try testing.expectEqual(4, o.len);
        for (o) |e| sum += m.dist2(e.line.a, e.line.b);
    }
    try testing.expectApproxEqAbs(76 + 44, sum, 1e-6);
}
