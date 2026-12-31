const std = @import("std");

pub const V3 = @Vector(3, f64);
pub const V2 = @Vector(2, f64);

pub fn dot(p: V3, q: V3) f64 {
    return @reduce(.Add, p * q);
}
pub fn cross(p: V3, q: V3) V3 {
    return .{ p[1] * q[2] - p[2] * q[1], p[2] * q[0] - p[0] * q[2], p[0] * q[1] - p[1] * q[0] };
}
pub fn scale(p: V3, k: f64) V3 {
    return p * @as(V3, @splat(k));
}
pub fn len(p: V3) f64 {
    return @sqrt(dot(p, p));
}
pub fn unit(p: V3) V3 {
    const l = len(p);
    return if (l < 1e-12) .{ 0, 0, 1 } else scale(p, 1 / l);
}
pub fn scale2(p: V2, k: f64) V2 {
    return p * @as(V2, @splat(k));
}
pub fn len2(p: V2) f64 {
    return @sqrt(@reduce(.Add, p * p));
}
pub fn dist2(p: V2, q: V2) f64 {
    return len2(p - q);
}

pub const Frame = struct {
    o: V3 = .{ 0, 0, 0 },
    x: V3 = .{ 1, 0, 0 },
    n: V3 = .{ 0, 0, 1 },

    pub fn y(f: Frame) V3 {
        return cross(f.n, f.x);
    }
    pub fn at(f: Frame, p: V2) V3 {
        return f.o + scale(f.x, p[0]) + scale(f.y(), p[1]);
    }
    pub fn of(f: Frame, p: V3) V2 {
        return .{ dot(p - f.o, f.x), dot(p - f.o, f.y()) };
    }
    pub fn height(f: Frame, p: V3) f64 {
        return dot(p - f.o, f.n);
    }

    pub fn on(p: V3, normal: V3) Frame {
        const n = unit(normal);
        const x: V3 = if (@abs(n[2]) > 0.9) .{ 1, 0, 0 } else cross(.{ 0, 0, 1 }, n);
        return .{ .o = scale(n, dot(p, n)), .n = n, .x = unit(x - scale(n, dot(x, n))) };
    }
    pub fn moved(f: Frame, p: V3, normal: V3) Frame {
        const n = unit(normal);
        const x = f.x - scale(n, dot(f.x, n));
        if (len(x) < 0.1) return on(p, n);
        return .{ .o = f.o + scale(n, dot(p - f.o, n)), .n = n, .x = unit(x) };
    }
};

pub fn quaternion(b: [3]V3) [4]f64 {
    const sum = b[0][0] + b[1][1] + b[2][2];
    if (sum > 0) {
        const k = @sqrt(sum + 1) * 2;
        return .{ k / 4, (b[1][2] - b[2][1]) / k, (b[2][0] - b[0][2]) / k, (b[0][1] - b[1][0]) / k };
    }
    const i: usize = if (b[0][0] > b[1][1] and b[0][0] > b[2][2]) 0 else if (b[1][1] > b[2][2]) 1 else 2;
    const j = (i + 1) % 3;
    const l = (i + 2) % 3;
    const k = @sqrt(@max(1e-12, 1 + at_(b[i], i) - at_(b[j], j) - at_(b[l], l))) * 2;
    var q: [4]f64 = undefined;
    q[0] = (at_(b[j], l) - at_(b[l], j)) / k;
    q[1 + i] = k / 4;
    q[1 + j] = (at_(b[i], j) + at_(b[j], i)) / k;
    q[1 + l] = (at_(b[i], l) + at_(b[l], i)) / k;
    return q;
}
fn at_(v: V3, i: usize) f64 {
    const a: [3]f64 = v;
    return a[i];
}
pub fn slerp(p: [4]f64, to: [4]f64, k: f64) [4]f64 {
    const P = @Vector(4, f64);
    var q: P = to;
    var c = @reduce(.Add, @as(P, p) * q);
    if (c < 0) {
        q = -q;
        c = -c;
    }
    const w = std.math.acos(@min(1, c));
    const o = if (w < 1e-4) @as(P, p) + (q - @as(P, p)) * @as(P, @splat(k)) else (@as(P, p) * @as(P, @splat(@sin((1 - k) * w))) + q * @as(P, @splat(@sin(k * w)))) / @as(P, @splat(@sin(w)));
    return o / @as(P, @splat(@sqrt(@reduce(.Add, o * o))));
}
pub fn basis(q: [4]f64) [3]V3 {
    const w, const x, const y, const z = q;
    return .{
        .{ 1 - 2 * (y * y + z * z), 2 * (x * y + w * z), 2 * (x * z - w * y) },
        .{ 2 * (x * y - w * z), 1 - 2 * (x * x + z * z), 2 * (y * z + w * x) },
        .{ 2 * (x * z + w * y), 2 * (y * z - w * x), 1 - 2 * (x * x + y * y) },
    };
}

pub const Place = struct {
    m: [12]f64 = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0 },

    fn row(p: Place, i: usize) V3 {
        return .{ p.m[i * 4], p.m[i * 4 + 1], p.m[i * 4 + 2] };
    }
    pub fn shift(p: Place) V3 {
        return .{ p.m[3], p.m[7], p.m[11] };
    }
    pub fn turn(p: Place, d: V3) V3 {
        return .{ dot(p.row(0), d), dot(p.row(1), d), dot(p.row(2), d) };
    }
    pub fn back(p: Place, d: V3) V3 {
        return scale(p.row(0), d[0]) + scale(p.row(1), d[1]) + scale(p.row(2), d[2]);
    }
    pub fn at(p: Place, q: V3) V3 {
        return p.turn(q) + p.shift();
    }
    fn of(columns: [3]V3, to: V3) Place {
        var p: Place = .{};
        for (0..3) |r| {
            for (0..3) |c| p.m[r * 4 + c] = columns[c][r];
            p.m[r * 4 + 3] = to[r];
        }
        return p;
    }
    pub fn then(p: Place, q: Place) Place {
        var columns: [3]V3 = undefined;
        for (&columns, 0..) |*c, i| c.* = unit(q.turn(.{ p.m[i], p.m[4 + i], p.m[8 + i] }));
        return of(columns, q.at(p.shift()));
    }
    pub fn inverse(p: Place) Place {
        return of(.{ p.row(0), p.row(1), p.row(2) }, -p.back(p.shift()));
    }
    pub fn moving(by: V3) Place {
        return of(.{ .{ 1, 0, 0 }, .{ 0, 1, 0 }, .{ 0, 0, 1 } }, by);
    }
    pub fn turning(o: V3, axis: V3, angle: f64) Place {
        const n = unit(axis);
        const c = @cos(angle);
        const s = @sin(angle);
        var columns: [3]V3 = undefined;
        for (&columns, 0..) |*q, i| {
            var e: V3 = .{ 0, 0, 0 };
            e[i] = 1;
            q.* = scale(e, c) + scale(cross(n, e), s) + scale(n, dot(n, e) * (1 - c));
        }
        var p = of(columns, .{ 0, 0, 0 });
        const to = o - p.turn(o);
        p.m[3] = to[0];
        p.m[7] = to[1];
        p.m[11] = to[2];
        return p;
    }
    pub fn onto(from: V3, to: V3, o: V3) Place {
        const a = unit(from);
        const b = unit(to);
        const c = dot(a, b);
        if (c > 1 - 1e-12) return .{};
        const n = if (c < -1 + 1e-9) cross(a, if (@abs(a[2]) < 0.9) V3{ 0, 0, 1 } else V3{ 1, 0, 0 }) else cross(a, b);
        return turning(o, n, std.math.acos(std.math.clamp(c, -1, 1)));
    }
    pub fn angles(p: Place) [3]f64 {
        const y = std.math.asin(std.math.clamp(-p.m[8], -1, 1));
        if (@abs(p.m[8]) > 1 - 1e-12) return .{ std.math.atan2(-p.m[6], p.m[5]), y, 0 };
        return .{ std.math.atan2(p.m[9], p.m[10]), y, std.math.atan2(p.m[4], p.m[0]) };
    }
    pub fn angled(a: [3]f64, to: V3) Place {
        const zero: V3 = .{ 0, 0, 0 };
        return turning(zero, .{ 1, 0, 0 }, a[0]).then(turning(zero, .{ 0, 1, 0 }, a[1])).then(turning(zero, .{ 0, 0, 1 }, a[2])).then(moving(to));
    }
    pub fn still(p: Place) bool {
        for (&p.m, &(Place{}).m) |x, y| if (@abs(x - y) > 1e-12) return false;
        return true;
    }
    pub fn frame(p: Place, f: Frame) Frame {
        return .{ .o = p.at(f.o), .x = p.turn(f.x), .n = p.turn(f.n) };
    }
};

pub fn toSegment(p: V2, a: V2, b: V2) f64 {
    const d = b - a;
    const l = @reduce(.Add, d * d);
    const t = if (l < 1e-18) 0 else std.math.clamp(@reduce(.Add, (p - a) * d) / l, 0, 1);
    return dist2(p, a + scale2(d, t));
}

pub const Size = struct { name: []const u8, text: []const u8 };
pub fn starts(c: u8) bool {
    return std.ascii.isAlphabetic(c) or c == '_' or c >= 0x80;
}
pub fn continues(c: u8) bool {
    return starts(c) or std.ascii.isDigit(c);
}
pub fn number(text: []const u8) ?f64 {
    var p: Parser = .{ .t = text };
    return p.whole();
}
pub const Value = struct { v: f64, named: bool };
pub fn evaluate(text: []const u8, sizes: []const Size) ?Value {
    var p: Parser = .{ .t = text, .sizes = sizes };
    const v = p.whole() orelse return null;
    return .{ .v = v, .named = p.named };
}
const Parser = struct {
    t: []const u8,
    i: usize = 0,
    sizes: []const Size = &.{},
    named: bool = false,
    inside: u32 = 0,

    fn whole(p: *Parser) ?f64 {
        const v = p.sum() orelse return null;
        p.blanks();
        return if (p.i == p.t.len and std.math.isFinite(v)) v else null;
    }
    fn known(p: *Parser) ?f64 {
        const from = p.i;
        while (p.i < p.t.len and continues(p.t[p.i])) p.i += 1;
        for (p.sizes) |s| if (std.mem.eql(u8, s.name, p.t[from..p.i])) {
            if (p.inside >= 8) return null;
            var q: Parser = .{ .t = s.text, .sizes = p.sizes, .inside = p.inside + 1 };
            p.named = true;
            return q.whole();
        };
        return null;
    }
    fn blanks(p: *Parser) void {
        while (p.i < p.t.len and p.t[p.i] == ' ') p.i += 1;
    }
    fn take(p: *Parser, s: []const u8) bool {
        p.blanks();
        if (!std.mem.startsWith(u8, p.t[p.i..], s)) return false;
        p.i += s.len;
        return true;
    }
    fn sum(p: *Parser) ?f64 {
        var v = p.product() orelse return null;
        while (true) {
            if (p.take("+")) v += p.product() orelse return null else if (p.take("-")) v -= p.product() orelse return null else return v;
        }
    }
    fn product(p: *Parser) ?f64 {
        var v = p.one(0) orelse return null;
        while (true) {
            if (p.take("*")) v *= p.one(0) orelse return null else if (p.take("/")) v /= p.one(0) orelse return null else return v;
        }
    }
    fn one(p: *Parser, deep: u32) ?f64 {
        if (deep > 32) return null;
        if (p.take("-")) return -(p.one(deep + 1) orelse return null);
        if (p.take("+")) return p.one(deep + 1);
        var v: f64 = undefined;
        if (p.take("(")) {
            v = p.sum() orelse return null;
            if (!p.take(")")) return null;
        } else if (p.i < p.t.len and starts(p.t[p.i])) {
            return p.known();
        } else {
            const from = p.i;
            while (p.i < p.t.len and (std.ascii.isDigit(p.t[p.i]) or p.t[p.i] == '.' or p.t[p.i] == ',')) p.i += 1;
            if (from == p.i or p.i - from > 40) return null;
            var b: [40]u8 = undefined;
            for (p.t[from..p.i], b[0 .. p.i - from]) |c, *o| o.* = if (c == ',') '.' else c;
            v = std.fmt.parseFloat(f64, b[0 .. p.i - from]) catch return null;
        }
        if (p.take("mm")) return v;
        if (p.take("cm")) return v * 10;
        if (p.take("in") or p.take("\"")) return v * 25.4;
        return v;
    }
};

pub fn show(buf: []u8, v: f64) []const u8 {
    const s = std.fmt.bufPrint(buf, "{d:.3}", .{v}) catch return "?";
    var n = s.len;
    while (n > 0 and s[n - 1] == '0') n -= 1;
    if (n > 0 and s[n - 1] == '.') n -= 1;
    if (std.mem.eql(u8, s[0..n], "-0")) return s[1..n];
    return s[0..n];
}

test number {
    const eq = std.testing.expectApproxEqAbs;
    try eq(@as(f64, 12.5), number("12.5").?, 1e-12);
    try eq(@as(f64, 12.5), number("12,5").?, 1e-12);
    try eq(@as(f64, 25.4), number(" 1 in").?, 1e-12);
    try eq(@as(f64, 14), number("2+3*4").?, 1e-12);
    try eq(@as(f64, -20), number("-(2+3)*4").?, 1e-12);
    try std.testing.expect(number("") == null);
    try std.testing.expect(number("1/0") == null);
    try std.testing.expect(number("3 x") == null);
}
test evaluate {
    const eq = std.testing.expectApproxEqAbs;
    const s = [_]Size{ .{ .name = "wall", .text = "3" }, .{ .name = "box", .text = "wall*10 + 1cm" }, .{ .name = "a", .text = "b" }, .{ .name = "b", .text = "a" } };
    try eq(@as(f64, 40), evaluate("box", &s).?.v, 1e-12);
    try eq(@as(f64, -37), evaluate("-(box - wall)", &s).?.v, 1e-12);
    try std.testing.expect(evaluate("2*wall", &s).?.named);
    try std.testing.expect(!evaluate("2*3 mm", &s).?.named);
    try std.testing.expect(evaluate("a", &s) == null);
    try std.testing.expect(evaluate("walls", &s) == null);
}
test show {
    var b: [40]u8 = undefined;
    try std.testing.expectEqualStrings("12.5", show(&b, 12.5));
    try std.testing.expectEqualStrings("100", show(&b, 100));
    try std.testing.expectEqualStrings("0", show(&b, -0.00001));
}
test Frame {
    const f = Frame.on(.{ 3, 4, 7 }, .{ 0, 0, 1 });
    try std.testing.expectEqual(V3{ 0, 0, 7 }, f.o);
    try std.testing.expectEqual(V2{ 1, 2 }, f.of(f.at(.{ 1, 2 })));
    const front = Frame.on(.{ 0, -5, 0 }, .{ 0, -1, 0 });
    try std.testing.expectEqual(V3{ 1, 0, 0 }, front.x);
    try std.testing.expectEqual(V3{ 0, 0, 1 }, front.y());
}

test Place {
    const near = std.testing.expectApproxEqAbs;
    const p = Place.turning(.{ 1, 2, 3 }, .{ 0, 0, 1 }, std.math.pi / 2.0).then(Place.moving(.{ 5, 0, 0 }));
    const q = p.at(.{ 2, 2, 3 });
    for ([3]f64{ 6, 3, 3 }, 0..) |v, i| try near(v, q[i], 1e-12);
    try std.testing.expect(p.then(p.inverse()).still());
    const a = Place.angled(.{ 0.3, -0.7, 2.1 }, .{ 1, 2, 3 });
    for (a.angles(), [3]f64{ 0.3, -0.7, 2.1 }) |x, y| try near(y, x, 1e-12);
    for ([_][3]f64{ .{ 0.4, std.math.pi / 2.0, 0 }, .{ 0.4, -std.math.pi / 2.0, 0 } }) |w| {
        const b = Place.angled(w, .{ 0, 0, 0 });
        for (&Place.angled(b.angles(), .{ 0, 0, 0 }).m, &b.m) |x, y| try near(y, x, 1e-6);
    }
    for ([_]V3{ .{ 1, 0, 0 }, .{ 0, 0, -1 }, .{ 0, 0, 1 } }) |to| {
        const d = Place.onto(.{ 0, 0, 1 }, to, .{ 4, 4, 4 });
        for (0..3) |i| try near(to[i], d.turn(.{ 0, 0, 1 })[i], 1e-9);
        for (0..3) |i| try near(4, d.at(.{ 4, 4, 4 })[i], 1e-9);
    }
}
