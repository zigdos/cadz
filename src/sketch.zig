const std = @import("std");
const m = @import("math.zig");
const k = @import("kernel.zig");
const V2 = m.V2;

pub const Kind = enum { line, rect, circle, slot, arc, polygon, gear };

pub const Entity = union(Kind) {
    line: struct { a: [2]f64, b: [2]f64 },
    rect: struct { a: [2]f64, b: [2]f64 },
    circle: struct { c: [2]f64, r: f64 },
    slot: struct { a: [2]f64, b: [2]f64, r: f64 },
    arc: struct { c: [2]f64, r: f64, from: f64, to: f64 },
    polygon: Polygon,
    gear: Gear,

    pub fn curves(e: Entity, out: *std.ArrayListUnmanaged(k.Curve), a: std.mem.Allocator) !void {
        switch (e) {
            .line => |l| try out.append(a, line(l.a, l.b)),
            .rect => |r| {
                const c = corners(r.a, r.b);
                for (0..4) |i| try out.append(a, line(c[i], c[(i + 1) % 4]));
            },
            .circle => |c| try out.append(a, .{ .kind = k.c.CZ_CIRCLE, .p = c.c, .r = c.r }),
            .arc => |c| {
                const turn = sweepOf(c.from, c.to);
                try out.append(a, .{ .kind = k.c.CZ_ARC, .p = polar(c.c, c.r, c.from), .m = polar(c.c, c.r, c.from + turn / 2), .q = polar(c.c, c.r, c.from + turn) });
            },
            .polygon => |g| for (0..g.count()) |i| try out.append(a, line(g.corner(i), g.corner(i + 1))),
            .gear => |g| try g.curves(out, a),
            .slot => |s| {
                const p: V2 = s.a;
                const q: V2 = s.b;
                const l = m.dist2(p, q);
                if (l < 1e-6) return out.append(a, .{ .kind = k.c.CZ_CIRCLE, .p = s.a, .r = s.r });
                const d = m.scale2(q - p, s.r / l);
                const side: V2 = .{ -d[1], d[0] };
                try out.append(a, line(p + side, q + side));
                try out.append(a, .{ .kind = k.c.CZ_ARC, .p = q + side, .q = q - side, .m = q + d });
                try out.append(a, line(q - side, p - side));
                try out.append(a, .{ .kind = k.c.CZ_ARC, .p = p - side, .q = p + side, .m = p - d });
            },
        }
    }

    pub fn handles(e: Entity, out: *[5]V2) []V2 {
        switch (e) {
            .line => |l| out[0..2].* = .{ l.a, l.b },
            .rect => |r| {
                out[0..4].* = corners(r.a, r.b);
                return out[0..4];
            },
            .circle => |c| {
                out[0] = c.c;
                return out[0..1];
            },
            .polygon => |g| out[0..2].* = .{ g.c, g.corner(0) },
            .gear => |g| out[0..2].* = .{ g.c, polar(g.c, g.tip(), g.turn) },
            .slot => |s| out[0..2].* = .{ s.a, s.b },
            .arc => |c| {
                out[0..3].* = .{ polar(c.c, c.r, c.from), polar(c.c, c.r, c.to), c.c };
                return out[0..3];
            },
        }
        return out[0..2];
    }
    pub fn setHandle(e: *Entity, i: usize, p: V2) void {
        switch (e.*) {
            .line => |*l| if (i == 0) {
                l.a = p;
            } else {
                l.b = p;
            },
            .rect => |*r| switch (i) {
                0 => r.a = p,
                1 => {
                    r.b[0] = p[0];
                    r.a[1] = p[1];
                },
                2 => r.b = p,
                else => {
                    r.a[0] = p[0];
                    r.b[1] = p[1];
                },
            },
            .circle => |*c| c.c = p,
            inline .polygon, .gear => |*g| if (i == 0) {
                g.c = p;
            } else {
                const d = p - @as(V2, g.c);
                if (m.len2(d) < 1e-6) return;
                g.turn = std.math.atan2(d[1], d[0]);
                if (@hasField(@TypeOf(g.*), "r")) g.r = m.len2(d);
            },
            .slot => |*s| if (i == 0) {
                s.a = p;
            } else {
                s.b = p;
            },
            .arc => |*c| if (i == 2) {
                c.c = p;
            } else {
                const other = polar(c.c, c.r, if (i == 0) c.to else c.from);
                const middle = polar(c.c, c.r, c.from + sweepOf(c.from, c.to) / 2);
                if (arcThrough(if (i == 0) p else other, middle, if (i == 0) other else p)) |n| e.* = n;
            },
        }
    }
    pub fn move(e: *Entity, d: V2) void {
        switch (e.*) {
            inline .circle, .arc, .polygon, .gear => |*c| c.c = @as(V2, c.c) + d,
            inline else => |*l| {
                l.a = @as(V2, l.a) + d;
                l.b = @as(V2, l.b) + d;
            },
        }
    }
    pub fn middles(e: Entity, out: *[5]V2) []V2 {
        switch (e) {
            .line => |l| out[0] = mid(l.a, l.b),
            .rect => |r| {
                const c = corners(r.a, r.b);
                for (0..4) |i| out[i] = mid(c[i], c[(i + 1) % 4]);
                out[4] = mid(r.a, r.b);
                return out[0..5];
            },
            .circle => |c| {
                for ([4]V2{ .{ 1, 0 }, .{ 0, 1 }, .{ -1, 0 }, .{ 0, -1 } }, out[0..4]) |d, *o| o.* = @as(V2, c.c) + m.scale2(d, c.r);
                return out[0..4];
            },
            .slot => |s| out[0] = mid(s.a, s.b),
            .polygon => |g| {
                const n = @min(5, g.count());
                for (out[0..n], 0..) |*o, i| o.* = mid(g.corner(i), g.corner(i + 1));
                return out[0..n];
            },
            .gear => |g| out[0] = g.c,
            .arc => |c| out[0] = polar(c.c, c.r, c.from + sweepOf(c.from, c.to) / 2),
        }
        return out[0..1];
    }
    pub fn distance(e: Entity, p: V2) f64 {
        switch (e) {
            .line => |l| return m.toSegment(p, l.a, l.b),
            .rect => |r| {
                const c = corners(r.a, r.b);
                var d: f64 = std.math.inf(f64);
                for (0..4) |i| d = @min(d, m.toSegment(p, c[i], c[(i + 1) % 4]));
                return d;
            },
            .circle => |c| return @abs(m.dist2(p, c.c) - c.r),
            .slot => |s| return @abs(m.toSegment(p, s.a, s.b) - s.r),
            .polygon => |g| {
                var d: f64 = std.math.inf(f64);
                for (0..g.count()) |i| d = @min(d, m.toSegment(p, g.corner(i), g.corner(i + 1)));
                return d;
            },
            .gear => |g| {
                const d = m.dist2(p, g.c);
                const rim = @max(0, @abs(d - g.radius() + 0.125 * g.module) - 1.125 * g.module);
                return if (g.bore > 0) @min(rim, @abs(d - g.bore / 2)) else rim;
            },
            .arc => |c| {
                const d = p - @as(V2, c.c);
                if (@mod(std.math.atan2(d[1], d[0]) - c.from, std.math.tau) <= sweepOf(c.from, c.to)) return @abs(m.len2(d) - c.r);
                return @min(m.dist2(p, polar(c.c, c.r, c.from)), m.dist2(p, polar(c.c, c.r, c.to)));
            },
        }
    }
    pub fn straight(e: Entity, near: V2) ?[2]V2 {
        switch (e) {
            .line => |l| return .{ l.a, l.b },
            .rect => |r| {
                const c = corners(r.a, r.b);
                var best: usize = 0;
                for (1..4) |i| if (m.toSegment(near, c[i], c[(i + 1) % 4]) < m.toSegment(near, c[best], c[best + 1 & 3])) {
                    best = i;
                };
                return .{ c[best], c[best + 1 & 3] };
            },
            else => return null,
        }
    }
    pub fn nothing(e: Entity) bool {
        return switch (e) {
            .line => |l| m.dist2(l.a, l.b) < 1e-4,
            .rect => |r| @abs(r.a[0] - r.b[0]) < 1e-4 or @abs(r.a[1] - r.b[1]) < 1e-4,
            .circle => |c| c.r < 1e-4,
            .slot => |s| s.r < 1e-4,
            .polygon => |g| g.r < 1e-4,
            .gear => |g| g.module < 1e-3,
            .arc => |c| c.r < 1e-4 or sweepOf(c.from, c.to) * c.r < 1e-4,
        };
    }

    pub fn sizes(e: Entity, out: *[8]Size) []Size {
        switch (e) {
            .polygon => |g| {
                out[0..6].* = .{ .{ .name = "Across flats", .v = g.flats() }, .{ .name = "Across corners", .v = g.r * 2 }, .{ .name = "Sides", .v = @floatFromInt(g.count()), .unit = "" }, .{ .name = "Angle", .v = std.math.radiansToDegrees(g.turn), .unit = "°" }, .{ .name = "Center X", .v = g.c[0] }, .{ .name = "Center Y", .v = g.c[1] } };
                return out[0..6];
            },
            .gear => |g| {
                out.* = .{ .{ .name = "Teeth", .v = @floatFromInt(g.count()), .unit = "" }, .{ .name = "Module", .v = g.module }, .{ .name = "Bore", .v = g.bore }, .{ .name = "Pressure angle", .v = g.pressure, .unit = "°" }, .{ .name = "Play", .v = g.play }, .{ .name = "Angle", .v = std.math.radiansToDegrees(g.turn), .unit = "°" }, .{ .name = "Center X", .v = g.c[0] }, .{ .name = "Center Y", .v = g.c[1] } };
                return out;
            },
            .line => |l| {
                const d = @as(V2, l.b) - @as(V2, l.a);
                out[0..2].* = .{ .{ .name = "Length", .v = m.len2(d) }, .{ .name = "Angle", .v = std.math.radiansToDegrees(std.math.atan2(d[1], d[0])), .unit = "°" } };
                return out[0..2];
            },
            .rect => |r| {
                out[0..4].* = .{ .{ .name = "Width", .v = @abs(r.b[0] - r.a[0]) }, .{ .name = "Height", .v = @abs(r.b[1] - r.a[1]) }, .{ .name = "Center X", .v = (r.a[0] + r.b[0]) / 2 }, .{ .name = "Center Y", .v = (r.a[1] + r.b[1]) / 2 } };
                return out[0..4];
            },
            .circle => |c| {
                out[0..3].* = .{ .{ .name = "Diameter", .v = c.r * 2 }, .{ .name = "Center X", .v = c.c[0] }, .{ .name = "Center Y", .v = c.c[1] } };
                return out[0..3];
            },
            .slot => |s| {
                const d = @as(V2, s.b) - @as(V2, s.a);
                out[0..3].* = .{ .{ .name = "Width", .v = s.r * 2 }, .{ .name = "Centers", .v = m.len2(d) }, .{ .name = "Angle", .v = std.math.radiansToDegrees(std.math.atan2(d[1], d[0])), .unit = "°" } };
                return out[0..3];
            },
            .arc => |c| {
                out[0..4].* = .{ .{ .name = "Radius", .v = c.r }, .{ .name = "Angle", .v = std.math.radiansToDegrees(sweepOf(c.from, c.to)), .unit = "°" }, .{ .name = "Center X", .v = c.c[0] }, .{ .name = "Center Y", .v = c.c[1] } };
                return out[0..4];
            },
        }
    }
    pub fn setSize(e: *Entity, i: usize, v: f64) void {
        switch (e.*) {
            .polygon => |*g| switch (i) {
                0 => if (v > 0) {
                    g.r *= v / g.flats();
                },
                1 => if (v > 0) {
                    g.r = v / 2;
                },
                2 => {
                    const flats_ = g.flats();
                    g.n = whole(v, 3, 100);
                    g.r *= flats_ / g.flats();
                },
                3 => g.turn = std.math.degreesToRadians(v),
                else => g.c[i - 4] = v,
            },
            .gear => |*g| switch (i) {
                0 => g.n = whole(v, 5, 300),
                1 => if (v > 0) {
                    g.module = v;
                },
                2 => g.bore = @max(0, v),
                3 => g.pressure = std.math.clamp(v, 10, 35),
                4 => g.play = @max(0, v),
                5 => g.turn = std.math.degreesToRadians(v),
                else => g.c[i - 6] = v,
            },
            .line => |*l| l.b = turned(l.a, l.b, i, v),
            .rect => |*r| {
                const n = i % 2;
                const c = (r.a[n] + r.b[n]) / 2;
                const half = (r.b[n] - r.a[n]) / 2;
                if (i < 2) {
                    if (v > 0) r.b[n] = r.a[n] + std.math.copysign(v, if (half == 0) 1 else half);
                } else {
                    r.a[n] += v - c;
                    r.b[n] += v - c;
                }
            },
            .circle => |*c| if (i == 0) {
                if (v > 0) c.r = v / 2;
            } else {
                c.c[i - 1] = v;
            },
            .slot => |*s| if (i == 0) {
                if (v > 0) s.r = v / 2;
            } else {
                s.b = turned(s.a, s.b, i - 1, v);
            },
            .arc => |*c| switch (i) {
                0 => if (v > 0) {
                    c.r = v;
                },
                1 => if (v > 0 and v < 360) {
                    c.to = c.from + std.math.degreesToRadians(v);
                },
                else => c.c[i - 2] = v,
            },
        }
    }
};
pub const Size = struct { name: []const u8, v: f64, unit: []const u8 = "mm" };
pub const Polygon = struct {
    c: [2]f64,
    r: f64,
    n: u32 = 6,
    turn: f64 = 0,

    pub fn count(g: Polygon) usize {
        return std.math.clamp(g.n, 3, 100);
    }
    pub fn corner(g: Polygon, i: usize) V2 {
        return polar(g.c, g.r, g.turn + std.math.tau * @as(f64, @floatFromInt(i % g.count())) / @as(f64, @floatFromInt(g.count())));
    }
    fn half(g: Polygon) f64 {
        return @cos(std.math.pi / @as(f64, @floatFromInt(g.count())));
    }
    pub fn flats(g: Polygon) f64 {
        return g.r * g.half() * @as(f64, if (g.count() % 2 == 0) 2 else 1 + 1 / g.half());
    }
    pub fn offset(g: *Polygon, by: f64) void {
        g.r += by / g.half();
    }
};
pub const Gear = struct {
    c: [2]f64,
    module: f64 = 1,
    n: u32 = 20,
    turn: f64 = std.math.pi / 2.0,
    bore: f64 = 0,
    pressure: f64 = 20,
    play: f64 = 0,

    pub fn count(g: Gear) usize {
        return std.math.clamp(g.n, 5, 300);
    }
    pub fn radius(g: Gear) f64 {
        return g.module * @as(f64, @floatFromInt(g.count())) / 2;
    }
    pub fn tip(g: Gear) f64 {
        return g.radius() + g.module;
    }
    fn unwound(r: f64, base: f64) f64 {
        return @sqrt(@max(0, r * r / (base * base) - 1));
    }
    fn width(t: f64, lean: f64) f64 {
        return lean - t + std.math.atan(t);
    }
    fn arc(p: V2, q: V2, r: V2) k.Curve {
        return .{ .kind = k.c.CZ_ARC, .p = p, .m = q, .q = r };
    }
    pub fn curves(g: Gear, out: *std.ArrayListUnmanaged(k.Curve), a: std.mem.Allocator) !void {
        const n: f64 = @floatFromInt(g.count());
        const r = g.radius();
        const pressure = std.math.degreesToRadians(std.math.clamp(g.pressure, 10, 35));
        const base = r * @cos(pressure);
        const low = r - 1.25 * g.module;
        const lean = (std.math.pi / 2.0 - 0.5 * std.math.clamp(g.play / g.module, 0, 1)) / n + @tan(pressure) - pressure;
        var top = g.tip();
        while (top > r and width(unwound(top, base), lean) < 0.02 / n) top -= g.module * 0.01;
        const gap = std.math.pi / n - width(unwound(@max(base, low), base), lean);
        const bend = std.math.clamp(0.9 * low * gap, 0.02 * g.module, 0.38 * g.module);
        const start = @sqrt((low + bend) * (low + bend) - bend * bend);
        const t0 = unwound(@max(base, start), base);
        const t1 = unwound(top, base);
        const foot = width(t0, lean);
        const lean_in = std.math.asin(bend / (low + bend));
        const at = struct {
            fn at(q: Gear, b: f64, l: f64, w: f64, t: f64, side: f64) V2 {
                return polar(q.c, b * @sqrt(1 + t * t), w + side * width(t, l));
            }
        }.at;
        for (0..g.count()) |i| {
            const w = g.turn + std.math.tau * @as(f64, @floatFromInt(i)) / n;
            const next = w + std.math.tau / n;
            const high = @max(base, start) > start + 1e-6;
            if (high) try out.append(a, line(polar(g.c, start, w - foot), at(g, base, lean, w, t0, -1)));
            const h = (t1 - t0) / 4;
            for ([_]f64{ 0, 2 }) |j| try out.append(a, arc(at(g, base, lean, w, t0 + h * j, -1), at(g, base, lean, w, t0 + h * (j + 1), -1), at(g, base, lean, w, t0 + h * (j + 2), -1)));
            const cap = width(t1, lean);
            try out.append(a, arc(polar(g.c, top, w - cap), polar(g.c, top, w), polar(g.c, top, w + cap)));
            for ([_]f64{ 4, 2 }) |j| try out.append(a, arc(at(g, base, lean, w, t0 + h * j, 1), at(g, base, lean, w, t0 + h * (j - 1), 1), at(g, base, lean, w, t0 + h * (j - 2), 1)));
            if (high) try out.append(a, line(at(g, base, lean, w, t0, 1), polar(g.c, start, w + foot)));
            const from = w + foot + lean_in;
            const to = next - foot - lean_in;
            for ([_]f64{ from, to }, 0..) |v, side| {
                const o = polar(g.c, low + bend, v);
                const p = polar(g.c, start, if (side == 0) w + foot else next - foot);
                const q = polar(g.c, low, v);
                const d = p + q - m.scale2(o, 2);
                const middle = o + m.scale2(d, bend / m.len2(d));
                if (side == 1) {
                    if (to - from > 1e-7) try out.append(a, arc(polar(g.c, low, from), polar(g.c, low, (from + to) / 2), q));
                    try out.append(a, arc(q, middle, p));
                } else try out.append(a, arc(p, middle, if (to - from > 1e-7) q else polar(g.c, low, to)));
            }
        }
        if (g.bore > 1e-3 and g.bore / 2 < low - 1e-3) try out.append(a, .{ .kind = k.c.CZ_CIRCLE, .p = g.c, .r = g.bore / 2 });
    }
};
fn whole(v: f64, lo: f64, hi: f64) u32 {
    return @intFromFloat(@round(std.math.clamp(v, lo, hi)));
}

pub fn polar(c: V2, r: f64, w: f64) V2 {
    return c + V2{ r * @cos(w), r * @sin(w) };
}
pub fn sweepOf(from: f64, to: f64) f64 {
    const t = @mod(to - from, std.math.tau);
    return if (t < 1e-9) std.math.tau else t;
}
pub fn leaving(e: Entity, p: V2) ?V2 {
    var b: [5]V2 = undefined;
    if (e != .line and e != .arc) return null;
    const h = e.handles(&b);
    for (0..2) |i| if (m.dist2(h[i], p) < 1e-6) return switch (e) {
        .line => m.scale2(h[i] - h[1 - i], 1 / @max(1e-12, m.dist2(h[0], h[1]))),
        .arc => |c| polar(.{ 0, 0 }, 1, if (i == 0) c.from - std.math.pi / 2.0 else c.to + std.math.pi / 2.0),
        else => unreachable,
    };
    return null;
}
pub fn middleAlong(p: V2, way: V2, q: V2) ?V2 {
    const d = q - p;
    const turn = std.math.atan2(way[0] * d[1] - way[1] * d[0], way[0] * d[0] + way[1] * d[1]);
    if (@abs(turn) < 1e-3 or @abs(turn) > std.math.pi - 1e-3) return null;
    return polar(p, m.dist2(p, q) / 2 / @cos(turn / 2), std.math.atan2(way[1], way[0]) + turn / 2);
}
pub fn arcThrough(p: V2, q: V2, b: V2) ?Entity {
    const a = arcOf(.{ .kind = k.c.CZ_ARC, .p = p, .m = q, .q = b }) orelse return null;
    if (a.r > 1e6) return null;
    return .{ .arc = if (a.turn > 0) .{ .c = a.c, .r = a.r, .from = a.from, .to = a.from + a.turn } else .{ .c = a.c, .r = a.r, .from = a.from + a.turn, .to = a.from } };
}
pub const Arc = struct {
    c: V2,
    r: f64,
    from: f64,
    turn: f64,
    pub fn at(s: Arc, t: f64) V2 {
        return polar(s.c, s.r, s.from + s.turn * t);
    }
};
pub fn arcOf(c: k.Curve) ?Arc {
    if (c.kind == k.c.CZ_CIRCLE) return .{ .c = c.p, .r = c.r, .from = 0, .turn = std.math.tau };
    const p: V2 = c.p;
    const a = @as(V2, c.m) - p;
    const b = @as(V2, c.q) - p;
    const d = 2 * (a[0] * b[1] - a[1] * b[0]);
    if (@abs(d) < 1e-12) return null;
    const aa = @reduce(.Add, a * a);
    const bb = @reduce(.Add, b * b);
    const o: V2 = .{ (b[1] * aa - a[1] * bb) / d, (a[0] * bb - b[0] * aa) / d };
    const from = std.math.atan2(-o[1], -o[0]);
    const to = std.math.atan2(b[1] - o[1], b[0] - o[0]);
    const turn = @mod(to - from, std.math.tau);
    return .{ .c = p + o, .r = m.len2(o), .from = from, .turn = if (d > 0) turn else turn - std.math.tau };
}

fn turned(a: V2, b: V2, i: usize, v: f64) V2 {
    const d = b - a;
    const l = if (i == 0) v else m.len2(d);
    const w = if (i == 1) std.math.degreesToRadians(v) else std.math.atan2(d[1], d[0]);
    if (i == 0 and v <= 0) return b;
    return a + V2{ l * @cos(w), l * @sin(w) };
}
pub fn line(p: [2]f64, q: [2]f64) k.Curve {
    return .{ .kind = k.c.CZ_LINE, .p = p, .q = q };
}
pub fn corners(a: V2, b: V2) [4]V2 {
    return .{ a, .{ b[0], a[1] }, b, .{ a[0], b[1] } };
}
fn mid(a: V2, b: V2) V2 {
    return m.scale2(a + b, 0.5);
}

pub fn outline(g: *const k.Mesh, f: m.Frame, a: std.mem.Allocator) ![]k.Curve {
    var out: std.ArrayListUnmanaged(k.Curve) = .empty;
    for (g.edges[0..g.edge_count]) |e| {
        if (e.kind < 0 or e.count < 2) continue;
        const n: usize = @intCast(e.count);
        const flat = for (0..n) |i| {
            if (@abs(f.height(k.lineOf(g, e, i))) > 1e-3) break false;
        } else true;
        if (!flat) continue;
        const p = f.of(k.lineOf(g, e, 0));
        const q = f.of(k.lineOf(g, e, n - 1));
        if (e.kind == k.c.CZ_LINE) {
            try out.append(a, line(p, q));
        } else if (m.dist2(p, q) < 1e-6) {
            try out.append(a, .{ .kind = k.c.CZ_CIRCLE, .p = f.of(e.center), .r = e.radius });
        } else {
            try out.append(a, .{ .kind = k.c.CZ_ARC, .p = p, .q = q, .m = f.of(k.lineOf(g, e, n / 2)) });
        }
    }
    return out.toOwnedSlice(a);
}

test "sizes go in and come out" {
    const all = [_]Entity{
        .{ .line = .{ .a = .{ 1, 2 }, .b = .{ 4, 6 } } },
        .{ .rect = .{ .a = .{ 10, 10 }, .b = .{ 0, 5 } } },
        .{ .circle = .{ .c = .{ 1, 1 }, .r = 3 } },
        .{ .slot = .{ .a = .{ 0, 0 }, .b = .{ 10, 0 }, .r = 2 } },
        .{ .arc = .{ .c = .{ 1, 2 }, .r = 3, .from = 0.5, .to = 2 } },
    };
    for (all) |one| {
        var b: [8]Size = undefined;
        for (0..one.sizes(&b).len) |i| {
            var e = one;
            e.setSize(i, 7.5);
            var now: [8]Size = undefined;
            for (e.sizes(&now), one.sizes(&b), 0..) |x, was, j| {
                if (one == .rect and i < 2 and j == i + 2) continue;
                try std.testing.expectApproxEqAbs(if (i == j) 7.5 else was.v, x.v, 1e-9);
            }
        }
    }
}
