const std = @import("std");
const m = @import("math.zig");
const sk = @import("sketch.zig");
const V2 = m.V2;
const Entity = sk.Entity;

pub const side = 10;
pub const curve = 20;
pub const Ref = struct {
    e: i32,
    at: u8 = 0,

    pub fn isPoint(r: Ref) bool {
        return r.at < side;
    }
    pub fn isLine(r: Ref) bool {
        return r.at >= side and r.at < curve;
    }
    pub fn same(r: Ref, q: Ref) bool {
        return r.e == q.e and r.at == q.at;
    }
};
pub const Kind = enum { together, on, flat, upright, parallel, square, equal, tangent, middle, fixed, mirrored, length, width, height, gap, diameter, angle };
pub const Rule = struct {
    kind: Kind,
    a: Ref,
    b: ?Ref = null,
    c: ?Ref = null,
    v: f64 = 0,
    w: f64 = 0,
    label: [2]f64 = .{ 0, 0 },
    text: []const u8 = "",

    pub fn sized(r: Rule) bool {
        return switch (r.kind) {
            .length, .width, .height, .gap, .diameter, .angle => true,
            else => false,
        };
    }
    pub fn uses(r: Rule, e: usize) bool {
        inline for (.{ r.a, r.b orelse r.a, r.c orelse r.a }) |q| if (q.e == @as(i32, @intCast(e))) return true;
        return false;
    }
};

pub fn point(all: []const Entity, r: Ref) V2 {
    if (r.e < 0) return .{ 0, 0 };
    var b: [5]V2 = undefined;
    const h = all[@intCast(r.e)].handles(&b);
    return h[@min(r.at, h.len - 1)];
}
pub fn line(all: []const Entity, r: Ref) [2]V2 {
    if (r.e < 0) return .{ .{ 0, 0 }, if (r.at == side) .{ 1, 0 } else .{ 0, 1 } };
    return switch (all[@intCast(r.e)]) {
        .line => |l| .{ l.a, l.b },
        .rect => |q| blk: {
            const c = sk.corners(q.a, q.b);
            const i: usize = (r.at - side) & 3;
            break :blk .{ c[i], c[(i + 1) & 3] };
        },
        .slot => |s| .{ s.a, s.b },
        .polygon => |g| .{ g.corner(r.at - side), g.corner(r.at - side + 1) },
        else => .{ .{ 0, 0 }, .{ 1, 0 } },
    };
}
pub const Circle = struct { c: V2, r: f64 };
pub fn circle(all: []const Entity, r: Ref) Circle {
    return switch (all[@intCast(@max(0, r.e))]) {
        .circle => |c| .{ .c = c.c, .r = c.r },
        .arc => |c| .{ .c = c.c, .r = c.r },
        .slot => |s| .{ .c = s.a, .r = s.r },
        .polygon => |g| .{ .c = g.c, .r = g.r },
        .gear => |g| .{ .c = g.c, .r = g.radius() },
        else => .{ .c = .{ 0, 0 }, .r = 1 },
    };
}
pub fn count(r: Rule) usize {
    return switch (r.kind) {
        .together, .middle, .fixed, .mirrored => 2,
        else => 1,
    };
}
fn unit(v: V2) V2 {
    return m.scale2(v, 1 / @max(1e-12, m.len2(v)));
}
fn crossed(a: V2, b: V2) f64 {
    return a[0] * b[1] - a[1] * b[0];
}
fn dot(a: V2, b: V2) f64 {
    return @reduce(.Add, a * b);
}
fn away(p: V2, l: [2]V2) f64 {
    return crossed(unit(l[1] - l[0]), p - l[0]);
}
pub fn halfway(all: []const Entity, r: Rule) V2 {
    const l = if (r.c) |c| .{ point(all, r.b.?), point(all, c) } else line(all, r.b.?);
    return m.scale2(l[0] + l[1], 0.5);
}
fn ends(all: []const Entity, r: Rule) [2]V2 {
    return if (r.b) |b| .{ point(all, r.a), point(all, b) } else line(all, r.a);
}
const arm = 20;
fn wrap(w: f64) f64 {
    return @mod(w + std.math.pi, std.math.tau) - std.math.pi;
}
pub fn between(a: [2]V2, b: [2]V2) f64 {
    const u = a[1] - a[0];
    const v = b[1] - b[0];
    return std.math.atan2(crossed(u, v), dot(u, v));
}
pub fn now(all: []const Entity, r: Rule) f64 {
    return switch (r.kind) {
        .length => blk: {
            const e = ends(all, r);
            break :blk m.dist2(e[0], e[1]);
        },
        .width => @abs(ends(all, r)[1][0] - ends(all, r)[0][0]),
        .height => @abs(ends(all, r)[1][1] - ends(all, r)[0][1]),
        .gap => @abs(away(if (r.a.isLine()) line(all, r.a)[0] else if (r.a.isPoint()) point(all, r.a) else circle(all, r.a).c, line(all, r.b.?))),
        .diameter => circle(all, r.a).r * 2,
        .angle => std.math.radiansToDegrees(between(line(all, r.a), line(all, r.b.?))),
        else => 0,
    };
}
fn off(all: []const Entity, r: Rule, out: *[2]f64) void {
    out.* = .{ 0, 0 };
    switch (r.kind) {
        .together => out.* = point(all, r.a) - point(all, r.b.?),
        .on => {
            const p = point(all, r.a);
            const b = r.b.?;
            if (b.isLine()) out[0] = away(p, line(all, b)) else {
                const c = circle(all, b);
                out[0] = m.dist2(p, c.c) - c.r;
            }
        },
        .flat => out[0] = ends(all, r)[1][1] - ends(all, r)[0][1],
        .upright => out[0] = ends(all, r)[1][0] - ends(all, r)[0][0],
        .parallel, .square => {
            const a = line(all, r.a);
            const b = line(all, r.b.?);
            const u = unit(a[1] - a[0]);
            const v = unit(b[1] - b[0]);
            out[0] = arm * if (r.kind == .parallel) crossed(u, v) else dot(u, v);
        },
        .equal => if (r.a.isLine()) {
            const a = line(all, r.a);
            const b = line(all, r.b.?);
            out[0] = m.dist2(a[0], a[1]) - m.dist2(b[0], b[1]);
        } else {
            out[0] = circle(all, r.a).r - circle(all, r.b.?).r;
        },
        .tangent => {
            const b = circle(all, r.b.?);
            if (r.c) |joint| {
                const p = point(all, joint);
                const v = unit(p - b.c);
                if (r.a.isLine()) {
                    const l = line(all, r.a);
                    out[0] = arm * dot(unit(l[1] - l[0]), v);
                } else out[0] = arm * crossed(unit(p - circle(all, r.a).c), v);
            } else if (r.a.isLine()) {
                out[0] = @abs(away(b.c, line(all, r.a))) - b.r;
            } else {
                const a = circle(all, r.a);
                const d = m.dist2(a.c, b.c);
                const outer = d - a.r - b.r;
                const inner = d - @abs(a.r - b.r);
                out[0] = if (@abs(outer) < @abs(inner)) outer else inner;
            }
        },
        .middle => {
            out.* = point(all, r.a) - halfway(all, r);
        },
        .fixed => out.* = point(all, r.a) - V2{ r.v, r.w },
        .mirrored => {
            const p = point(all, r.a);
            const q = point(all, r.b.?);
            const l = line(all, r.c.?);
            out[0] = away(m.scale2(p + q, 0.5), l);
            out[1] = dot(q - p, unit(l[1] - l[0]));
        },
        .angle => out[0] = arm * wrap(std.math.degreesToRadians(now(all, r) - r.v)),
        else => out[0] = now(all, r) - r.v,
    }
}

fn load(e: Entity, x: *[5]f64) usize {
    switch (e) {
        inline .line, .rect => |l| x[0..4].* = .{ l.a[0], l.a[1], l.b[0], l.b[1] },
        .circle => |c| x[0..3].* = .{ c.c[0], c.c[1], c.r },
        .slot => |s| x.* = .{ s.a[0], s.a[1], s.b[0], s.b[1], s.r },
        .polygon => |g| x[0..4].* = .{ g.c[0], g.c[1], g.r, g.turn },
        .gear => |g| x[0..3].* = .{ g.c[0], g.c[1], g.turn },
        .arc => |c| x.* = .{ c.c[0], c.c[1], c.r, c.from, c.to },
    }
    return sizeOf(e);
}
fn store(e: *Entity, x: []const f64) void {
    switch (e.*) {
        inline .line, .rect => |*l| {
            l.a = x[0..2].*;
            l.b = x[2..4].*;
        },
        .circle => |*c| c.* = .{ .c = x[0..2].*, .r = x[2] },
        .slot => |*s| s.* = .{ .a = x[0..2].*, .b = x[2..4].*, .r = x[4] },
        .polygon => |*g| {
            g.c = x[0..2].*;
            g.r = x[2];
            g.turn = x[3];
        },
        .gear => |*g| {
            g.c = x[0..2].*;
            g.turn = x[2];
        },
        .arc => |*c| c.* = .{ .c = x[0..2].*, .r = x[2], .from = x[3], .to = x[4] },
    }
}
fn sizeOf(e: Entity) usize {
    return switch (e) {
        .line, .rect, .polygon => 4,
        .circle, .gear => 3,
        .slot, .arc => 5,
    };
}

pub const Held = struct { e: usize, handle: ?usize = null };
pub const State = struct { rank: usize, free: usize };

const Grid = struct {
    a: std.mem.Allocator,
    n: usize,
    rows: usize,
    first: []usize,
    x: []f64,
    r: []f64,
    j: []f64,
    loose: []f64,
    s: []f64,
    order: []usize,

    fn init(a: std.mem.Allocator, all: []const Entity, rules: []const Rule) !Grid {
        const first = try a.alloc(usize, all.len + 1);
        first[0] = 0;
        for (all, 0..) |e, i| first[i + 1] = first[i] + sizeOf(e);
        const n = first[all.len];
        var rows: usize = 0;
        for (rules) |r| rows += count(r);
        const x = try a.alloc(f64, n);
        for (all, 0..) |e, i| {
            var b: [5]f64 = undefined;
            @memcpy(x[first[i]..first[i + 1]], b[0..load(e, &b)]);
        }
        const g: Grid = .{ .a = a, .n = n, .rows = rows, .first = first, .x = x, .r = try a.alloc(f64, rows), .j = try a.alloc(f64, rows * n), .loose = try a.alloc(f64, n), .s = try a.alloc(f64, rows * rows), .order = try a.alloc(usize, rows) };
        @memset(g.loose, 1);
        for (all, 0..) |e, i| if (e == .arc) for (3..5) |t| {
            g.loose[first[i] + t] = 1 / @max(1, e.arc.r * e.arc.r);
        };
        for (all, 0..) |e, i| switch (e) {
            .polygon => |q| g.loose[first[i] + 3] = 1 / @max(1, q.r * q.r),
            .gear => |q| g.loose[first[i] + 2] = 1 / @max(1, q.radius() * q.radius()),
            else => {},
        };
        return g;
    }
    fn measure(g: *Grid, all: []const Entity, rules: []const Rule) f64 {
        var at: usize = 0;
        var worst: f64 = 0;
        for (rules) |r| {
            var o: [2]f64 = undefined;
            off(all, r, &o);
            for (0..count(r)) |i| {
                g.r[at] = o[i];
                worst = @max(worst, if (std.math.isFinite(o[i])) @abs(o[i]) else 1e30);
                at += 1;
            }
        }
        return worst;
    }
    fn slopes(g: *Grid, all: []Entity, rules: []const Rule) void {
        @memset(g.j, 0);
        var at: usize = 0;
        for (rules) |r| {
            defer at += count(r);
            const refs = [3]?Ref{ r.a, r.b, r.c };
            for (refs, 0..) |ref, n| {
                const q = ref orelse continue;
                if (q.e < 0) continue;
                const seen = for (refs[0..n]) |o| {
                    if (o != null and o.?.e == q.e) break true;
                } else false;
                if (seen) continue;
                const e: usize = @intCast(q.e);
                var b: [5]f64 = undefined;
                const size = load(all[e], &b);
                const kept = all[e];
                for (0..size) |i| {
                    const h = 1e-6 * @max(1, @abs(b[i]));
                    var p: [2]f64 = undefined;
                    var z: [2]f64 = undefined;
                    var c = b;
                    c[i] = b[i] + h;
                    store(&all[e], &c);
                    off(all, r, &p);
                    c[i] = b[i] - h;
                    store(&all[e], &c);
                    off(all, r, &z);
                    all[e] = kept;
                    for (0..count(r)) |k| g.j[(at + k) * g.n + g.first[e] + i] = (p[k] - z[k]) / (2 * h);
                }
            }
        }
    }
    fn factor(g: *Grid) usize {
        const n = g.rows;
        for (0..n) |a| for (0..a + 1) |b| {
            var v: f64 = 0;
            for (g.j[a * g.n ..][0..g.n], g.j[b * g.n ..][0..g.n], g.loose) |p, q, w| v += p * q * w;
            g.s[a * n + b] = v;
            g.s[b * n + a] = v;
        };
        var most: f64 = 0;
        for (0..n) |i| {
            g.order[i] = i;
            most = @max(most, g.s[i * n + i]);
        }
        for (0..n) |c| {
            var best = c;
            for (c + 1..n) |i| if (g.s[g.order[i] * n + g.order[i]] > g.s[g.order[best] * n + g.order[best]]) {
                best = i;
            };
            std.mem.swap(usize, &g.order[c], &g.order[best]);
            const p = g.order[c];
            const d = g.s[p * n + p];
            if (d <= most * 1e-11 or d <= 1e-16) return c;
            for (c + 1..n) |i| {
                const q = g.order[i];
                const f = g.s[q * n + p] / d;
                if (f == 0) continue;
                for (c + 1..n) |j| {
                    const o = g.order[j];
                    g.s[q * n + o] -= f * g.s[p * n + o];
                }
                g.s[q * n + p] = f;
            }
        }
        return n;
    }
    fn solve(g: *Grid, rank: usize, b: []const f64, y: []f64) void {
        const n = g.rows;
        @memset(y, 0);
        for (0..rank) |c| {
            const p = g.order[c];
            y[p] = b[p];
            for (0..c) |i| y[p] -= g.s[p * n + g.order[i]] * y[g.order[i]];
        }
        var c = rank;
        while (c > 0) {
            c -= 1;
            const p = g.order[c];
            for (c + 1..rank) |i| y[p] -= g.s[p * n + g.order[i]] * y[g.order[i]];
            y[p] /= g.s[p * n + p];
        }
    }
};

pub fn solve(gpa: std.mem.Allocator, all: []Entity, rules: []const Rule, held: ?Held) !State {
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    for (rules) |r| for ([3]?Ref{ r.a, r.b, r.c }) |q| if (q) |z| if (z.e >= @as(i32, @intCast(all.len))) return error.BadRule;
    var g = try Grid.init(a, all, rules);
    if (rules.len == 0) return .{ .rank = 0, .free = g.n };
    if (held) |h| {
        const from = g.first[h.e];
        for (g.loose[from..g.first[h.e + 1]], 0..) |*w, i| {
            const mine = if (h.handle) |at| switch (all[h.e]) {
                .line, .slot => i / 2 == at,
                .circle => i < 2,
                .arc => true,
                .polygon, .gear => at > 0 or i < 2,
                .rect => switch (at) {
                    0 => i < 2,
                    1 => i == 1 or i == 2,
                    2 => i == 2 or i == 3,
                    else => i == 0 or i == 3,
                },
            } else true;
            if (mine) w.* *= 1e-7;
        }
    }
    const first = try a.dupe(Entity, all);
    errdefer @memcpy(all, first);
    const last = try a.alloc(Entity, all.len);
    const y = try a.alloc(f64, g.rows);
    const step = try a.alloc(f64, g.n);
    var worst = g.measure(all, rules);
    var lap: usize = 0;
    while (worst > 1e-10 and lap < 60) : (lap += 1) {
        g.slopes(all, rules);
        const rank = g.factor();
        g.solve(rank, g.r, y);
        for (step, 0..) |*d, i| {
            d.* = 0;
            for (0..g.rows) |row| d.* -= g.j[row * g.n + i] * y[row];
            d.* *= g.loose[i];
        }
        @memcpy(last, all);
        const before = blk: {
            var v: f64 = 0;
            for (g.r) |r| v += r * r;
            break :blk v;
        };
        var part: f64 = 1;
        while (true) : (part *= 0.5) {
            for (all, 0..) |*e, i| {
                var b: [5]f64 = undefined;
                const size = load(last[i], &b);
                for (b[0..size], step[g.first[i]..][0..size]) |*v, d| v.* += d * part;
                store(e, &b);
            }
            worst = g.measure(all, rules);
            var after: f64 = 0;
            for (g.r) |r| after += r * r;
            if (after < before or part < 1e-3) break;
        }
        if (part < 1e-3 and worst > 1e-7) return error.Clash;
    }
    if (worst > 1e-7) return error.Clash;
    for (all, first) |e, was| if (e.nothing() and !was.nothing()) return error.Clash;
    for (all) |e| switch (e) {
        inline .circle, .arc, .slot, .polygon => |c| if (c.r <= 0) return error.Clash,
        else => {},
    };
    g.slopes(all, rules);
    const rank = g.factor();
    return .{ .rank = rank, .free = g.n - rank };
}

pub fn settled(gpa: std.mem.Allocator, all: []Entity, rules: []const Rule, out: []bool) !void {
    @memset(out, false);
    if (rules.len == 0) return;
    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const a = arena.allocator();
    var g = try Grid.init(a, all, rules);
    g.slopes(all, rules);
    const rank = g.factor();
    const b = try a.alloc(f64, g.rows);
    const y = try a.alloc(f64, g.rows);
    for (out, 0..) |*o, e| {
        o.* = for (g.first[e]..g.first[e + 1]) |i| {
            for (b, 0..) |*v, row| v.* = g.j[row * g.n + i];
            g.solve(rank, b, y);
            var p: f64 = 0;
            for (b, y) |v, w| p += v * w;
            if (p * g.loose[i] < 1 - 1e-6) break false;
        } else true;
    }
}

const testing = std.testing;
fn holds(all: []const Entity, rules: []const Rule) !void {
    for (rules) |r| {
        var o: [2]f64 = undefined;
        off(all, r, &o);
        for (o) |v| try testing.expectApproxEqAbs(0, v, 1e-6);
    }
}
fn p0(e: i32, at: u8) Ref {
    return .{ .e = e, .at = at };
}

test "a rectangle from four lines, sized and pinned" {
    var all = [_]Entity{
        .{ .line = .{ .a = .{ 0.3, -0.2 }, .b = .{ 11, 1 } } },
        .{ .line = .{ .a = .{ 10, 0.4 }, .b = .{ 9, 6 } } },
        .{ .line = .{ .a = .{ 10, 5 }, .b = .{ 1, 6 } } },
        .{ .line = .{ .a = .{ 0, 5 }, .b = .{ -1, 1 } } },
    };
    const rules = [_]Rule{
        .{ .kind = .together, .a = p0(0, 1), .b = p0(1, 0) },
        .{ .kind = .together, .a = p0(1, 1), .b = p0(2, 0) },
        .{ .kind = .together, .a = p0(2, 1), .b = p0(3, 0) },
        .{ .kind = .together, .a = p0(3, 1), .b = p0(0, 0) },
        .{ .kind = .flat, .a = p0(0, side) },
        .{ .kind = .square, .a = p0(0, side), .b = p0(1, side) },
        .{ .kind = .parallel, .a = p0(0, side), .b = p0(2, side) },
        .{ .kind = .parallel, .a = p0(1, side), .b = p0(3, side) },
        .{ .kind = .length, .a = p0(0, side), .v = 40 },
        .{ .kind = .gap, .a = p0(0, side), .b = p0(2, side), .v = 25 },
        .{ .kind = .together, .a = p0(0, 0), .b = p0(-1, 0) },
    };
    const s = try solve(testing.allocator, &all, &rules, null);
    try holds(&all, &rules);
    try testing.expectEqual(0, s.free);
    try testing.expect(m.dist2(all[2].line.a, .{ 40, 25 }) < 1e-6);
    var fixed: [4]bool = undefined;
    try settled(testing.allocator, &all, &rules, &fixed);
    for (fixed) |f| try testing.expect(f);
    try settled(testing.allocator, &all, rules[0..10], &fixed);
    for (fixed) |f| try testing.expect(!f);
    try testing.expectEqual(2, (try solve(testing.allocator, &all, rules[0..10], null)).free);
}
test "tangents, equal, middle, mirrored, angle" {
    var all = [_]Entity{
        .{ .line = .{ .a = .{ 0, 0 }, .b = .{ 30, 2 } } },
        .{ .arc = .{ .c = .{ 31, 9 }, .r = 8, .from = -1.6, .to = 1.5 } },
        .{ .circle = .{ .c = .{ 10, 20 }, .r = 5 } },
        .{ .circle = .{ .c = .{ -12, 21 }, .r = 6 } },
        .{ .line = .{ .a = .{ 0, -10 }, .b = .{ 1, 40 } } },
        .{ .line = .{ .a = .{ 15, 1 }, .b = .{ 25, 15 } } },
    };
    const rules = [_]Rule{
        .{ .kind = .together, .a = p0(0, 1), .b = p0(1, 0) },
        .{ .kind = .tangent, .a = p0(0, side), .b = p0(1, curve), .c = p0(1, 0) },
        .{ .kind = .equal, .a = p0(2, curve), .b = p0(3, curve) },
        .{ .kind = .mirrored, .a = p0(2, 0), .b = p0(3, 0), .c = p0(4, side) },
        .{ .kind = .upright, .a = p0(4, side) },
        .{ .kind = .middle, .a = p0(5, 0), .b = p0(0, side) },
        .{ .kind = .angle, .a = p0(0, side), .b = p0(5, side), .v = 60 },
        .{ .kind = .diameter, .a = p0(2, curve), .v = 9 },
        .{ .kind = .tangent, .a = p0(5, side), .b = p0(2, curve) },
    };
    _ = try solve(testing.allocator, &all, &rules, null);
    try holds(&all, &rules);
    try testing.expectApproxEqAbs(4.5, all[3].circle.r, 1e-6);
}
test "a dragged point stays, the rest follows; clashes are refused" {
    var all = [_]Entity{
        .{ .line = .{ .a = .{ 0, 0 }, .b = .{ 10, 0 } } },
        .{ .line = .{ .a = .{ 10, 0 }, .b = .{ 10, 10 } } },
    };
    var rules = [_]Rule{
        .{ .kind = .together, .a = p0(0, 1), .b = p0(1, 0) },
        .{ .kind = .length, .a = p0(1, side), .v = 10 },
        .{ .kind = .length, .a = p0(1, side), .v = 12 },
    };
    all[1].line.b = .{ 30, 30 };
    _ = try solve(testing.allocator, &all, rules[0..2], .{ .e = 1, .handle = 1 });
    try holds(&all, rules[0..2]);
    try testing.expect(m.dist2(all[1].line.b, .{ 30, 30 }) < 0.1);
    const was = all;
    try testing.expectError(error.Clash, solve(testing.allocator, &all, &rules, null));
    try testing.expect(std.meta.eql(was, all));
    rules[2].v = 10;
    try testing.expectEqual(3, (try solve(testing.allocator, &all, &rules, null)).rank);
}
