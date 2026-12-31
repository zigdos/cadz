const std = @import("std");
const m = @import("math.zig");
const k = @import("kernel.zig");
const sk = @import("sketch.zig");
const doc = @import("doc.zig");
const V3 = m.V3;
const E = sk.Entity;
const pi = std.math.pi;
const gpa = std.heap.c_allocator;

const Dice = struct {
    r: std.Random,
    fn num(d: Dice, lo: f64, hi: f64) f64 {
        return @round((lo + (hi - lo) * d.r.float(f64)) * 100) / 100;
    }
    fn upto(d: Dice, n: usize) usize {
        return d.r.uintLessThan(usize, n);
    }
    fn coin(d: Dice) bool {
        return d.r.boolean();
    }
};
const Body = struct { name: []const u8, thin: f64, volume: ?f64 = null, swept: bool = false };
const Bad = error{ Refused, Wrong };

var why: [300]u8 = undefined;
var why_len: usize = 0;
fn wrong(comptime f: []const u8, args: anytype) Bad {
    why_len = (std.fmt.bufPrint(&why, f, args) catch why[0..0]).len;
    return error.Wrong;
}
fn add(d: *doc.Doc, kind: doc.Kind) !usize {
    const i = try d.add(null, kind);
    const p = d.features[i].problem;
    if (p.len == 0) return i;
    why_len = (std.fmt.bufPrint(&why, "{s}: {s}", .{ kind.title(), p }) catch why[0..0]).len;
    return error.Refused;
}
fn sketch(d: *doc.Doc, plane: doc.Plane, all: []const E) !u32 {
    const i = try add(d, .{ .sketch = .{ .plane = plane, .entities = all } });
    return d.features[i].id;
}

fn toTriangle(p: V3, t: [3]V3) f64 {
    const ab = t[1] - t[0];
    const ac = t[2] - t[0];
    const n = m.cross(ab, ac);
    const nn = m.dot(n, n);
    if (nn > 1e-20) {
        const w = p - t[0];
        const v = m.dot(m.cross(w, ac), n) / nn;
        const u = m.dot(m.cross(ab, w), n) / nn;
        if (v >= 0 and u >= 0 and v + u <= 1) return @abs(m.dot(w, n)) / @sqrt(nn);
    }
    return @min(toSegment(p, t[0], t[1]), toSegment(p, t[1], t[2]), toSegment(p, t[2], t[0]));
}
fn toSegment(p: V3, a: V3, b: V3) f64 {
    const ab = b - a;
    const l = m.dot(ab, ab);
    const at = if (l < 1e-20) 0 else std.math.clamp(m.dot(p - a, ab) / l, 0, 1);
    return m.len(p - a - m.scale(ab, at));
}

const Solid = struct {
    all: []k.Triangle,
    lo: V3,
    hi: V3,
    volume: f64,

    fn of(s: *k.Shape) !Solid {
        const g = try s.mesh();
        var list: std.ArrayListUnmanaged(k.Triangle) = .empty;
        var it = k.triangles(g);
        var v: f64 = 0;
        while (it.next()) |t| {
            try list.append(gpa, t);
            v += m.dot(t.p[0], m.cross(t.p[1], t.p[2])) / 6;
        }
        return .{ .all = list.items, .lo = g.lo, .hi = g.hi, .volume = v };
    }
    fn free(s: Solid) void {
        gpa.free(s.all);
    }
    fn has(s: Solid, p: V3) bool {
        var in: usize = 0;
        for ([_]V3{ .{ 0.5377, 0.3189, 0.7805 }, .{ -0.4161, 0.8713, -0.2601 }, .{ 0.1373, -0.6151, 0.7764 } }) |way| {
            var turns: i32 = 0;
            for (s.all) |t| {
                const ab = t.p[1] - t.p[0];
                const ac = t.p[2] - t.p[0];
                const q = m.cross(way, ac);
                const det = m.dot(ab, q);
                if (@abs(det) < 1e-14) continue;
                const w = p - t.p[0];
                const u = m.dot(w, q) / det;
                if (u < 0 or u > 1) continue;
                const r = m.cross(w, ab);
                const v = m.dot(way, r) / det;
                if (v < 0 or u + v > 1 or m.dot(ac, r) / det <= 0) continue;
                turns += if (det < 0) 1 else -1;
            }
            in += @intFromBool(turns != 0);
        }
        return in >= 2;
    }
    fn far(s: Solid, p: V3, some: []const usize, among: bool) f64 {
        var best: f64 = 1e9;
        for (s.all) |t| if ((std.mem.indexOfScalar(usize, some, t.face) != null) == among) {
            best = @min(best, toTriangle(p, t.p));
        };
        return best;
    }
    fn point(s: Solid, d: Dice, out: f64) V3 {
        var p: V3 = undefined;
        for (0..3) |i| p[i] = s.lo[i] - out + (s.hi[i] - s.lo[i] + 2 * out) * d.r.float(f64);
        return p;
    }
};

fn sane(d: *doc.Doc) !f64 {
    const s = d.solid() orelse return wrong("nothing is left", .{});
    const p = try s.measure();
    if (p.valid == 0) return wrong("the solid is invalid", .{});
    const o = try Solid.of(s);
    defer o.free();
    const g = try s.mesh();
    for (g.parts[0..g.part_count]) |x| if (x.closed == 0) return wrong("its triangles are not closed", .{});
    if (@abs(o.volume - p.volume) > 0.012 * p.volume) return wrong("measured {d:.2}, but its triangles hold {d:.2}", .{ p.volume, o.volume });
    return p.volume;
}

fn body(d: *doc.Doc, c: Dice) !Body {
    const slanted = m.Frame.on(.{ 3, -4, 5 }, m.unit(.{ 0.3, -0.5, 0.8 }));
    const plane = switch (c.upto(3)) {
        0 => doc.Plane.of(m.Frame.on(.{ 0, 0, 0 }, .{ 0, 0, 1 }), null),
        1 => doc.Plane.of(m.Frame.on(.{ 0, 0, 0 }, .{ 0, -1, 0 }), null),
        else => doc.Plane.of(slanted, null),
    };
    const a = c.num(16, 50);
    const b = c.num(16, 50);
    const h = c.num(10, 40);
    const r = c.num(8, 20);
    const what = c.upto(17);
    switch (what) {
        0 => {
            _ = try add(d, .{ .extrude = .{ .sketch = try sketch(d, plane, &.{.{ .rect = .{ .a = .{ 0, 0 }, .b = .{ a, b } } }}), .picks = &.{.{ 1, 1 }}, .distance = h } });
            return .{ .name = "box", .thin = @min(a, b, h), .volume = a * b * h };
        },
        1 => {
            _ = try add(d, .{ .extrude = .{ .sketch = try sketch(d, plane, &.{.{ .circle = .{ .c = .{ 4, 5 }, .r = r } }}), .picks = &.{.{ 4, 5 }}, .distance = h } });
            return .{ .name = "cylinder", .thin = @min(2 * r, h), .volume = pi * r * r * h };
        },
        2 => {
            const w = c.num(6, 10);
            _ = try add(d, .{ .extrude = .{ .sketch = try sketch(d, plane, &chain(6, .{ .{ 0, 0 }, .{ a, 0 }, .{ a, w }, .{ w, w }, .{ w, b }, .{ 0, b } })), .picks = &.{.{ 1, 1 }}, .distance = h } });
            return .{ .name = "L bar", .thin = @min(w, h), .volume = (a * w + (b - w) * w) * h };
        },
        3 => {
            const n: u32 = @intCast(3 + c.upto(6));
            var all: [8]E = undefined;
            var q: [8][2]f64 = undefined;
            for (0..n) |i| q[i] = .{ r * @cos(2 * pi * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n))), r * @sin(2 * pi * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n))) };
            for (0..n) |i| all[i] = .{ .line = .{ .a = q[i], .b = q[(i + 1) % n] } };
            _ = try add(d, .{ .extrude = .{ .sketch = try sketch(d, plane, all[0..n]), .picks = &.{.{ 0, 0 }}, .distance = h } });
            const f: f64 = @floatFromInt(n);
            return .{ .name = ([_][]const u8{ "triangle bar", "square bar", "5-sided bar", "6-sided bar", "7-sided bar", "8-sided bar" })[n - 3], .thin = @min(r, h), .volume = f / 2 * r * r * @sin(2 * pi / f) * h };
        },
        4 => {
            const e = c.num(4, 9);
            _ = try add(d, .{ .extrude = .{ .sketch = try sketch(d, plane, &.{.{ .slot = .{ .a = .{ 0, 0 }, .b = .{ a, 3 }, .r = e } }}), .picks = &.{.{ a / 2, 1.5 }}, .distance = h } });
            return .{ .name = "slot bar", .thin = @min(2 * e, h), .volume = (pi * e * e + 2 * e * @sqrt(a * a + 9)) * h };
        },
        5 => {
            const e = c.num(2.5, 4);
            _ = try add(d, .{ .extrude = .{ .sketch = try sketch(d, plane, &.{ .{ .rect = .{ .a = .{ 0, 0 }, .b = .{ a, b } } }, .{ .circle = .{ .c = .{ a / 2, b / 2 }, .r = e } } }), .picks = &.{.{ 1, 1 }}, .distance = h } });
            return .{ .name = "box with a hole", .thin = @min(a / 2 - e, b / 2 - e, h, e), .volume = (a * b - pi * e * e) * h };
        },
        6 => {
            const e = r * c.num(0.4, 0.8);
            _ = try add(d, .{ .revolve = .{ .sketch = try sketch(d, side, &chain(4, .{ .{ 0, 0 }, .{ r, 0 }, .{ e, h }, .{ 0, h } })), .picks = &.{.{ 1, 1 }} } });
            return .{ .name = "cone", .thin = @min(e, h), .volume = pi * h / 3 * (r * r + r * e + e * e) };
        },
        7 => {
            const e = r + c.num(4, 9);
            _ = try add(d, .{ .revolve = .{ .sketch = try sketch(d, side, &chain(6, .{ .{ 0, 0 }, .{ e, 0 }, .{ e, h }, .{ r, h }, .{ r, 2 * h }, .{ 0, 2 * h } })), .picks = &.{.{ 1, 1 }} } });
            return .{ .name = "stepped shaft", .thin = @min(e - r, h), .volume = pi * h * (e * e + r * r) };
        },
        8 => {
            const e = c.num(4, 7);
            const turn = c.num(40, 300);
            _ = try add(d, .{ .revolve = .{ .sketch = try sketch(d, side, &.{.{ .circle = .{ .c = .{ r + 4, 0 }, .r = e } }}), .picks = &.{.{ r + 4, 0 }}, .angle = turn } });
            return .{ .name = "bent rod", .thin = 2 * e, .volume = pi * e * e * (r + 4) * turn * pi / 180 };
        },
        9 => {
            const e = c.num(4, 7);
            const turn = c.num(40, 300);
            _ = try add(d, .{ .revolve = .{ .sketch = try sketch(d, side, &.{.{ .rect = .{ .a = .{ r, 0 }, .b = .{ r + e, h } } }}), .picks = &.{.{ r + e / 2, 1 }}, .angle = turn } });
            return .{ .name = "bent plate", .thin = @min(e, h), .volume = turn * pi / 360 * ((r + e) * (r + e) - r * r) * h };
        },
        10 => {
            _ = try add(d, .{ .extrude = .{ .sketch = try sketch(d, ground, &.{.{ .rect = .{ .a = .{ 0, 0 }, .b = .{ a, b } } }}), .picks = &.{.{ 1, 1 }}, .distance = h } });
            const e = @min(a, b) / 4;
            _ = try add(d, .{ .extrude = .{ .sketch = try sketch(d, ground, &.{.{ .circle = .{ .c = .{ a / 2, b / 2 }, .r = e } }}), .picks = &.{.{ a / 2, b / 2 }}, .distance = h * 2 } });
            return .{ .name = "box with a boss", .thin = @min(e, h), .volume = a * b * h + pi * e * e * h };
        },
        11 => {
            _ = try add(d, .{ .extrude = .{ .sketch = try sketch(d, ground, &.{.{ .rect = .{ .a = .{ 0, 0 }, .b = .{ a, b } } }}), .picks = &.{.{ 1, 1 }}, .distance = h } });
            const e = @min(a, b) / 4;
            _ = try add(d, .{ .extrude = .{ .sketch = try sketch(d, doc.Plane.of(m.Frame.on(.{ 0, 0, h }, .{ 0, 0, 1 }), null), &.{.{ .rect = .{ .a = .{ e, e }, .b = .{ a - e, b - e } } }}), .picks = &.{.{ a / 2, b / 2 }}, .distance = -h / 2, .op = .cut } });
            return .{ .name = "box with a pocket", .thin = @min(e, h / 2), .volume = a * b * h - (a - 2 * e) * (b - 2 * e) * h / 2 };
        },
        12 => {
            const top = doc.Plane.of(m.Frame.on(.{ 0, 0, h }, .{ 0, 0, 1 }), null);
            const from = try sketch(d, ground, &.{.{ .rect = .{ .a = .{ -a / 2, -b / 2 }, .b = .{ a / 2, b / 2 } } }});
            const round = c.coin();
            const to = try sketch(d, top, &.{if (round) .{ .circle = .{ .c = .{ 0, 0 }, .r = @min(a, b) / 3 } } else .{ .rect = .{ .a = .{ -a / 3, -b / 4 }, .b = .{ a / 3, b / 4 } } }});
            _ = try add(d, .{ .loft = .{ .sections = &.{ .{ .sketch = from }, .{ .sketch = to } } } });
            return .{ .name = if (round) "loft to a circle" else "loft", .thin = @min(a, b, h) / 2 };
        },
        13 => {
            _ = try add(d, .{ .revolve = .{ .sketch = try sketch(d, side, &.{ .{ .arc = .{ .c = .{ 0, 0 }, .r = r, .from = 0, .to = pi / 2.0 } }, .{ .line = .{ .a = .{ 0, r }, .b = .{ 0, 0 } } }, .{ .line = .{ .a = .{ 0, 0 }, .b = .{ r, 0 } } } }), .picks = &.{.{ 1, 1 }} } });
            return .{ .name = "half ball", .thin = r, .volume = 2.0 / 3.0 * pi * r * r * r };
        },
        14 => {
            _ = try add(d, .{ .extrude = .{ .sketch = try sketch(d, ground, &.{.{ .rect = .{ .a = .{ 0, 0 }, .b = .{ a, b } } }}), .picks = &.{.{ 1, 1 }}, .distance = h } });
            const g = try d.solid().?.mesh();
            var some: [4]doc.EdgeRef = undefined;
            var n: usize = 0;
            for (0..g.edge_count) |i| {
                const e = g.edges[i];
                if (n < 4 and @abs(k.lineOf(g, e, 0)[2] - k.lineOf(g, e, @intCast(e.count - 1))[2]) > h / 2) {
                    some[n] = doc.edgeRef(g, i);
                    n += 1;
                }
            }
            const e = c.num(3, 7);
            _ = try add(d, .{ .fillet = .{ .edges = some[0..n], .size = e } });
            return .{ .name = "box with round corners", .thin = @min(a, b, h, 2 * e), .volume = (a * b - (4 - pi) * e * e) * h };
        },
        else => return tube(d, c),
    }
}
const ground: doc.Plane = .{ .o = .{ 0, 0, 0 }, .x = .{ 1, 0, 0 }, .n = .{ 0, 0, 1 } };
const side: doc.Plane = .{ .o = .{ 0, 0, 0 }, .x = .{ 1, 0, 0 }, .n = .{ 0, -1, 0 } };
fn chain(comptime n: usize, q: [n][2]f64) [n]E {
    var all: [n]E = undefined;
    for (0..n) |i| all[i] = .{ .line = .{ .a = q[i], .b = q[(i + 1) % n] } };
    return all;
}

const Path = struct { all: [8]E = undefined, n: usize = 0, long: f64 = 0, kinks: usize = 0, sharp: usize = 0, way: f64 = 0 };
fn wander(c: Dice, wide: f64) Path {
    var p: Path = .{ .way = c.num(-3, 3) };
    var at: [2]f64 = .{ 0, 0 };
    var way = p.way;
    const count = 1 + c.upto(5);
    const style = c.upto(4);
    while (p.n < count) : (p.n += 1) {
        if (p.n > 0 and style == 1) {
            way += c.num(0.01, 0.12) * @as(f64, if (c.coin()) 1 else -1);
            p.kinks += 1;
        }
        if (p.n > 0 and style == 2) {
            way += c.num(0.5, 1.4) * @as(f64, if (p.n % 2 == 1) 1 else -1);
            p.sharp += 1;
        }
        if (style == 2 or style == 3 and p.n % 2 == 0 or c.coin()) {
            const l = c.num(4 * wide, 9 * wide);
            const to: [2]f64 = .{ at[0] + l * @cos(way), at[1] + l * @sin(way) };
            p.all[p.n] = .{ .line = .{ .a = at, .b = to } };
            p.long += l;
            at = to;
        } else {
            const r = c.num(1.3 * wide, 4 * wide);
            const turn = c.num(0.4, 1.5);
            const left: f64 = if (p.n % 2 == 0) 1 else -1;
            const o: [2]f64 = .{ at[0] - left * r * @sin(way), at[1] + left * r * @cos(way) };
            const from = std.math.atan2(at[1] - o[1], at[0] - o[0]);
            const to = from + left * turn;
            p.all[p.n] = .{ .arc = .{ .c = o, .r = r, .from = @min(from, to), .to = @max(from, to) } };
            p.long += r * turn;
            at = .{ o[0] + r * @cos(to), o[1] + r * @sin(to) };
            way += left * turn;
        }
    }
    return p;
}
fn tube(d: *doc.Doc, c: Dice) !Body {
    const wide = c.num(3, 7);
    const p = wander(c, wide * 1.5);
    const path = try sketch(d, ground, p.all[0..p.n]);
    const start = doc.Plane.of(.{ .o = .{ 0, 0, 0 }, .x = .{ @sin(p.way), -@cos(p.way), 0 }, .n = .{ @cos(p.way), @sin(p.way), 0 } }, null);
    var b: Body = .{ .name = undefined, .thin = 2 * wide, .swept = true };
    var area: f64 = 0;
    var hole = false;
    const what = c.upto(5);
    const profile: E = switch (what) {
        0, 4 => .{ .circle = .{ .c = .{ 0, 0 }, .r = wide } },
        1 => .{ .rect = .{ .a = .{ -wide, -wide }, .b = .{ wide, wide } } },
        2 => .{ .rect = .{ .a = .{ -wide, -wide / 2 }, .b = .{ wide, wide / 2 } } },
        else => .{ .slot = .{ .a = .{ -wide / 2, 0 }, .b = .{ wide / 2, 0 }, .r = wide / 2 } },
    };
    switch (what) {
        0, 4 => area = pi * wide * wide,
        1 => area = 4 * wide * wide,
        2 => area = 2 * wide * wide,
        else => area = pi * wide * wide / 4 + wide * wide,
    }
    if (what > 1 and what < 4) b.thin = wide;
    const base = ([_][]const u8{ "round", "square", "flat", "slot", "round" })[what];
    const kind = if (p.kinks > 0) "kinked" else if (p.sharp > 0) "cornered" else "smooth";
    b.name = try std.fmt.bufPrint(&named, "{s} {s}{s}, {d} pieces", .{ kind, base, if (what == 4) "*" else "", p.n });
    if (std.posix.getenv("TELL") != null) {
        std.debug.print("{s} wide {d}:", .{ b.name, wide });
        for (p.all[0..p.n]) |e| switch (e) {
            .line => |l| std.debug.print(" line {d:.1}", .{m.dist2(l.a, l.b)}),
            .arc => |x| std.debug.print(" arc r{d:.1} {d:.2}", .{ x.r, x.to - x.from }),
            else => {},
        };
        std.debug.print("\n", .{});
    }
    var made: usize = undefined;
    if (what == 4 and c.coin()) {
        made = try add(d, .{ .sweep = .{ .path = path, .round = 2 * wide } });
    } else if (what == 4) {
        hole = true;
        const id = try sketch(d, start, &.{ profile, .{ .circle = .{ .c = .{ 0, 0 }, .r = wide / 2 } } });
        area *= 0.75;
        b.thin = wide / 2;
        made = try add(d, .{ .sweep = .{ .sketch = id, .picks = &.{.{ wide * 0.75, 0 }}, .path = path } });
    } else {
        const id = try sketch(d, start, &.{profile});
        made = try add(d, .{ .sweep = .{ .sketch = id, .picks = &.{.{ 0, 0 }}, .path = path } });
    }
    b.name = try std.fmt.bufPrint(&named, "{s} {s}{s}, {d} pieces", .{ kind, base, if (hole) " with a hole" else "", p.n });
    b.volume = area * p.long;
    return b;
}
var named: [80]u8 = undefined;

fn far(p: V3, g: *const k.Mesh, edges: []const usize) f64 {
    var best: f64 = 1e9;
    for (edges) |i| {
        const e = g.edges[i];
        for (1..@intCast(e.count)) |n| best = @min(best, toSegment(p, k.lineOf(g, e, n - 1), k.lineOf(g, e, n)));
    }
    return best;
}

fn rounding(d: *doc.Doc, c: Dice, b: Body) ![]const u8 {
    const s = d.solid().?;
    const g = try s.mesh();
    const was = try Solid.of(s);
    defer was.free();
    var some: std.ArrayListUnmanaged(doc.EdgeRef) = .empty;
    defer some.deinit(gpa);
    var ids: std.ArrayListUnmanaged(i32) = .empty;
    defer ids.deinit(gpa);
    const way = c.upto(3);
    const one = c.upto(g.edge_count);
    const face = c.upto(g.face_count);
    for (0..g.edge_count) |i| {
        const e = g.edges[i];
        if (e.smooth != 0 or e.faces[1] < 0) continue;
        const pick = switch (way) {
            0 => ids.items.len == 0 and i >= one,
            1 => e.faces[0] == face or e.faces[1] == face,
            else => true,
        };
        if (!pick) continue;
        try some.append(gpa, doc.edgeRef(g, i));
        try ids.append(gpa, @intCast(i));
    }
    if (some.items.len == 0) return "no edges";
    const chamfer = c.coin();
    const size = @max(0.2, @round(b.thin * c.num(0.04, 0.2) * 100) / 100);
    label = std.fmt.bufPrint(&labels, "{s} {d} on {s}", .{ if (chamfer) "chamfer" else "fillet", size, ([_][]const u8{ "one edge", "a face", "all edges" })[way] }) catch "";
    const faces = g.face_count;
    const all = try s.chain(gpa, ids.items);
    defer gpa.free(all);
    const before = (try s.measure()).volume;
    if (std.posix.getenv("TELL") != null) std.debug.print("{s} ", .{label});
    _ = try add(d, .{ .fillet = .{ .edges = some.items, .size = size, .chamfer = chamfer } });
    const now = try sane(d);
    var long: f64 = 0;
    for (all) |i| long += s.length(i);
    if (@abs(now - before) > 1.8 * size * size * long) return wrong("the volume changed by {d:.2}, over {d:.2} mm of edges", .{ now - before, long });
    if (@abs(now - before) < 0.01 * size * size * long and (try d.solid().?.mesh()).face_count == faces) return wrong("nothing changed", .{});
    const is = try Solid.of(d.solid().?);
    defer is.free();
    var bad: usize = 0;
    for (0..500) |_| {
        const p = was.point(c, 1);
        if (was.far(p, &.{}, false) < 0.15 or far(p, g, all) < 4 * size) continue;
        if (was.has(p) != is.has(p)) bad += 1;
    }
    if (bad > 1) return wrong("{d} points far from the edges changed", .{bad});
    return label;
}
var labels: [100]u8 = undefined;
var label: []const u8 = "";

fn hollowing(d: *doc.Doc, c: Dice, b: Body) ![]const u8 {
    const s = d.solid().?;
    const g = try s.mesh();
    const was = try Solid.of(s);
    defer was.free();
    var flat: [64]usize = undefined;
    var n: usize = 0;
    for (g.faces[0..g.face_count], 0..) |f, i| if (n < flat.len and f.kind == k.c.CZ_PLANE and (!b.swept or endCap(g, i))) {
        flat[n] = i;
        n += 1;
    };
    const outside = c.upto(3) == 0;
    const wall = @max(0.3, @round(b.thin * c.num(0.05, 0.22) * 100) / 100);
    c.r.shuffle(usize, flat[0..n]);
    const open = flat[0..@min(n, c.upto(3))];
    const aside = ducts and for (open) |f| {
        if (@abs(g.faces[f].normal[2]) < 0.999) break true;
    } else false;
    label = std.fmt.bufPrint(&labels, "shell {d}{s}, {d} open{s}", .{ wall, if (outside) " outward" else "", open.len, if (aside) " aside" else "" }) catch "";
    var refs: [2]doc.FaceRef = undefined;
    for (open, 0..) |f, i| refs[i] = doc.refOf(g, f);
    if (std.posix.getenv("TELL") != null) std.debug.print("{s} ", .{label});
    const made = add(d, .{ .shell = .{ .faces = refs[0..open.len], .body = if (open.len == 0) doc.refOf(g, 0) else null, .wall = wall, .outside = outside } });
    _ = made catch |e| return if (std.mem.indexOf(u8, why[0..why_len], "come apart") != null) "would come apart" else e;
    _ = try sane(d);
    const is = try Solid.of(d.solid().?);
    defer is.free();
    const slack = 0.08 + 0.03 * wall;
    var thin: usize = 0;
    var thick: usize = 0;
    var moved: usize = 0;
    var seen: usize = 0;
    for (0..700) |_| {
        const p = was.point(c, if (outside) wall else 0.5);
        const kept = was.far(p, open, false);
        const gap = was.far(p, open, true);
        if (@min(kept, gap) < slack) continue;
        const in = was.has(p);
        const now = is.has(p);
        seen += 1;
        if (in == outside) {
            if (now and !(outside and @min(kept, gap) < slack)) moved += 1;
            continue;
        }
        if (outside and gap < 2.5 * wall) continue;
        if (kept < wall - slack and kept < gap and !now) thin += 1;
        if (@min(kept, if (outside) gap else kept) > 2.3 * wall + slack and now) thick += 1;
    }
    if (thin + thick + moved > 2) return wrong("of {d} points {d} lack a wall, {d} should be hollow, {d} are outside", .{ seen, thin, thick, moved });
    return label;
}
fn endCap(g: *const k.Mesh, f: usize) bool {
    return @abs(g.faces[f].normal[2]) < 1e-6 and blk: {
        for (0..g.edge_count) |i| {
            const e = g.edges[i];
            if ((e.faces[0] == f or e.faces[1] == f) and e.smooth != 0) break :blk false;
        }
        break :blk (g.faces[f].name & 0xFFFF) == 1 or (g.faces[f].name & 0xFFFF) == 2;
    };
}

fn outline(all: *[6]E, c: Dice, wide: f64, what: usize) []const E {
    switch (what) {
        0 => all[0] = .{ .circle = .{ .c = .{ 0, 0 }, .r = wide } },
        1 => all[0] = .{ .rect = .{ .a = .{ -wide, -wide * 0.7 }, .b = .{ wide, wide * 0.7 } } },
        2 => all[0] = .{ .slot = .{ .a = .{ -wide / 2, 0 }, .b = .{ wide / 2, 0 }, .r = wide / 2 } },
        else => {
            const n = 3 + c.upto(4);
            for (0..n) |i| {
                const a = 2 * pi * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n));
                const b = 2 * pi * @as(f64, @floatFromInt(i + 1)) / @as(f64, @floatFromInt(n));
                all[i] = .{ .line = .{ .a = .{ wide * @cos(a), wide * @sin(a) }, .b = .{ wide * @cos(b), wide * @sin(b) } } };
            }
            return all[0..n];
        },
    }
    return all[0..1];
}
fn duct(d: *doc.Doc, c: Dice) !Body {
    const h = c.num(15, 50);
    const wide = c.num(8, 25);
    const narrow = c.num(8, 25);
    const turn: f64 = if (c.coin()) c.num(-0.5, 0.5) else 0;
    const top: doc.Plane = .{ .o = .{ c.num(-0.3, 0.3) * h, c.num(-0.3, 0.3) * h, h }, .x = .{ @cos(turn), @sin(turn), 0 }, .n = .{ 0, 0, 1 } };
    var one: [6]E = undefined;
    var two: [6]E = undefined;
    const a = c.upto(4);
    const b = c.upto(4);
    const names = [_][]const u8{ "circle", "rectangle", "slot", "polygon" };
    const name = try std.fmt.bufPrint(&named, "duct, {s} to {s}{s}", .{ names[a], names[b], if (turn != 0) ", turned" else "" });
    const from = try sketch(d, ground, outline(&one, c, wide, a));
    const to = try sketch(d, top, outline(&two, c, narrow, b));
    _ = try add(d, .{ .loft = .{ .sections = &.{ .{ .sketch = from }, .{ .sketch = to } } } });
    return .{ .name = name, .thin = @min(wide, narrow, h) * 0.8 };
}
var ducts = false;

fn trial(d: *doc.Doc, c: Dice, b: *Body) ![]const u8 {
    label = "";
    b.* = .{ .name = "body", .thin = 1 };
    @memset(&named, 0);
    b.* = (if (ducts) duct(d, c) else body(d, c)) catch |e| {
        if (named[0] != 0) b.name = std.mem.sliceTo(&named, 0);
        return e;
    };
    if (std.posix.getenv("TELL") != null) std.debug.print("{s} ", .{b.name});
    label = "making it";
    const v = try sane(d);
    if (b.volume) |x| if (@abs(v - x) > 0.004 * x) return wrong("holds {d:.2}, should hold {d:.2}", .{ v, x });
    return if (c.upto(2) == 0) rounding(d, c, b.*) else hollowing(d, c, b.*);
}

test "random shapes that once failed" {
    for ([_]u64{ 64, 86, 98, 110, 125, 128, 246, 277, 286, 332, 382, 497, 514, 539, 571, 771, 853, 889, 914, 2654, 218, 263, 438, 976, 10165, 100122, 100201, 100334, 100093, 100269 }) |i| {
        ducts = i >= 100000;
        defer ducts = false;
        var prng = std.Random.DefaultPrng.init(i *% 0x9E3779B97F4A7C15);
        var d = try doc.Doc.init(gpa);
        defer d.deinit();
        var b: Body = undefined;
        why_len = 0;
        _ = trial(&d, .{ .r = prng.random() }, &b) catch |e| {
            if (e == error.Refused and (i == 100093 or i == 100269)) continue;
            std.debug.print("{d}: {s}, {s}: {s}\n", .{ i, b.name, label, why[0..why_len] });
            return e;
        };
    }
}

pub fn main() !void {
    var args = std.process.args();
    _ = args.next();
    const first = try std.fmt.parseInt(u64, args.next() orelse "0", 10);
    const count = try std.fmt.parseInt(u64, args.next() orelse "50", 10);
    const save = args.next();
    const out = std.io.getStdOut().writer();
    ducts = first >= 100000;
    for (first..first + count) |i| {
        try out.print("{d} ", .{i});
        var prng = std.Random.DefaultPrng.init(i *% 0x9E3779B97F4A7C15);
        var d = try doc.Doc.init(gpa);
        defer d.deinit();
        var b: Body = undefined;
        why_len = 0;
        var timer = try std.time.Timer.start();
        const e = trial(&d, .{ .r = prng.random() }, &b);
        const ms = timer.read() / std.time.ns_per_ms;
        if (e) |what| try out.print("ok | {s} | {s} | {d} ms\n", .{ b.name, what, ms }) else |x| try out.print("{s} | {s} | {s} | {d} ms | {s}\n", .{ @errorName(x), b.name, label, ms, if (why_len > 0) why[0..why_len] else k.problem() });
        if (save) |name| {
            const project = @import("project.zig");
            var p = try project.Project.init(gpa);
            defer p.deinit();
            _ = try p.addPart("Part 1", try d.clone(gpa), .{}, null);
            const text = try p.save(gpa);
            defer gpa.free(text);
            try std.fs.cwd().writeFile(.{ .sub_path = name, .data = text });
        }
    }
}
