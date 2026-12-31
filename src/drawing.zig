const std = @import("std");
const m = @import("math.zig");
const k = @import("kernel.zig");
const sk = @import("sketch.zig");
const V2 = m.V2;
const Out = std.ArrayListUnmanaged(u8);
const Points = std.ArrayListUnmanaged(V2);

fn chain(all: []const k.Curve, from: usize) usize {
    var n = from + 1;
    if (all[from].kind != k.c.CZ_LINE or all[from].pad == 0) return n;
    while (n < all.len and all[n].kind == k.c.CZ_LINE and all[n].pad == all[from].pad and m.dist2(all[n - 1].q, all[n].p) < 1e-6) n += 1;
    return n;
}

const Dxf = struct {
    a: std.mem.Allocator,
    out: Out = .empty,

    fn text(d: *Dxf, code: u32, t: []const u8) !void {
        try d.out.writer(d.a).print("{d}\r\n{s}\r\n", .{ code, t });
    }
    fn whole(d: *Dxf, code: u32, v: i64) !void {
        try d.out.writer(d.a).print("{d}\r\n{d}\r\n", .{ code, v });
    }
    fn real(d: *Dxf, code: u32, v: f64) !void {
        try d.out.writer(d.a).print("{d}\r\n{d:.6}\r\n", .{ code, v + 0.0 });
    }
    fn point(d: *Dxf, code: u32, p: V2) !void {
        try d.real(code, p[0]);
        try d.real(code + 10, p[1]);
        try d.real(code + 20, 0);
    }
    fn draw(d: *Dxf, all: []const k.Curve, layer: []const u8) !void {
        var i: usize = 0;
        while (i < all.len) {
            const n = chain(all, i);
            defer i = n;
            const c = all[i];
            if (n - i > 1) {
                const closed = m.dist2(all[n - 1].q, c.p) < 1e-6;
                try d.text(0, "POLYLINE");
                try d.text(8, layer);
                try d.whole(66, 1);
                try d.point(10, .{ 0, 0 });
                try d.whole(70, @intFromBool(closed));
                for (all[i..n]) |q| try d.vertex(layer, q.p);
                if (!closed) try d.vertex(layer, all[n - 1].q);
                try d.text(0, "SEQEND");
                try d.text(8, layer);
                continue;
            }
            if (c.kind == k.c.CZ_LINE) {
                try d.text(0, "LINE");
                try d.text(8, layer);
                try d.point(10, c.p);
                try d.point(11, c.q);
                continue;
            }
            const arc = sk.arcOf(c) orelse continue;
            try d.text(0, if (c.kind == k.c.CZ_CIRCLE) "CIRCLE" else "ARC");
            try d.text(8, layer);
            try d.point(10, arc.c);
            try d.real(40, arc.r);
            if (c.kind == k.c.CZ_CIRCLE) continue;
            const from = if (arc.turn > 0) arc.from else arc.from + arc.turn;
            try d.real(50, degrees(from));
            try d.real(51, degrees(from + @abs(arc.turn)));
        }
    }
    fn vertex(d: *Dxf, layer: []const u8, p: V2) !void {
        try d.text(0, "VERTEX");
        try d.text(8, layer);
        try d.point(10, p);
    }
};
fn degrees(w: f64) f64 {
    return @mod(std.math.radiansToDegrees(w), 360);
}

pub fn toDxf(a: std.mem.Allocator, c: *const k.Curves) ![]u8 {
    var d: Dxf = .{ .a = a };
    errdefer d.out.deinit(a);
    for ([_][]const u8{ "SECTION", "HEADER", "$ACADVER", "AC1009", "$INSUNITS" }, [_]u32{ 0, 2, 9, 1, 9 }) |t, code| try d.text(code, t);
    try d.whole(70, 4);
    try d.text(9, "$MEASUREMENT");
    try d.whole(70, 1);
    try d.text(0, "ENDSEC");
    try d.text(0, "SECTION");
    try d.text(2, "TABLES");
    try d.text(0, "TABLE");
    try d.text(2, "LTYPE");
    try d.whole(70, 2);
    for ([_][]const u8{ "CONTINUOUS", "HIDDEN" }, [_][]const f64{ &.{}, &.{ 3, -1.5 } }) |name, dashes| {
        try d.text(0, "LTYPE");
        try d.text(2, name);
        try d.whole(70, 0);
        try d.text(3, name);
        try d.whole(72, 65);
        try d.whole(73, @intCast(dashes.len));
        try d.real(40, if (dashes.len > 0) 4.5 else 0);
        for (dashes) |v| try d.real(49, v);
    }
    try d.text(0, "ENDTAB");
    try d.text(0, "TABLE");
    try d.text(2, "LAYER");
    try d.whole(70, 2);
    for ([_][]const u8{ "0", "HIDDEN" }, [_][]const u8{ "CONTINUOUS", "HIDDEN" }, [_]i64{ 7, 8 }) |name, line, color| {
        try d.text(0, "LAYER");
        try d.text(2, name);
        try d.whole(70, 0);
        try d.whole(62, color);
        try d.text(6, line);
    }
    try d.text(0, "ENDTAB");
    try d.text(0, "ENDSEC");
    try d.text(0, "SECTION");
    try d.text(2, "ENTITIES");
    try d.draw(c.list.items, "0");
    try d.draw(c.hidden.items, "HIDDEN");
    try d.text(0, "ENDSEC");
    try d.text(0, "EOF");
    return d.out.toOwnedSlice(a);
}

pub fn toSvg(a: std.mem.Allocator, c: *const k.Curves) ![]u8 {
    var lo: V2 = @splat(std.math.inf(f64));
    var hi: V2 = @splat(-std.math.inf(f64));
    for ([_][]const k.Curve{ c.list.items, c.hidden.items }) |all| for (all) |q| {
        const arc = if (q.kind == k.c.CZ_LINE) null else sk.arcOf(q);
        for (0..if (arc == null) 2 else 65) |i| {
            const p: V2 = if (arc) |x| x.at(@as(f64, @floatFromInt(i)) / 64) else if (i == 0) q.p else q.q;
            lo = @min(lo, p);
            hi = @max(hi, p);
        }
    };
    if (lo[0] > hi[0]) return error.Nothing;
    lo -= @splat(1);
    hi += @splat(1);
    var out: Out = .empty;
    errdefer out.deinit(a);
    const w = out.writer(a);
    try w.print("<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"{d:.4}mm\" height=\"{d:.4}mm\" viewBox=\"{d:.4} {d:.4} {d:.4} {d:.4}\">\n", .{ hi[0] - lo[0], hi[1] - lo[1], lo[0], -hi[1], hi[0] - lo[0], hi[1] - lo[1] });
    for ([_][]const k.Curve{ c.hidden.items, c.list.items }, [_][]const u8{ "stroke=\"#888\" stroke-dasharray=\"3 1.5\"", "stroke=\"#000\"" }) |all, look| {
        if (all.len == 0) continue;
        try w.print("<g fill=\"none\" stroke-width=\"0.25\" stroke-linecap=\"round\" {s}>\n", .{look});
        var i: usize = 0;
        while (i < all.len) {
            const n = chain(all, i);
            defer i = n;
            const q = all[i];
            if (q.kind == k.c.CZ_CIRCLE) {
                try w.print("<circle cx=\"{d:.5}\" cy=\"{d:.5}\" r=\"{d:.5}\"/>\n", .{ q.p[0], -q.p[1], q.r });
                continue;
            }
            try w.print("<path d=\"M{d:.5} {d:.5}", .{ q.p[0], -q.p[1] });
            if (q.kind == k.c.CZ_ARC) if (sk.arcOf(q)) |x| {
                try w.print("A{d:.5} {d:.5} 0 {d} {d} {d:.5} {d:.5}\"/>\n", .{ x.r, x.r, @intFromBool(@abs(x.turn) > std.math.pi), @intFromBool(x.turn < 0), q.q[0], -q.q[1] });
                continue;
            };
            for (all[i..n]) |l| try w.print("L{d:.5} {d:.5}", .{ l.q[0], -l.q[1] });
            try w.writeAll("\"/>\n");
        }
        try w.writeAll("</g>\n");
    }
    try w.writeAll("</svg>\n");
    return out.toOwnedSlice(a);
}

const Pair = struct { code: i32, v: []const u8 };
const Reader = struct {
    lines: std.mem.SplitIterator(u8, .scalar),
    held: ?Pair = null,

    fn next(r: *Reader) ?Pair {
        if (r.held) |p| {
            r.held = null;
            return p;
        }
        const code = std.mem.trim(u8, r.lines.next() orelse return null, " \t\r");
        const v = std.mem.trim(u8, r.lines.next() orelse return null, " \t\r");
        return .{ .code = std.fmt.parseInt(i32, code, 10) catch return null, .v = v };
    }
};
const Loaded = struct { entities: []sk.Entity, skipped: usize };

pub fn readDxf(a: std.mem.Allocator, data: []const u8) !Loaded {
    if (std.mem.startsWith(u8, data, "AutoCAD Binary DXF")) return error.Binary;
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const tmp = arena.allocator();
    var r: Reader = .{ .lines = std.mem.splitScalar(u8, data, '\n') };
    var out: std.ArrayListUnmanaged(sk.Entity) = .empty;
    errdefer out.deinit(a);
    var skipped: usize = 0;
    var unit: f64 = 1;
    var section: []const u8 = "";
    var known = false;
    while (r.next()) |p| {
        if (p.code == 9 and std.mem.eql(u8, p.v, "$INSUNITS")) {
            if (r.next()) |u| unit = switch (std.fmt.parseInt(i32, u.v, 10) catch 0) {
                1 => 25.4,
                2 => 304.8,
                5 => 10,
                6 => 1000,
                else => 1,
            };
            continue;
        }
        if (p.code != 0) continue;
        if (std.mem.eql(u8, p.v, "SECTION")) {
            known = true;
            if (r.next()) |n| section = n.v;
            continue;
        }
        if (std.mem.eql(u8, p.v, "ENDSEC")) section = "";
        if (!std.mem.eql(u8, section, "ENTITIES")) continue;
        var some: std.ArrayListUnmanaged(Pair) = .empty;
        while (r.next()) |q| {
            if (q.code == 0) {
                r.held = q;
                break;
            }
            try some.append(tmp, q);
        }
        const e: Raw = .{ .p = some.items };
        const from = out.items.len;
        if (std.mem.eql(u8, p.v, "LINE")) {
            try out.append(a, .{ .line = .{ .a = e.point(10), .b = e.point(11) } });
        } else if (std.mem.eql(u8, p.v, "CIRCLE")) {
            try out.append(a, .{ .circle = .{ .c = e.point(10), .r = e.real(40, 0) } });
        } else if (std.mem.eql(u8, p.v, "ARC")) {
            try out.append(a, .{ .arc = .{ .c = e.point(10), .r = e.real(40, 0), .from = std.math.degreesToRadians(e.real(50, 0)), .to = std.math.degreesToRadians(e.real(51, 0)) } });
        } else if (std.mem.eql(u8, p.v, "LWPOLYLINE") or std.mem.eql(u8, p.v, "POLYLINE")) {
            var points: Points = .empty;
            var bulges: std.ArrayListUnmanaged(f64) = .empty;
            if (p.v[0] == 'L') {
                for (e.p) |q| switch (q.code) {
                    10 => {
                        try points.append(tmp, .{ num(q.v), 0 });
                        try bulges.append(tmp, 0);
                    },
                    20 => if (points.items.len > 0) {
                        points.items[points.items.len - 1][1] = num(q.v);
                    },
                    42 => if (points.items.len > 0) {
                        bulges.items[bulges.items.len - 1] = num(q.v);
                    },
                    else => {},
                };
            } else while (r.next()) |q| {
                if (q.code != 0) continue;
                if (!std.mem.eql(u8, q.v, "VERTEX")) {
                    if (!std.mem.eql(u8, q.v, "SEQEND")) r.held = q;
                    break;
                }
                var v: std.ArrayListUnmanaged(Pair) = .empty;
                while (r.next()) |z| {
                    if (z.code == 0) {
                        r.held = z;
                        break;
                    }
                    try v.append(tmp, z);
                }
                const one: Raw = .{ .p = v.items };
                try points.append(tmp, one.point(10));
                try bulges.append(tmp, one.real(42, 0));
            }
            const closed = @as(u32, @intFromFloat(@abs(e.real(70, 0)))) & 1 != 0;
            const n = points.items.len;
            if (n > 1) for (0..if (closed) n else n - 1) |i| try bulged(a, &out, points.items[i], points.items[(i + 1) % n], bulges.items[i]);
        } else if (std.mem.eql(u8, p.v, "ELLIPSE")) {
            const c = e.point(10);
            const long = e.point(11);
            const short = m.scale2(V2{ -long[1], long[0] }, e.real(40, 1));
            const start = e.real(41, 0);
            const turn = sk.sweepOf(start, e.real(42, std.math.tau));
            const n = 48;
            var last = c + m.scale2(long, @cos(start)) + m.scale2(short, @sin(start));
            for (1..n + 1) |i| {
                const w = start + turn * @as(f64, @floatFromInt(i)) / n;
                const q = c + m.scale2(long, @cos(w)) + m.scale2(short, @sin(w));
                try out.append(a, .{ .line = .{ .a = last, .b = q } });
                last = q;
            }
        } else if (std.mem.eql(u8, p.v, "SPLINE")) {
            try spline(a, tmp, &out, e);
        } else if (!std.mem.eql(u8, p.v, "VERTEX") and !std.mem.eql(u8, p.v, "SEQEND")) skipped += 1;
        const mirrored = e.real(230, 1) < 0;
        for (out.items[from..]) |*x| scaled(x, unit, mirrored);
        var i = from;
        while (i < out.items.len) if (out.items[i].nothing()) {
            _ = out.orderedRemove(i);
        } else {
            i += 1;
        };
    }
    if (!known) return error.BadFile;
    return .{ .entities = try out.toOwnedSlice(a), .skipped = skipped };
}
const Raw = struct {
    p: []const Pair,
    fn real(e: Raw, code: i32, or_: f64) f64 {
        for (e.p) |q| if (q.code == code) return num(q.v);
        return or_;
    }
    fn point(e: Raw, code: i32) V2 {
        return .{ e.real(code, 0), e.real(code + 10, 0) };
    }
};
fn num(t: []const u8) f64 {
    const v = std.fmt.parseFloat(f64, t) catch return 0;
    return if (std.math.isFinite(v) and @abs(v) < 1e9) v else 0;
}
fn bulged(a: std.mem.Allocator, out: *std.ArrayListUnmanaged(sk.Entity), p: V2, q: V2, b: f64) !void {
    if (@abs(b) > 1e-6) {
        const d = q - p;
        if (sk.arcThrough(p, m.scale2(p + q, 0.5) + m.scale2(V2{ d[1], -d[0] }, b / 2), q)) |e| return out.append(a, e);
    }
    try out.append(a, .{ .line = .{ .a = p, .b = q } });
}
fn scaled(e: *sk.Entity, u: f64, mirrored: bool) void {
    const s: V2 = .{ if (mirrored) -u else u, u };
    switch (e.*) {
        .circle => |*c| {
            c.c = @as(V2, c.c) * s;
            c.r *= u;
        },
        .arc => |*c| {
            c.c = @as(V2, c.c) * s;
            c.r *= u;
            if (mirrored) c.* = .{ .c = c.c, .r = c.r, .from = std.math.pi - c.to, .to = std.math.pi - c.from };
        },
        .polygon, .gear => {},
        inline else => |*l| {
            l.a = @as(V2, l.a) * s;
            l.b = @as(V2, l.b) * s;
        },
    }
}
fn spline(a: std.mem.Allocator, tmp: std.mem.Allocator, out: *std.ArrayListUnmanaged(sk.Entity), e: Raw) !void {
    var knots: std.ArrayListUnmanaged(f64) = .empty;
    var weights: std.ArrayListUnmanaged(f64) = .empty;
    var points: Points = .empty;
    var fits: Points = .empty;
    for (e.p) |q| switch (q.code) {
        40 => try knots.append(tmp, num(q.v)),
        41 => try weights.append(tmp, num(q.v)),
        10 => try points.append(tmp, .{ num(q.v), 0 }),
        20 => if (points.items.len > 0) {
            points.items[points.items.len - 1][1] = num(q.v);
        },
        11 => try fits.append(tmp, .{ num(q.v), 0 }),
        21 => if (fits.items.len > 0) {
            fits.items[fits.items.len - 1][1] = num(q.v);
        },
        else => {},
    };
    const deg: usize = @intFromFloat(std.math.clamp(e.real(71, 3), 1, 9));
    const n = points.items.len;
    const t = knots.items;
    if (n <= deg or t.len != n + deg + 1) {
        for (1..@max(1, fits.items.len)) |i| try out.append(a, .{ .line = .{ .a = fits.items[i - 1], .b = fits.items[i] } });
        return;
    }
    const steps = @min(400, (n - deg) * 12);
    var last: ?V2 = null;
    for (0..steps + 1) |i| {
        const u = t[deg] + (t[n] - t[deg]) * @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(steps));
        var s = deg;
        while (s + 1 < n and u >= t[s + 1]) s += 1;
        var d: [10][3]f64 = undefined;
        for (0..deg + 1) |j| {
            const p = points.items[s - deg + j];
            const w = if (weights.items.len == n) weights.items[s - deg + j] else 1;
            d[j] = .{ p[0] * w, p[1] * w, w };
        }
        for (1..deg + 1) |lap| {
            var j = deg;
            while (j >= lap) : (j -= 1) {
                const lo = t[j + s - deg];
                const span = t[j + 1 + s - lap] - lo;
                const f = if (span < 1e-12) 0 else (u - lo) / span;
                for (0..3) |z| d[j][z] = d[j - 1][z] * (1 - f) + d[j][z] * f;
            }
        }
        const w = if (d[deg][2] == 0) 1 else d[deg][2];
        const p: V2 = .{ d[deg][0] / w, d[deg][1] / w };
        if (last) |l| try out.append(a, .{ .line = .{ .a = l, .b = p } });
        last = p;
    }
}

test "DXF there and back" {
    const t = std.testing;
    const all = [_]sk.Entity{
        .{ .line = .{ .a = .{ 0, 0 }, .b = .{ 10, 5 } } },
        .{ .circle = .{ .c = .{ 3, 4 }, .r = 2.5 } },
        .{ .arc = .{ .c = .{ -3, 4 }, .r = 7, .from = 0.5, .to = 4 } },
    };
    var c: k.Curves = .{ .a = t.allocator };
    defer c.deinit();
    for (all) |e| try e.curves(&c.list, t.allocator);
    for (0..3) |i| try c.list.append(t.allocator, .{ .kind = k.c.CZ_LINE, .pad = 9, .p = .{ @floatFromInt(i), 0 }, .q = .{ @floatFromInt(i + 1), 0 } });
    const text = try toDxf(t.allocator, &c);
    defer t.allocator.free(text);
    const back = try readDxf(t.allocator, text);
    defer t.allocator.free(back.entities);
    try t.expectEqual(6, back.entities.len);
    try t.expectEqual(0, back.skipped);
    for (all, back.entities[0..3]) |x, y| {
        var p: [5]V2 = undefined;
        var q: [5]V2 = undefined;
        for (x.handles(&p), y.handles(&q)) |v, w| try t.expect(m.dist2(v, w) < 1e-5);
    }
    const svg = try toSvg(t.allocator, &c);
    defer t.allocator.free(svg);
    try t.expect(std.mem.indexOf(u8, svg, "<circle cx=\"3.00000\" cy=\"-4.00000\" r=\"2.50000\"/>") != null);
    try t.expectError(error.BadFile, readDxf(t.allocator, "hello"));
}
test "DXF: bulges, splines, inches" {
    const t = std.testing;
    const text = "0\nSECTION\n2\nHEADER\n9\n$INSUNITS\n70\n1\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n" ++
        "0\nLWPOLYLINE\n90\n2\n70\n1\n10\n0\n20\n0\n42\n1\n10\n1\n20\n0\n42\n1\n" ++
        "0\nSPLINE\n71\n1\n40\n0\n40\n0\n40\n1\n40\n1\n10\n0\n20\n0\n10\n2\n20\n2\n0\nTEXT\n1\nhi\n0\nENDSEC\n0\nEOF\n";
    const r = try readDxf(t.allocator, text);
    defer t.allocator.free(r.entities);
    try t.expectEqual(1, r.skipped);
    for (r.entities[0..2]) |e| {
        try t.expectApproxEqAbs(12.7, e.arc.r, 1e-9);
        try t.expect(m.dist2(e.arc.c, .{ 12.7, 0 }) < 1e-9);
    }
    try t.expect(m.dist2(r.entities[r.entities.len - 1].line.b, .{ 50.8, 50.8 }) < 1e-9);
}
