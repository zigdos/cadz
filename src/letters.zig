const std = @import("std");
const bz = @import("basicz");
const m = @import("math.zig");
const k = @import("kernel.zig");
const V2 = m.V2;
const Font = @typeInfo(@import("ui.zig").Font).pointer.child;

pub const Error = error{ OutOfMemory, NoLetter, NoFont };
const Edge = struct { a: V2, c: V2, b: V2 };

pub const Drawn = struct {
    curves: std.ArrayListUnmanaged(k.Curve) = .empty,
    lines: std.ArrayListUnmanaged([2]V2) = .empty,

    pub fn deinit(d: *Drawn, a: std.mem.Allocator) void {
        d.curves.deinit(a);
        d.lines.deinit(a);
    }
    pub fn inside(d: *const Drawn, p: V2) bool {
        var n: i32 = 0;
        for (d.lines.items) |l| {
            const up = l[0][1] <= p[1];
            if (up == (l[1][1] <= p[1])) continue;
            const x = l[0][0] + (p[1] - l[0][1]) / (l[1][1] - l[0][1]) * (l[1][0] - l[0][0]);
            if (x > p[0]) n += if (up) 1 else -1;
        }
        return n != 0;
    }
    fn add(d: *Drawn, a: std.mem.Allocator, e: Edge, straight: bool) !void {
        if (m.len2(e.b - e.a) < 1e-7) return;
        try d.curves.append(a, .{ .kind = if (straight) k.c.CZ_LINE else k.c.CZ_BEND, .p = e.a, .q = e.b, .m = e.c });
        const n: usize = if (straight) 1 else 8;
        var was = e.a;
        for (1..n + 1) |i| {
            const t = @as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n));
            const now: V2 = if (straight) e.b else m.scale2(e.a, (1 - t) * (1 - t)) + m.scale2(e.c, 2 * t * (1 - t)) + m.scale2(e.b, t * t);
            try d.lines.append(a, .{ was, now });
            was = now;
        }
    }
};

const Reader = struct {
    f: Font,
    a: std.mem.Allocator,
    out: *Drawn,

    fn u16_(r: *const Reader, i: usize) usize {
        return if (i + 2 > r.f.b.len) 0 else std.mem.readInt(u16, r.f.b[i..][0..2], .big);
    }
    fn i16_(r: *const Reader, i: usize) f64 {
        return if (i + 2 > r.f.b.len) 0 else @floatFromInt(std.mem.readInt(i16, r.f.b[i..][0..2], .big));
    }
    fn number(r: *const Reader, code: u32) usize {
        const t = r.f.cmap;
        const n = r.u16_(t + 6) / 2;
        for (0..n) |i| {
            if (code > r.u16_(t + 14 + i * 2)) continue;
            const first = r.u16_(t + 16 + n * 2 + i * 2);
            if (code < first) return 0;
            const delta = r.u16_(t + 16 + n * 4 + i * 2);
            const at = t + 16 + n * 6 + i * 2;
            const off = r.u16_(at);
            if (off == 0) return (code + delta) & 0xFFFF;
            const g = r.u16_(at + off + (code - first) * 2);
            return if (g == 0) 0 else (g + delta) & 0xFFFF;
        }
        return 0;
    }
    fn wide(r: *const Reader, g: usize) f64 {
        return @floatFromInt(r.u16_(r.f.hmtx + @min(g, r.f.metrics - 1) * 4));
    }
    fn start(r: *const Reader, g: usize) usize {
        const at = r.f.loca;
        return if (r.f.long) r.u16_(at + g * 4) << 16 | r.u16_(at + g * 4 + 2) else r.u16_(at + g * 2) * 2;
    }
    fn draw(r: *Reader, g: usize, x: [6]f64, deep: u32) Error!void {
        if (g >= r.f.glyphs or deep > 6 or r.start(g + 1) <= r.start(g)) return;
        const top = r.f.glyf + r.start(g);
        const count = r.i16_(top);
        if (count < 0) return r.parts(top + 10, x, deep);
        const nc: usize = @intFromFloat(count);
        if (nc == 0) return;
        const n = r.u16_(top + 10 + (nc - 1) * 2) + 1;
        const flags = try r.a.alloc(u8, n);
        defer r.a.free(flags);
        const pts = try r.a.alloc(V2, n);
        defer r.a.free(pts);
        var p = top + 10 + nc * 2;
        p += 2 + r.u16_(p);
        var i: usize = 0;
        while (i < n) {
            if (p + 2 > r.f.b.len) return;
            const v = r.f.b[p];
            p += 1;
            var many: usize = 1;
            if (v & 8 != 0) {
                many += r.f.b[p];
                p += 1;
            }
            for (0..many) |_| if (i < n) {
                flags[i] = v;
                i += 1;
            };
        }
        for (0..2) |axis| {
            var v: f64 = 0;
            for (pts, flags) |*q, fl| {
                const same = fl & @as(u8, if (axis == 0) 16 else 32) != 0;
                if (fl & @as(u8, if (axis == 0) 2 else 4) != 0) {
                    if (p >= r.f.b.len) return;
                    const d: f64 = @floatFromInt(r.f.b[p]);
                    p += 1;
                    v += if (same) d else -d;
                } else if (!same) {
                    v += r.i16_(p);
                    p += 2;
                }
                if (axis == 0) q[0] = v else q[1] = v;
            }
        }
        for (pts) |*to| {
            const q = to.*;
            to.* = .{ x[0] * q[0] + x[2] * q[1] + x[4], x[1] * q[0] + x[3] * q[1] + x[5] };
        }
        var from: usize = 0;
        for (0..nc) |c| {
            const end = @min(n, r.u16_(top + 10 + c * 2) + 1);
            if (end <= from) continue;
            try r.contour(pts[from..end], flags[from..end]);
            from = end;
        }
    }
    fn contour(r: *Reader, pts: []const V2, flags: []const u8) !void {
        const n = pts.len;
        const last = pts[n - 1];
        const first: V2 = if (flags[0] & 1 != 0) pts[0] else if (flags[n - 1] & 1 != 0) last else m.scale2(pts[0] + last, 0.5);
        var at = first;
        var bend: ?V2 = null;
        for (0..n + 1) |i| {
            if (i == 0 and flags[0] & 1 != 0) continue;
            const q = if (i < n) pts[i] else first;
            if (i == n or flags[i] & 1 != 0) {
                try r.out.add(r.a, .{ .a = at, .c = bend orelse at, .b = q }, bend == null);
                at = q;
                bend = null;
            } else {
                if (bend) |b| {
                    const h = m.scale2(b + q, 0.5);
                    try r.out.add(r.a, .{ .a = at, .c = b, .b = h }, false);
                    at = h;
                }
                bend = q;
            }
        }
    }
    fn parts(r: *Reader, from: usize, x: [6]f64, deep: u32) Error!void {
        var p = from;
        while (p + 6 <= r.f.b.len) {
            const fl = r.u16_(p);
            const g = r.u16_(p + 2);
            p += 4;
            var d: V2 = undefined;
            if (fl & 1 != 0) {
                d = .{ r.i16_(p), r.i16_(p + 2) };
                p += 4;
            } else {
                d = .{ @floatFromInt(@as(i8, @bitCast(r.f.b[p]))), @floatFromInt(@as(i8, @bitCast(r.f.b[p + 1]))) };
                p += 2;
            }
            if (fl & 2 == 0) d = .{ 0, 0 };
            var q = [4]f64{ 1, 0, 0, 1 };
            const n: usize = if (fl & 8 != 0) 1 else if (fl & 0x40 != 0) 2 else if (fl & 0x80 != 0) 4 else 0;
            for (0..n) |i| {
                const v = r.i16_(p + i * 2) / 16384;
                if (n == 1) q = .{ v, 0, 0, v } else if (n == 2) q[i * 3] = v else q[i] = v;
            }
            p += n * 2;
            try r.draw(g, .{
                x[0] * q[0] + x[2] * q[1],        x[1] * q[0] + x[3] * q[1],
                x[0] * q[2] + x[2] * q[3],        x[1] * q[2] + x[3] * q[3],
                x[0] * d[0] + x[2] * d[1] + x[4], x[1] * d[0] + x[3] * d[1] + x[5],
            }, deep + 1);
            if (fl & 0x20 == 0) return;
        }
    }
};

pub const Letter = struct { c: u32, wide: f64, e: []const [6]f64 };

pub fn cut(a: std.mem.Allocator, bytes: []const u8, words: []const u8) Error![]Letter {
    var tall: Drawn = .{};
    defer tall.deinit(a);
    var r: Reader = .{ .f = Font.init(a, if (bytes.len > 0) bytes else return error.NoFont) catch return error.NoFont, .a = a, .out = &tall };
    try r.draw(r.number('H'), .{ 1, 0, 0, 1, 0, 0 }, 0);
    var high: f64 = 0;
    for (tall.lines.items) |l| high = @max(high, l[0][1]);
    if (high < 1) high = 0.7 / @as(f64, r.f.scale);
    var out: std.ArrayListUnmanaged(Letter) = .empty;
    const text = std.unicode.Utf8View.init(words) catch return error.NoLetter;
    var i = text.iterator();
    while (i.nextCodepoint()) |c| {
        const g = r.number(c);
        if (g == 0) return error.NoLetter;
        if (letter(out.items, c) != null) continue;
        var one: Drawn = .{};
        defer one.deinit(a);
        r.out = &one;
        try r.draw(g, .{ 1 / high, 0, 0, 1 / high, 0, 0 }, 0);
        const e = try a.alloc([6]f64, one.curves.items.len);
        for (e, one.curves.items) |*to, q| {
            const bend = if (q.kind == k.c.CZ_LINE) q.p else q.m;
            to.* = .{ q.p[0], q.p[1], bend[0], bend[1], q.q[0], q.q[1] };
            for (to) |*v| v.* = @round(v.* * 1e5) / 1e5;
        }
        try out.append(a, .{ .c = c, .wide = r.wide(g) / high, .e = e });
    }
    return out.items;
}
pub fn letter(all: []const Letter, c: u32) ?*const Letter {
    for (all) |*l| if (l.c == c) return l;
    return null;
}
pub fn draw(a: std.mem.Allocator, words: []const u8, size: f64, turn: f64, at: V2, fixed: bool, own: []const Letter) Error!Drawn {
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const all = if (own.len > 0) own else try cut(arena.allocator(), bz.picture.own[if (fixed) 0 else 1], words);
    var out: Drawn = .{};
    errdefer out.deinit(a);
    const text = std.unicode.Utf8View.init(words) catch return error.NoLetter;
    var long: f64 = 0;
    var i = text.iterator();
    while (i.nextCodepoint()) |c| long += (letter(all, c) orelse return error.NoLetter).wide;
    const x: V2 = .{ size * @cos(turn), size * @sin(turn) };
    const y: V2 = .{ -x[1], x[0] };
    var pen = at - m.scale2(x, long / 2) - m.scale2(y, 0.5);
    i = text.iterator();
    while (i.nextCodepoint()) |c| {
        const l = letter(all, c).?;
        for (l.e) |e| {
            var p: [3]V2 = undefined;
            for (&p, 0..) |*q, n| q.* = pen + m.scale2(x, e[n * 2]) + m.scale2(y, e[n * 2 + 1]);
            try out.add(a, .{ .a = p[0], .c = p[1], .b = p[2] }, e[0] == e[2] and e[1] == e[3]);
        }
        pen += m.scale2(x, l.wide);
    }
    return out;
}
