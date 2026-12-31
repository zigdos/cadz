const std = @import("std");
const m = @import("math.zig");
const k = @import("kernel.zig");
const Camera = @import("render.zig").Camera;
const V2 = m.V2;
const V3 = m.V3;

pub const Hit = struct { i: usize, z: f64 };

const Look = struct {
    right: V3,
    up: V3,
    back: V3,
    target: V3,
    c: Camera,

    fn of(c: Camera, p: *const k.Part) Look {
        if (p.placed == 0) return .{ .right = c.right(), .up = c.up(), .back = c.back(), .target = c.target, .c = c };
        const at: m.Place = .{ .m = p.at };
        return .{ .right = at.back(c.right()), .up = at.back(c.up()), .back = at.back(c.back()), .target = at.back(c.target - at.shift()), .c = c };
    }
    fn see(l: Look, p: V3) V3 {
        const d = p - l.target;
        return .{ l.c.cx + m.dot(d, l.right) * l.c.scale, l.c.cy - m.dot(d, l.up) * l.c.scale, -m.dot(d, l.back) * l.c.scale };
    }
    fn misses(l: Look, p: *const k.Part, x: f64, y: f64, near: f64) bool {
        const middle = l.see(m.scale(@as(V3, p.lo) + @as(V3, p.hi), 0.5));
        const half = m.scale(@as(V3, p.hi) - @as(V3, p.lo), 0.5 * l.c.scale);
        const w = @reduce(.Add, @abs(l.right) * half) + near;
        const h = @reduce(.Add, @abs(l.up) * half) + near;
        return @abs(x - middle[0]) > w or @abs(y - middle[1]) > h;
    }
};
fn three(p: [*c]const f32, i: usize) V3 {
    return .{ p[i * 3], p[i * 3 + 1], p[i * 3 + 2] };
}

pub fn face(g: *const k.Mesh, c: Camera, x: f64, y: f64, cut: ?m.Frame) ?Hit {
    var best: ?Hit = null;
    for (g.parts[0..g.part_count]) |*p| {
        const l = Look.of(c, p);
        if (l.misses(p, x, y, 1)) continue;
        for (0..p.triangles) |i| {
            var q: [3]V3 = undefined;
            for (&q, p.indices[i * 3 ..][0..3]) |*o, n| o.* = l.see(three(p.points, n));
            const a = q[1] - q[0];
            const b = q[2] - q[0];
            const area = a[0] * b[1] - a[1] * b[0];
            if (@abs(area) < 1e-12 or (p.closed != 0 and area > 0)) continue;
            const dx = x - q[0][0];
            const dy = y - q[0][1];
            const u = (dx * b[1] - dy * b[0]) / area;
            const v = (a[0] * dy - a[1] * dx) / area;
            if (u < 0 or v < 0 or u + v > 1) continue;
            const z = q[0][2] + a[2] * u + b[2] * v;
            if (best != null and best.?.z <= z) continue;
            if (cut) |f| if (f.height(c.unproject(.{ x, y, z })) > 0) continue;
            best = .{ .i = p.first_face + p.owners[i], .z = z };
        }
    }
    return best;
}

pub const Area = struct {
    lo: V2,
    hi: V2,
    touch: bool,

    pub fn has(r: Area, p: V3) bool {
        return p[0] >= r.lo[0] and p[0] <= r.hi[0] and p[1] >= r.lo[1] and p[1] <= r.hi[1];
    }
    pub fn crossed(r: Area, a: V3, b: V3) bool {
        var from: f64 = 0;
        var to: f64 = 1;
        for (0..2) |i| {
            const d = b[i] - a[i];
            if (@abs(d) < 1e-12) {
                if (a[i] < r.lo[i] or a[i] > r.hi[i]) return false;
                continue;
            }
            const s = (r.lo[i] - a[i]) / d;
            const t = (r.hi[i] - a[i]) / d;
            from = @max(from, @min(s, t));
            to = @min(to, @max(s, t));
        }
        return from <= to;
    }
    fn covered(r: Area, q: [3]V3) bool {
        const p: V2 = r.lo;
        var some = [2]bool{ false, false };
        for (0..3) |i| {
            const a = q[i];
            const b = q[(i + 1) % 3];
            some[@intFromBool((b[0] - a[0]) * (p[1] - a[1]) - (b[1] - a[1]) * (p[0] - a[0]) > 0)] = true;
        }
        return some[0] != some[1];
    }
    fn off(r: Area, l: Look, p: *const k.Part) bool {
        const middle = V2{ (r.lo[0] + r.hi[0]) / 2, (r.lo[1] + r.hi[1]) / 2 };
        return l.misses(p, middle[0], middle[1], @max(r.hi[0] - r.lo[0], r.hi[1] - r.lo[1]) / 2);
    }
};
pub fn boxed(g: *const k.Mesh, c: Camera, r: Area, faces: []bool, edges: []bool) void {
    @memset(faces, false);
    @memset(edges, false);
    for (g.parts[0..g.part_count]) |*p| {
        const l = Look.of(c, p);
        const own = faces[p.first_face..];
        if (r.off(l, p)) continue;
        if (!r.touch) for (0..p.triangles) |i| {
            own[p.owners[i]] = true;
        };
        for (0..p.triangles) |i| {
            const f = &own[p.owners[i]];
            if (f.* == r.touch) continue;
            var q: [3]V3 = undefined;
            for (&q, p.indices[i * 3 ..][0..3]) |*o, n| o.* = l.see(three(p.points, n));
            if (r.touch) {
                f.* = r.crossed(q[0], q[1]) or r.crossed(q[1], q[2]) or r.crossed(q[2], q[0]) or r.covered(q);
            } else f.* = r.has(q[0]) and r.has(q[1]) and r.has(q[2]);
        }
        for (g.edges[p.first_edge..][0..p.edges], edges[p.first_edge..][0..p.edges], 0..) |e, *o, n| {
            if (e.smooth != 0 or e.count < 2) continue;
            const first, const count = k.spanOf(p, e, n);
            var a = l.see(three(p.lines, first));
            o.* = !r.touch;
            for (1..count) |j| {
                const b = l.see(three(p.lines, first + j));
                defer a = b;
                if (r.touch) {
                    if (r.crossed(a, b)) o.* = true;
                } else if (!r.has(a) or !r.has(b)) o.* = false;
            }
        }
    }
}

pub fn edge(g: *const k.Mesh, c: Camera, x: f64, y: f64, near: f64, cut: ?m.Frame) ?usize {
    return edgeIn(g, c, x, y, near, cut, false, false);
}
pub fn anyEdge(g: *const k.Mesh, c: Camera, x: f64, y: f64, near: f64, cut: ?m.Frame) ?usize {
    return edgeIn(g, c, x, y, near, cut, false, true);
}
pub fn edgeThrough(g: *const k.Mesh, c: Camera, x: f64, y: f64, near: f64) ?usize {
    return edgeIn(g, c, x, y, near, null, true, false);
}
fn edgeIn(g: *const k.Mesh, c: Camera, x: f64, y: f64, near: f64, cut: ?m.Frame, through: bool, soft: bool) ?usize {
    const Near = struct { d: f64, i: usize, at: V3 };
    var some: [6]Near = undefined;
    var n: usize = 0;
    for (g.parts[0..g.part_count]) |*p| {
        const l = Look.of(c, p);
        if (l.misses(p, x, y, near)) continue;
        for (g.edges[p.first_edge..][0..p.edges], p.first_edge..) |e, i| {
            if ((e.smooth != 0 and !soft) or e.count < 2) continue;
            const reach = if (e.smooth != 0) near * 0.6 else near;
            var d = reach;
            var at: V3 = undefined;
            const first, const count = k.spanOf(p, e, i - p.first_edge);
            var a = l.see(three(p.lines, first));
            for (1..count) |j| {
                const b = l.see(three(p.lines, first + j));
                defer a = b;
                const w = b - a;
                const long = w[0] * w[0] + w[1] * w[1];
                const t = if (long < 1e-12) 0 else std.math.clamp(((x - a[0]) * w[0] + (y - a[1]) * w[1]) / long, 0, 1);
                const q = a + m.scale(w, t);
                const off = std.math.hypot(q[0] - x, q[1] - y);
                if (off < d) {
                    d = off;
                    at = q;
                }
            }
            if (d >= reach) continue;
            if (cut) |f| if (f.height(c.unproject(at)) > 0) continue;
            var to = n;
            while (to > 0 and some[to - 1].d > d) to -= 1;
            if (to == some.len) continue;
            n = @min(n + 1, some.len);
            std.mem.copyBackwards(Near, some[to + 1 .. n], some[to .. n - 1]);
            some[to] = .{ .d = d, .i = i, .at = at };
        }
    }
    if (through) return if (n > 0) some[0].i else null;
    for (some[0..n]) |s| {
        const wall = face(g, c, s.at[0], s.at[1], cut) orelse return s.i;
        if (s.at[2] < wall.z + 2.5) return s.i;
    }
    return null;
}
