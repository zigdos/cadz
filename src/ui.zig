const std = @import("std");
const bz = @import("basicz");
const m = @import("math.zig");
const render = @import("render.zig");
const mix = render.mix;

pub const theme = struct {
    pub const bar = 0x23272E;
    pub const panel = 0x2A2F37;
    pub const raised = 0x363C46;
    pub const line = 0x3D444F;
    pub const field = 0x1C2026;
    pub const text = 0xE8EBEF;
    pub const dim = 0x98A1AE;
    pub const accent = 0x3B8EEA;
    pub const green = 0x3FB37F;
    pub const red = 0xE0605A;
    pub const orange = 0xF0A040;
};

pub const Rect = struct {
    x: f32 = 0,
    y: f32 = 0,
    w: f32 = 0,
    h: f32 = 0,

    pub fn has(r: Rect, x: f32, y: f32) bool {
        return x >= r.x and y >= r.y and x < r.x + r.w and y < r.y + r.h;
    }
    pub fn inset(r: Rect, d: f32) Rect {
        return .{ .x = r.x + d, .y = r.y + d, .w = r.w - 2 * d, .h = r.h - 2 * d };
    }
};

pub const Font = @typeInfo(@typeInfo(@TypeOf(bz.picture.ownFont)).@"fn".return_type.?).optional.child;

pub const Canvas = struct {
    px: []u32,
    w: i32,
    h: i32,
    font: Font,
    log: ?*std.ArrayList(Said) = null,

    pub const Said = struct { r: Rect, b: [96]u8, n: usize };

    const Box = struct { x0: usize, x1: usize, y0: usize, y1: usize };
    fn box(c: *const Canvas, x0: f32, y0: f32, x1: f32, y1: f32) ?Box {
        const w: f32 = @floatFromInt(c.w);
        const h: f32 = @floatFromInt(c.h);
        const b: Box = .{
            .x0 = @intFromFloat(std.math.clamp(@floor(x0), 0, w)),
            .x1 = @intFromFloat(std.math.clamp(@ceil(x1), 0, w)),
            .y0 = @intFromFloat(std.math.clamp(@floor(y0), 0, h)),
            .y1 = @intFromFloat(std.math.clamp(@ceil(y1), 0, h)),
        };
        return if (b.x0 < b.x1 and b.y0 < b.y1) b else null;
    }
    fn row(c: *Canvas, y: usize) []u32 {
        const w: usize = @intCast(c.w);
        return c.px[y * w ..][0..w];
    }

    pub fn fill(c: *Canvas, r: Rect, color: u32) void {
        const b = c.box(@round(r.x), @round(r.y), @round(r.x + r.w), @round(r.y + r.h)) orelse return;
        for (b.y0..b.y1) |y| @memset(c.row(y)[b.x0..b.x1], color);
    }
    pub fn round(c: *Canvas, r: Rect, radius: f32, color: u32, alpha: f32) void {
        const b = c.box(r.x, r.y, r.x + r.w, r.y + r.h) orelse return;
        const hw = r.w / 2;
        const hh = r.h / 2;
        const q = @min(radius, hw, hh);
        for (b.y0..b.y1) |y| {
            const dy = @abs(@as(f32, @floatFromInt(y)) + 0.5 - r.y - hh) - hh + q;
            const line_ = c.row(y);
            for (b.x0..b.x1) |x| {
                const dx = @abs(@as(f32, @floatFromInt(x)) + 0.5 - r.x - hw) - hw + q;
                const d = if (dx > 0 and dy > 0) @sqrt(dx * dx + dy * dy) - q else @max(dx, dy) - q;
                const cover = std.math.clamp(0.5 - d, 0, 1) * alpha;
                if (cover > 0) line_[x] = mix(line_[x], color, cover);
            }
        }
    }
    pub fn line(c: *Canvas, x0: f32, y0: f32, x1: f32, y1: f32, half: f32, color: u32, alpha: f32) void {
        const r = half + 1;
        const b = c.box(@min(x0, x1) - r, @min(y0, y1) - r, @max(x0, x1) + r, @max(y0, y1) + r) orelse return;
        const dx = x1 - x0;
        const dy = y1 - y0;
        const long = @sqrt(dx * dx + dy * dy);
        const over = 1 / @max(long * long, 1e-9);
        for (b.y0..b.y1) |y| {
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            var from: usize = b.x0;
            var to: usize = b.x1;
            if (@abs(dy) > 0.01) {
                const x = x0 + (py - y0) * dx / dy;
                const side = r * long / @abs(dy);
                from = @max(from, @as(usize, @intFromFloat(std.math.clamp(@floor(x - side), 0, @as(f32, @floatFromInt(c.w))))));
                to = @min(to, @as(usize, @intFromFloat(std.math.clamp(@ceil(x + side), 0, @as(f32, @floatFromInt(c.w))))));
            }
            if (from >= to) continue;
            const line_ = c.row(y);
            for (from..to) |x| {
                const px = @as(f32, @floatFromInt(x)) + 0.5;
                const t = std.math.clamp(((px - x0) * dx + (py - y0) * dy) * over, 0, 1);
                const ex = px - x0 - dx * t;
                const ey = py - y0 - dy * t;
                const cover = half + 0.5 - @sqrt(ex * ex + ey * ey);
                if (cover > 0) line_[x] = mix(line_[x], color, @min(1, cover) * alpha);
            }
        }
    }
    pub fn dot(c: *Canvas, x: f32, y: f32, r: f32, color: u32) void {
        c.round(.{ .x = x - r, .y = y - r, .w = r * 2, .h = r * 2 }, r, color, 1);
    }
    pub fn triangle(c: *Canvas, p: [3]m.V2, color: u32, alpha: f32) void {
        const w: usize = @intCast(c.w);
        var s = render.Spans.flat(p, 0, @intCast(c.h), w) orelse return;
        while (s.next()) |r| for (c.row(r.y)[r.x0..r.x1]) |*q| {
            q.* = mix(q.*, color, alpha);
        };
    }

    pub fn text(c: *Canvas, x: f32, y: f32, size: f32, s: []const u8, color: u32) void {
        _ = c.write(x, y, size, s, color, false, c.w);
    }
    pub fn textIn(c: *Canvas, r: Rect, size: f32, s: []const u8, color: u32) void {
        _ = c.write(r.x, r.y + (r.h - size) / 2, size, s, color, false, @intFromFloat(r.x + r.w));
    }
    pub fn centered(c: *Canvas, r: Rect, size: f32, s: []const u8, color: u32) void {
        c.text(r.x + @max(0, (r.w - c.width(size, s)) / 2), r.y + (r.h - size) / 2, size, s, color);
    }
    pub fn bold(c: *Canvas, x: f32, y: f32, size: f32, s: []const u8, color: u32) void {
        _ = c.write(x, y, size, s, color, true, c.w);
    }
    pub fn boldIn(c: *Canvas, r: Rect, size: f32, s: []const u8, color: u32) void {
        _ = c.write(r.x, r.y + (r.h - size) / 2, size, s, color, true, @intFromFloat(r.x + r.w));
    }
    fn write(c: *Canvas, x: f32, y: f32, size: f32, s: []const u8, color: u32, heavy: bool, limit: i32) f32 {
        if (c.log) |l| {
            var q: Said = .{ .r = .{ .x = x, .y = y, .w = c.width(size, s), .h = size }, .b = undefined, .n = @min(s.len, 96) };
            @memcpy(q.b[0..q.n], s[0..q.n]);
            l.append(q) catch {};
        }
        var pen = x;
        const top: i32 = @intFromFloat(@round(y));
        var it = (std.unicode.Utf8View.init(s) catch return 0).iterator();
        while (it.nextCodepoint()) |u| {
            const g = c.font.get(u, @intFromFloat(@round(size)), heavy, false);
            const gx = @as(i32, @intFromFloat(@round(pen))) + g.x;
            if (gx + g.w > limit) break;
            const gw: usize = @intCast(g.w);
            for (0..@intCast(g.h)) |i| {
                const py = top + g.y + @as(i32, @intCast(i));
                if (py < 0 or py >= c.h) continue;
                const line_ = c.row(@intCast(py));
                for (g.cover[i * gw ..][0..gw], 0..) |v, j| {
                    const px = gx + @as(i32, @intCast(j));
                    if (v == 0 or px < 0 or px >= c.w) continue;
                    const q = &line_[@intCast(px)];
                    q.* = mix(q.*, color, @as(f32, @floatFromInt(v)) / 255);
                }
            }
            pen += g.advance;
        }
        return pen - x;
    }
    pub fn width(c: *Canvas, size: f32, s: []const u8) f32 {
        var w: f32 = 0;
        var it = (std.unicode.Utf8View.init(s) catch return 0).iterator();
        while (it.nextCodepoint()) |u| w += c.font.get(u, @intFromFloat(@round(size)), false, false).advance;
        return w;
    }
};

pub const Icon = enum {
    open,
    clock,
    save,
    share,
    undo,
    redo,
    fit,
    sketch,
    extrude,
    hole,
    line,
    rect,
    circle,
    slot,
    polygon,
    gear,
    centered,
    select,
    box,
    done,
    insert,
    turn,
    move,
    zoom,
    trash,
    eye,
    folder,
    file,
    up,
    new,
    ruler,
    settings,
    about,
    help,
    home,
    cube,
    cube_back,
    plane,
    plane_angle,
    plane_middle,
    revolve,
    sweep,
    loft,
    fillet,
    chamfer,
    push,
    shell,
    tilt,
    split,
    combine,
    copy,
    material,
    mirror,
    row,
    round,
    loose,
    link,
    unlink,
    snap,
    joint,
    fix,
    section,
    sizes,
    thread,
    text,
    overlap,
    wire,
    arc,
    trim,
    offset,
    corner,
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
    fixed,

    fn path(i: Icon) []const u8 {
        return switch (i) {
            .open => "M3 19 L3 5 9 5 11 8 19 8 19 11 M3 19 L6 11 22 11 19 19 3 19",
            .clock => "O12 12 9 M12 6.5 L12 12 16 14.5",
            .save => "M4 4 L17 4 20 7 20 20 4 20 4 4 M8 4 L8 9 15 9 15 4 M7 20 L7 13 17 13 17 20",
            .share => "M12 15 L12 3 M8 7 L12 3 16 7 M4 13 L4 20 20 20 20 13",
            .undo => "M8 5 L4 9 8 13 M4 9 L14 9 A5 14 19 L8 19",
            .redo => "M16 5 L20 9 16 13 M20 9 L10 9 A-5 10 19 L16 19",
            .fit => "M3 8 L3 3 8 3 M16 3 L21 3 21 8 M21 16 L21 21 16 21 M8 21 L3 21 3 16 M8 8 L16 8 16 16 8 16 8 8",
            .sketch => "M3 21 L4 16 16 4 20 8 8 20 3 21 M13 7 L17 11",
            .extrude => "M4 15 L12 19 20 15 12 11 4 15 M4 15 L4 19 12 23 20 19 20 15 M12 13 L12 2 M8 6 L12 2 16 6",
            .hole => "M2 8 L12 3 22 8 12 13 2 8 M2 8 L2 15 12 20 22 15 22 8 O12 8 3",
            .line => "M5 19 L19 5 O4 20 1.5 O20 4 1.5",
            .rect => "M4 6 L20 6 20 18 4 18 4 6",
            .circle => "O12 12 8.5 O12 12 0.8",
            .polygon => "M12 3 L20 7.5 20 16.5 12 21 4 16.5 4 7.5 12 3",
            .gear => "O12 12 6.2 O12 12 2 M12 2.5 L12 5.8 M12 18.2 L12 21.5 M2.5 12 L5.8 12 M18.2 12 L21.5 12 M5.3 5.3 L7.6 7.6 M16.4 16.4 L18.7 18.7 M18.7 5.3 L16.4 7.6 M5.3 18.7 L7.6 16.4",
            .centered => "M3 6 L21 6 21 18 3 18 3 6 M12 9.5 L12 14.5 M9.5 12 L14.5 12",
            .slot => "M8 7 L16 7 A5 16 17 L8 17 A5 8 7",
            .select => "M6 3 L6 18 10 14 13 21 15 20 12 13 18 13 6 3",
            .box => "M3 7 L3 3 7 3 M10 3 L14 3 M17 3 L21 3 21 7 M21 10 L21 14 M21 17 L21 21 17 21 M14 21 L10 21 M7 21 L3 21 3 17 M3 14 L3 10",
            .done => "M4 13 L9 18 20 6",
            .insert => "M12 21 L4 21 4 2 13 2 17 6 17 10 M12 2 L12 7 17 7 M17 13 L17 21 M13 17 L21 17",
            .turn => "M20 12 A8 12 20 A8 4 12 A8 12 4 A8 18.93 8 M19 3 L19 8 14 8",
            .move => "M12 2 L12 22 M2 12 L22 12 M9 5 L12 2 15 5 M9 19 L12 22 15 19 M5 9 L2 12 5 15 M19 9 L22 12 19 15",
            .zoom => "O10 10 7 M15 15 L21 21 M7 10 L13 10 M10 7 L10 13",
            .trash => "M4 6 L20 6 M9 6 L9 3 15 3 15 6 M6 6 L7 21 17 21 18 6 M10 10 L10 17 M14 10 L14 17",
            .eye => "M2 12 A10.94 22 12 A10.94 2 12 O12 12 3",
            .folder => "M3 19 L3 5 9 5 11 8 21 8 21 19 3 19",
            .file => "M5 2 L15 2 19 6 19 22 5 22 5 2 M14 2 L14 7 19 7",
            .up => "M12 20 L12 4 M6 10 L12 4 18 10",
            .new => "M12 4 L12 20 M4 12 L20 12",
            .settings => "M4 6 L20 6 M4 12 L20 12 M4 18 L20 18 O9 6 2.4 O16 12 2.4 O7 18 2.4",
            .about => "O12 12 9 M12 11 L12 17 M12 7 L12 7.6",
            .help => "M12 6 L12 20 21 18 21 4 12 6 3 4 3 18 12 20",
            .home => "M3 12 L12 3 21 12 M6 9.5 L6 20 18 20 18 9.5 M10 20 L10 14 14 14 14 20",
            .cube => "M12 3 L20 7.5 20 16.5 12 21 4 16.5 4 7.5 12 3 M4 7.5 L12 12 20 7.5 M12 12 L12 21",
            .cube_back => "M12 3 L20 7.5 20 16.5 12 21 4 16.5 4 7.5 12 3 M4 16.5 L12 12 20 16.5 M12 12 L12 3",
            .plane => "M3 16 L9 7 21 7 15 16 3 16",
            .plane_angle => "M3 19 L17 19 21 14 7 14 3 19 M7 14 L12 3 21 3 21 14 M8 14 A6 6.5 10",
            .plane_middle => "M3 21 L8 16 21 16 16 21 3 21 M3 8 L8 3 21 3 16 8 3 8 M4 14.5 L7 11.5 M10 11.5 L14 11.5 M17 11.5 L20 11.5",
            .revolve => "M12 2 L12 22 M12 6 L18 6 18 15 12 15 M5 13 A7.5 8 19 M5 13 L3 17 M5 13 L9 15",
            .sweep => "O6 18 3 M6 15 A9 15 6 L20 6 M17 3 L20 6 17 9",
            .loft => "M4 20 L20 20 16 13 8 13 4 20 M9 4 L15 4 M9 4 L8 13 M15 4 L16 13",
            .fillet => "M4 20 L4 12 A8 12 4 L20 4 20 20 4 20",
            .chamfer => "M4 20 L4 12 12 4 20 4 20 20 4 20",
            .push => "M4 13 L20 13 M12 11 L12 2 M8 6 L12 2 16 6 M4 17 L20 17 M4 21 L20 21",
            .shell => "M3 5 L3 20 21 20 21 5 17 5 17 16 7 16 7 5 3 5",
            .tilt => "M5 20 L19 20 14 5 5 5 5 20 M19 20 L19 12",
            .split => "M4 5 L9 5 9 19 4 19 4 5 M15 5 L20 5 20 19 15 19 15 5 M12 2 L12 22",
            .combine => "M3 9 L9 9 9 3 21 3 21 15 15 15 15 21 3 21 3 9",
            .copy => "M4 8 L16 8 16 20 4 20 4 8 M8 8 L8 4 20 4 20 16 16 16",
            .material => "O12 12 9 M12 3 A9 12 21 M12 7 L20 7 M12 12 L21 12 M12 17 L19.5 17",
            .mirror => "M12 2 L12 22 M9 6 L3 18 9 18 9 6 M15 6 L21 18 15 18 15 6",
            .row => "M3 9 L7.5 9 7.5 15 3 15 3 9 M9.75 9 L14.25 9 14.25 15 9.75 15 9.75 9 M16.5 9 L21 9 21 15 16.5 15 16.5 9",
            .round => "O12 4.5 2.2 O18.5 8.2 2.2 O18.5 15.8 2.2 O12 19.5 2.2 O5.5 15.8 2.2 O5.5 8.2 2.2",
            .loose => "M12 4 L21.5 20 2.5 20 12 4 M12 4 L12 20",
            .link => "M10 8 L7 8 A-4 7 16 L10 16 M14 8 L17 8 A4 17 16 L14 16 M8 12 L16 12",
            .unlink => "M9 8 L7 8 A-4 7 16 L9 16 M15 8 L17 8 A4 17 16 L15 16 M10 4 L14 20",
            .joint => "O9 15 3.4 M11.2 12.4 L17 5 M6 13 L3 7 M15 3.4 L19 6.6",
            .fix => "M6 11 L18 11 18 20 6 20 6 11 M9 11 L9 5 15 5 15 11 M12 14 L12 17",
            .snap => "M3 5 L9 5 9 19 3 19 3 5 M21 5 L15 5 15 19 21 19 21 5 M9 12 L15 12",
            .thread => "M7 3 L17 3 M7 21 L17 21 M7 3 L7 21 M17 3 L17 21 M5 8 L19 5 M5 12.5 L19 9.5 M5 17 L19 14 M7 20.5 L19 18.5",
            .text => "M5 7 L5 4 19 4 19 7 M12 4 L12 20 M9 20 L15 20",
            .sizes => "M3 8 L21 8 21 16 3 16 3 8 M7 8 L7 11 M11 8 L11 12 M15 8 L15 11 M18 8 L18 12",
            .section => "M4 8 L12 4 20 8 20 17 12 21 4 17 4 8 M12 4 L12 21 M12 9 L8 7 M12 13.5 L5 10 M12 18 L5 14.5",
            .wire => "M4 8 L12 4 20 8 20 16 12 20 4 16 4 8 M4 8 L12 12 20 8 M12 12 L12 20 M4 16 L12 12 20 16 M12 4 L12 12",
            .overlap => "O9 12 6 O15 12 6",
            .arc => "M4 18 A10 20 18 O4 18 1.5 O20 18 1.5",
            .trim => "M4 4 L15 17 M20 4 L9 17 O7 19 2.6 O17 19 2.6",
            .offset => "M4 20 L4 10 A6 10 4 L20 4 M10 20 L10 14 A4 14 10 L20 10",
            .corner => "M4 20 L4 13 A9 13 4 L20 4 M4 4 L4 7 M4 4 L7 4",
            .guide => "M3 21 L7 17 M10 14 L14 10 M17 7 L21 3",
            .size => "M4 5 L4 19 M20 5 L20 19 M4 12 L20 12 M8 9 L4 12 8 15 M16 9 L20 12 16 15",
            .together => "M4 20 L12 12 M12 12 L21 14 O12 12 3",
            .flat => "M4 12 L20 12 M4 9 L4 15 M20 9 L20 15",
            .upright => "M12 4 L12 20 M9 4 L15 4 M9 20 L15 20",
            .parallel => "M5 20 L12 4 M12 20 L19 4",
            .square => "M12 4 L12 20 M4 20 L20 20 M12 15 L17 15 17 20",
            .equal => "M5 9 L19 9 M5 15 L19 15",
            .tangent => "O11 14 6 M3 8 L21 8",
            .middle => "M3 18 L21 18 M12 7 L16 14 8 14 12 7",
            .symmetric => "M12 3 L12 21 O5 12 2.5 O19 12 2.5",
            .fixed => "M6 11 L18 11 18 20 6 20 6 11 M8 11 L8 8 A4 16 8 L16 11",
            .ruler => "M3 16 L16 3 21 8 8 21 3 16 M7 12 L9 14 M10 9 L13 12 M13 6 L15 8",
        };
    }
};

const Stroke = struct {
    const most = 192;
    var cover: [most * most]u8 = undefined;
    side: usize,
    half: f32,

    fn begin(size: f32, half: f32) Stroke {
        const side: usize = @min(most, @as(usize, @intFromFloat(@ceil(size))) + 5);
        @memset(cover[0 .. side * side], 0);
        return .{ .side = side, .half = half };
    }
    fn mark(t: *const Stroke, shape: anytype, lo: [2]f32, hi: [2]f32) void {
        const r = t.half + 1;
        const end: f32 = @floatFromInt(t.side);
        var a: [2]usize = undefined;
        var b: [2]usize = undefined;
        for (0..2) |i| {
            a[i] = @intFromFloat(std.math.clamp(@floor(lo[i] - r), 0, end));
            b[i] = @intFromFloat(std.math.clamp(@ceil(hi[i] + r), 0, end));
        }
        for (a[1]..@max(a[1], b[1])) |y| for (a[0]..@max(a[0], b[0])) |x| {
            const d = shape.far(.{ @as(f32, @floatFromInt(x)) + 0.5, @as(f32, @floatFromInt(y)) + 0.5 });
            const q = &cover[y * t.side + x];
            q.* = @max(q.*, @as(u8, @intFromFloat(255 * std.math.clamp(t.half + 0.5 - d, 0, 1))));
        };
    }
    fn line(t: *const Stroke, a: [2]f32, b: [2]f32) void {
        t.mark(Straight{ .a = a, .b = b }, .{ @min(a[0], b[0]), @min(a[1], b[1]) }, .{ @max(a[0], b[0]), @max(a[1], b[1]) });
    }
    fn circle(t: *const Stroke, o: [2]f32, r: f32) void {
        t.mark(Round{ .o = o, .r = r }, .{ o[0] - r, o[1] - r }, .{ o[0] + r, o[1] + r });
    }
    fn arc(t: *const Stroke, a: [2]f32, b: [2]f32, radius: f32) void {
        const r = @abs(radius);
        const dx = b[0] - a[0];
        const dy = b[1] - a[1];
        const long = @sqrt(dx * dx + dy * dy);
        const h = std.math.copysign(@sqrt(@max(0, r * r - long * long / 4)), radius) / long;
        const o = [2]f32{ (a[0] + b[0]) / 2 - dy * h, (a[1] + b[1]) / 2 + dx * h };
        const from = std.math.atan2(a[1] - o[1], a[0] - o[0]);
        var turn = @mod(std.math.atan2(b[1] - o[1], b[0] - o[0]) - from, std.math.tau);
        if (radius < 0) turn -= std.math.tau;
        const n: usize = @intFromFloat(@ceil(@abs(turn) * 4 * @sqrt(r)));
        var last = a;
        for (1..n + 1) |i| {
            const w = from + turn * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n));
            const p = [2]f32{ o[0] + r * @cos(w), o[1] + r * @sin(w) };
            t.line(last, p);
            last = p;
        }
    }
    fn draw(t: *const Stroke, c: *Canvas, x: i32, y: i32, color: u32) void {
        for (0..t.side) |v| for (0..t.side) |h| {
            const px = x + @as(i32, @intCast(h));
            const py = y + @as(i32, @intCast(v));
            const k = cover[v * t.side + h];
            if (k == 0 or px < 0 or py < 0 or px >= c.w or py >= c.h) continue;
            const q = &c.row(@intCast(py))[@intCast(px)];
            q.* = mix(q.*, color, @as(f32, @floatFromInt(k)) / 255);
        };
    }
};
const Straight = struct {
    a: [2]f32,
    b: [2]f32,
    fn far(q: Straight, p: [2]f32) f32 {
        const dx = q.b[0] - q.a[0];
        const dy = q.b[1] - q.a[1];
        const t = std.math.clamp(((p[0] - q.a[0]) * dx + (p[1] - q.a[1]) * dy) / @max(dx * dx + dy * dy, 1e-9), 0, 1);
        return std.math.hypot(p[0] - q.a[0] - dx * t, p[1] - q.a[1] - dy * t);
    }
};
const Round = struct {
    o: [2]f32,
    r: f32,
    fn far(q: Round, p: [2]f32) f32 {
        return @abs(std.math.hypot(p[0] - q.o[0], p[1] - q.o[1]) - q.r);
    }
};

const picture = blk: {
    const ico = @embedFile("icon");
    const side = 128;
    for (0..std.mem.readInt(u16, ico[4..6], .little)) |i| {
        const e = ico[6 + 16 * i ..][0..16];
        if (e[0] == side) break :blk ico[std.mem.readInt(u32, e[12..16], .little) + 40 ..][0 .. side * side * 4];
    }
    unreachable;
};
pub fn appIcon(c: *Canvas, x: f32, y: f32, size: f32) void {
    const n: usize = @intFromFloat(@round(size));
    const step = 128 / @as(f32, @floatFromInt(n));
    const left: usize = @intFromFloat(@max(0, @round(x)));
    const top: usize = @intFromFloat(@max(0, @round(y)));
    if (left + n > c.w or top + n > c.h) return;
    for (0..n) |v| for (c.row(top + v)[left..][0..n], 0..) |*q, h| {
        var sum: @Vector(4, f32) = @splat(0);
        for (0..4) |j| for (0..4) |i| {
            const sx: usize = @intFromFloat((@as(f32, @floatFromInt(h)) + (@as(f32, @floatFromInt(i)) + 0.5) / 4) * step);
            const sy: usize = @intFromFloat((@as(f32, @floatFromInt(v)) + (@as(f32, @floatFromInt(j)) + 0.5) / 4) * step);
            const p = picture[((127 - sy) * 128 + sx) * 4 ..][0..4];
            const a: f32 = @floatFromInt(p[3]);
            sum += @Vector(4, f32){ @as(f32, @floatFromInt(p[0])) * a, @as(f32, @floatFromInt(p[1])) * a, @as(f32, @floatFromInt(p[2])) * a, a };
        };
        if (sum[3] == 0) continue;
        const k: @Vector(3, u32) = .{ @intFromFloat(sum[0] / sum[3]), @intFromFloat(sum[1] / sum[3]), @intFromFloat(sum[2] / sum[3]) };
        q.* = mix(q.*, k[2] << 16 | k[1] << 8 | k[0], sum[3] / (16 * 255));
    };
}

pub fn icon(c: *Canvas, which: Icon, x: f32, y: f32, size: f32, color: u32) void {
    const u = size / 24;
    const t = Stroke.begin(size, @max(0.6, u * 0.8));
    const left = @floor(x) - 2;
    const top = @floor(y) - 2;
    var it = std.mem.tokenizeScalar(u8, which.path(), ' ');
    var pen = [2]f32{ 0, 0 };
    while (it.next()) |word| {
        const kind = word[0];
        const first = number(if (std.ascii.isAlphabetic(kind)) word[1..] else word);
        const radius = if (kind == 'A') first * u else 0;
        const to = [2]f32{ x - left + (if (kind == 'A') number(it.next().?) else first) * u, y - top + number(it.next().?) * u };
        switch (kind) {
            'M' => {},
            'O' => {
                t.circle(to, number(it.next().?) * u);
                continue;
            },
            'A' => t.arc(pen, to, radius),
            else => t.line(pen, to),
        }
        pen = to;
    }
    t.draw(c, @intFromFloat(left), @intFromFloat(top), color);
}
fn number(t: []const u8) f32 {
    return std.fmt.parseFloat(f32, t) catch unreachable;
}
pub fn ring(c: *Canvas, x: f32, y: f32, r: f32, half: f32, color: u32, alpha: f32) void {
    const out = r + half + 1;
    const b = c.box(x - out, y - out, x + out, y + out) orelse return;
    const q: Round = .{ .o = .{ x, y }, .r = r };
    for (b.y0..b.y1) |v| {
        const line = c.row(v);
        for (b.x0..b.x1) |h| {
            const k = std.math.clamp(half + 0.5 - q.far(.{ @as(f32, @floatFromInt(h)) + 0.5, @as(f32, @floatFromInt(v)) + 0.5 }), 0, 1);
            if (k > 0) line[h] = mix(line[h], color, k * alpha);
        }
    }
}

pub fn spinner(c: *Canvas, x: f32, y: f32, r: f32, now: u64) void {
    const n = 40;
    const turn = @as(f32, @floatFromInt(now % 1000)) / 1000 * std.math.tau;
    var last: ?[2]f32 = null;
    for (0..n + 1) |i| {
        const t = @as(f32, @floatFromInt(i)) / n;
        const w = turn + t * std.math.tau * 0.85;
        const p = [2]f32{ x + r * @cos(w), y + r * @sin(w) };
        if (last) |q| c.line(q[0], q[1], p[0], p[1], r * 0.13, theme.accent, t);
        last = p;
    }
}
pub fn progress(c: *Canvas, r: Rect, done: ?f32, now: u64) void {
    c.round(r, r.h / 2, theme.field, 1);
    const swing = 0.5 - 0.5 * @cos(@as(f32, @floatFromInt(now % 2400)) / 2400 * std.math.tau);
    const long = if (done) |d| @max(r.h, r.w * d) else r.w * 0.28;
    const x = if (done == null) r.x + (r.w - long) * swing else r.x;
    c.round(.{ .x = x, .y = r.y, .w = long, .h = r.h }, r.h / 2, theme.accent, 1);
}

pub const Key = struct {
    pub const esc = 1;
    pub const back = 14;
    pub const tab = 15;
    pub const enter = 28;
    pub const pad_enter = 156;
    pub const f1 = 59;
    pub const home = 199;
    pub const up = 200;
    pub const down = 208;
    pub const left = 203;
    pub const right = 205;
    pub const end = 207;
    pub const delete = 211;
};

pub const Input = struct {
    x: f32 = 0,
    y: f32 = 0,
    left: bool = false,
    right: bool = false,
    middle: bool = false,
    pressed: bool = false,
    released: bool = false,
    double: bool = false,
    wheel: f32 = 0,
    pan: [2]f32 = .{ 0, 0 },
    pinch: f32 = 1,
    shift: bool = false,
    space: bool = false,
    ctrl: bool = false,
    keys: []const bz.system.Press = &.{},
    typed: []const u21 = &.{},
    down: ?*const [256]bool = null,

    pub fn key(in: *const Input, code: u8) bool {
        for (in.keys) |p| if (p.code == code) return true;
        return false;
    }
    pub fn acts(in: *const Input) bool {
        return in.left or in.right or in.middle or in.released or in.wheel != 0 or in.pinch != 1 or in.pan[0] != 0 or in.pan[1] != 0 or in.keys.len > 0 or in.typed.len > 0;
    }
};

pub const Text = struct {
    b: [512]u8 = undefined,
    n: usize = 0,

    pub fn get(t: *const Text) []const u8 {
        return t.b[0..t.n];
    }
    pub fn set(t: *Text, s: []const u8) void {
        t.n = @min(s.len, t.b.len);
        @memcpy(t.b[0..t.n], s[0..t.n]);
    }
    pub fn insert(t: *Text, at: usize, s: []const u8) usize {
        if (t.n + s.len > t.b.len) return at;
        std.mem.copyBackwards(u8, t.b[at + s.len .. t.n + s.len], t.b[at..t.n]);
        @memcpy(t.b[at..][0..s.len], s);
        t.n += s.len;
        return at + s.len;
    }
    fn before(t: *const Text, at: usize) usize {
        var i = at;
        while (i > 0) {
            i -= 1;
            if (t.b[i] & 0xC0 != 0x80) break;
        }
        return i;
    }
    fn after(t: *const Text, at: usize) usize {
        var i = at;
        while (i < t.n) {
            i += 1;
            if (i == t.n or t.b[i] & 0xC0 != 0x80) break;
        }
        return i;
    }
    fn remove(t: *Text, from: usize, to: usize) void {
        std.mem.copyForwards(u8, t.b[from .. t.n - (to - from)], t.b[to..t.n]);
        t.n -= to - from;
    }
};

pub const Link = struct { id: u32, text: Text };
pub const Ui = struct {
    sizes: []const m.Size = &.{},
    links: [16]Link = undefined,
    linked: usize = 0,
    lit: bool = false,
    c: Canvas,
    s: f32 = 1,
    in: Input = .{},
    focus: u32 = 0,
    edit: Text = .{},
    caret: usize = 0,
    all: bool = false,
    tab: enum { no, next, back } = .no,
    last: u32 = 0,
    want: u32 = 0,
    grip: u32 = 0,
    pull: f32 = 0,
    nudged: bool = false,
    had: u32 = 0,
    revert: u32 = 0,
    before: Text = .{},
    hid: usize = 0,
    mute: ?struct { code: u8, char: u21 } = null,
    blocked: bool = false,

    pub fn begin(u: *Ui) void {
        if (u.c.log) |l| l.clearRetainingCapacity();
        u.last = 0;
        u.tab = .no;
        u.nudged = false;
        u.revert = 0;
        u.hush();
        for (u.in.keys) |p| if (p.code == Key.tab and u.focus != 0) {
            u.tab = if (p.shift) .back else .next;
        };
        u.had = u.focus;
        if (u.in.pressed) u.focus = 0;
        if (!u.in.left) u.grip = 0;
    }
    pub fn spend(u: *Ui, code: u8) void {
        const char = if (u.in.typed.len > 0) u.in.typed[u.in.typed.len - 1] else return;
        if (char < 65) return;
        u.mute = .{ .code = code, .char = char };
        u.in.typed = &.{};
    }
    fn hush(u: *Ui) void {
        const q = u.mute orelse return;
        if (u.in.down == null or !u.in.down.?[q.code]) {
            u.mute = null;
        } else while (u.in.typed.len > 0 and u.in.typed[0] == q.char) u.in.typed = u.in.typed[1..];
    }
    pub fn renew(u: *Ui) void {
        if (u.focus != 0 and u.all) u.want = u.focus;
    }
    pub fn typing(u: *const Ui) bool {
        return u.focus != 0;
    }
    pub fn over(u: *const Ui, r: Rect) bool {
        return !u.blocked and r.has(u.in.x, u.in.y);
    }
    pub fn clicked(u: *const Ui, r: Rect) bool {
        return u.in.pressed and u.over(r);
    }

    pub const Look = enum { plain, main, danger, chosen, off };
    pub fn button(u: *Ui, r: Rect, label: []const u8, look: Look) bool {
        const hot = u.over(r) and look != .off;
        const base: u32 = switch (look) {
            .plain, .off => theme.raised,
            .main, .chosen => theme.accent,
            .danger => theme.red,
        };
        u.c.round(r, 5 * u.s, if (hot) mix(base, 0xFFFFFF, 0.12) else base, if (look == .off) 0.5 else 1);
        u.c.centered(r, 15 * u.s, label, if (look == .off) theme.dim else theme.text);
        return hot and u.in.pressed;
    }
    pub fn tool(u: *Ui, r: Rect, which: Icon, label: []const u8, on: bool, usable: bool) bool {
        const hot = u.over(r) and usable;
        if (on) u.c.round(r, 6 * u.s, theme.accent, 0.35) else if (hot) u.c.round(r, 6 * u.s, theme.raised, 1);
        const color: u32 = if (usable) theme.text else mix(theme.bar, theme.dim, 0.45);
        const size = 24 * u.s;
        icon(&u.c, which, r.x + (r.w - size) / 2, r.y + 7 * u.s, size, color);
        u.c.centered(.{ .x = r.x, .y = r.y + 34 * u.s, .w = r.w, .h = 16 * u.s }, 13 * u.s, label, if (usable) theme.dim else color);
        return hot and u.in.pressed;
    }
    pub fn check(u: *Ui, r: Rect, label: []const u8, on: *bool) bool {
        const side = 18 * u.s;
        const box: Rect = .{ .x = r.x, .y = r.y + (r.h - side) / 2, .w = side, .h = side };
        u.c.round(box, 4 * u.s, if (on.*) theme.accent else theme.field, 1);
        if (on.*) icon(&u.c, .done, box.x + 2 * u.s, box.y + 2 * u.s, side - 4 * u.s, theme.text);
        u.c.textIn(.{ .x = r.x + side + 8 * u.s, .y = r.y, .w = r.w - side - 8 * u.s, .h = r.h }, 15 * u.s, label, theme.text);
        if (!u.clicked(r)) return false;
        on.* = !on.*;
        return true;
    }
    pub fn slider(u: *Ui, id: u32, r: Rect, v: *f32, colors: []const u32) bool {
        const track: Rect = .{ .x = r.x + 8 * u.s, .y = r.y + r.h / 2 - 5 * u.s, .w = r.w - 16 * u.s, .h = 10 * u.s };
        const w = track.w / @as(f32, @floatFromInt(colors.len));
        for (colors, 0..) |c, i| u.c.fill(.{ .x = track.x + w * @as(f32, @floatFromInt(i)), .y = track.y, .w = w + 1, .h = track.h }, c);
        if (u.clicked(r)) u.grip = id;
        const was = v.*;
        if (u.grip == id) v.* = std.math.clamp((u.in.x - track.x) / track.w, 0, 1);
        const x = track.x + track.w * v.*;
        u.c.dot(x, r.y + r.h / 2, 9 * u.s, 0x15181C);
        u.c.dot(x, r.y + r.h / 2, 7.5 * u.s, 0xFFFFFF);
        return v.* != was;
    }
    pub fn scrollbar(u: *Ui, id: u32, r: Rect, at: *f32, all: f32, page: f32) bool {
        if (all <= page) return false;
        const long = @min(r.h, @max(28 * u.s, r.h * page / all));
        const way = @max(1e-3, r.h - long);
        const most = all - page;
        const top = r.y + way * std.math.clamp(at.* / most, 0, 1);
        if (u.clicked(r)) {
            u.grip = id;
            u.pull = if (u.in.y >= top and u.in.y <= top + long) u.in.y - top else long / 2;
        }
        const held = u.grip == id;
        if (held) at.* = std.math.clamp((u.in.y - u.pull - r.y) / way, 0, 1) * most;
        const hot = held or u.over(r);
        const w = @as(f32, if (hot) 7 else 5) * u.s;
        u.c.round(.{ .x = r.x + r.w - w - u.s, .y = r.y + way * std.math.clamp(at.* / most, 0, 1), .w = w, .h = long }, w / 2, theme.dim, if (hot) 1 else 0.55);
        return hot;
    }
    pub fn choice(u: *Ui, r: Rect, labels: []const []const u8, at: *usize) bool {
        u.c.round(r, 5 * u.s, theme.field, 1);
        const w = r.w / @as(f32, @floatFromInt(labels.len));
        var changed = false;
        for (labels, 0..) |l, i| {
            const q: Rect = .{ .x = r.x + w * @as(f32, @floatFromInt(i)), .y = r.y, .w = w, .h = r.h };
            if (i == at.*) u.c.round(q.inset(2 * u.s), 4 * u.s, theme.accent, 1) else if (u.over(q)) u.c.round(q.inset(2 * u.s), 4 * u.s, theme.raised, 1);
            u.c.centered(q, 14 * u.s, l, theme.text);
            if (u.clicked(q) and i != at.*) {
                at.* = i;
                changed = true;
            }
        }
        return changed;
    }

    pub fn number(u: *Ui, id: u32, r: Rect, v: *f64, unit: []const u8) bool {
        var b: [64]u8 = undefined;
        const how = if (u.linkOf(id)) |t| (if (u.gives(t, v.*)) t else null) else null;
        u.lit = how != null;
        defer u.lit = false;
        const changed = u.input(id, r, m.show(&b, v.*), how, unit);
        const got = m.evaluate(u.edit.get(), u.sizes);
        if (!changed) {
            if (u.focus == id and got == null) u.outline(r, theme.red);
            return false;
        }
        const x = got orelse return false;
        u.link(id, if (x.named) u.edit.get() else "");
        const n = x.v;
        if (n == v.*) return false;
        v.* = n;
        return true;
    }
    pub fn gives(u: *const Ui, text: []const u8, v: f64) bool {
        const x = m.evaluate(text, u.sizes) orelse return false;
        return @abs(x.v - v) < 1e-9 * @max(1, @abs(v));
    }
    pub fn linkOf(u: *const Ui, id: u32) ?[]const u8 {
        for (u.links[0..u.linked]) |*l| if (l.id == id) return l.text.get();
        return null;
    }
    pub fn link(u: *Ui, id: u32, text: []const u8) void {
        for (u.links[0..u.linked]) |*l| if (l.id == id) {
            u.linked -= 1;
            l.* = u.links[u.linked];
            break;
        };
        if (text.len == 0 or u.linked == u.links.len) return;
        u.links[u.linked].id = id;
        u.links[u.linked].text.set(text);
        u.linked += 1;
    }
    pub fn textField(u: *Ui, id: u32, r: Rect, t: *Text) bool {
        const fresh = u.clicked(r) and u.had != id and !u.in.double;
        if (fresh) {
            u.focusOn(id, t.get());
            u.had = id;
        }
        if (!u.input(id, r, t.get(), null, "")) return false;
        t.* = u.edit;
        return true;
    }
    pub fn focusOn(u: *Ui, id: u32, now: []const u8) void {
        u.focus = id;
        u.edit.set(now);
        u.before.set(now);
        u.caret = u.edit.n;
        u.all = true;
    }
    fn outline(u: *Ui, r: Rect, color: u32) void {
        const h = @max(0.6, 0.7 * u.s);
        u.c.line(r.x, r.y, r.x + r.w, r.y, h, color, 1);
        u.c.line(r.x, r.y + r.h, r.x + r.w, r.y + r.h, h, color, 1);
        u.c.line(r.x, r.y, r.x, r.y + r.h, h, color, 1);
        u.c.line(r.x + r.w, r.y, r.x + r.w, r.y + r.h, h, color, 1);
    }
    fn input(u: *Ui, id: u32, r: Rect, shows: []const u8, how: ?[]const u8, unit: []const u8) bool {
        const now = how orelse shows;
        if (u.clicked(r)) {
            if (u.had != id or u.in.double) u.focusOn(id, now) else {
                u.focus = id;
                u.caret = u.pointed(r.x + 8 * u.s, if (u.all) 0 else u.hid);
                u.all = false;
            }
        }
        if (u.tab == .next and u.last == u.focus and u.last != 0) {
            u.focusOn(id, now);
            u.tab = .no;
        } else if (u.tab == .back and u.focus == id and u.last != 0) {
            u.focus = 0;
            u.want = u.last;
            u.tab = .no;
        } else if (u.want == id) {
            u.focusOn(id, now);
            u.want = 0;
        }
        u.last = id;
        const mine = u.focus == id;
        const back = u.revert == id;
        if (back) {
            u.revert = 0;
            u.edit = u.before;
        }
        const changed = back or mine and u.typeInto();
        u.c.round(r, 4 * u.s, theme.field, 1);
        if (mine) u.outline(r, theme.accent);
        const size = 15 * u.s;
        const inside: Rect = .{ .x = r.x + 8 * u.s, .y = r.y, .w = r.w - 16 * u.s, .h = r.h };
        var shown = if (mine) u.edit.get() else shows;
        var hid: usize = 0;
        if (mine and !u.all) while (hid < u.caret and u.c.width(size, shown[hid..@min(u.caret, shown.len)]) > inside.w) {
            hid = u.edit.after(hid);
        };
        if (mine) u.hid = hid;
        shown = shown[@min(hid, shown.len)..];
        if (mine and u.all and shown.len > 0) u.c.round(.{ .x = inside.x - 2 * u.s, .y = r.y + 4 * u.s, .w = @min(inside.w, u.c.width(size, shown)) + 4 * u.s, .h = r.h - 8 * u.s }, 2 * u.s, theme.accent, 0.5);
        u.c.textIn(inside, size, shown, if (u.lit) theme.accent else theme.text);
        if (mine and !u.all) {
            const x = inside.x + u.c.width(size, shown[0..@min(u.caret - @min(hid, u.caret), shown.len)]);
            u.c.line(x, r.y + 5 * u.s, x, r.y + r.h - 5 * u.s, 0.6 * u.s, theme.text, 1);
        }
        if (unit.len > 0) u.c.text(r.x + r.w - u.c.width(13 * u.s, unit) - 8 * u.s, r.y + (r.h - 13 * u.s) / 2, 13 * u.s, unit, theme.dim);
        return changed;
    }
    fn pointed(u: *Ui, left: f32, hid: usize) usize {
        const t = &u.edit;
        const size = 15 * u.s;
        var at = @min(hid, t.n);
        const from = at;
        while (at < t.n) {
            const next = t.after(at);
            const middle = (u.c.width(size, t.b[from..at]) + u.c.width(size, t.b[from..next])) / 2;
            if (u.in.x < left + middle) break;
            at = next;
        }
        return at;
    }
    fn typeInto(u: *Ui) bool {
        const t = &u.edit;
        var changed = false;
        u.caret = @min(u.caret, t.n);
        for (u.in.keys) |p| {
            if (u.nudged and (p.code == Key.left or p.code == Key.right)) continue;
            if (p.ctrl and p.code == 30) {
                u.all = true;
                continue;
            }
            switch (p.code) {
                Key.back, Key.delete => {
                    if (u.all) {
                        t.n = 0;
                        u.caret = 0;
                    } else if (p.code == Key.back and u.caret > 0) {
                        const from = t.before(u.caret);
                        t.remove(from, u.caret);
                        u.caret = from;
                    } else if (p.code == Key.delete and u.caret < t.n) {
                        t.remove(u.caret, t.after(u.caret));
                    } else continue;
                    changed = true;
                },
                Key.left => u.caret = if (u.all) 0 else t.before(u.caret),
                Key.right => u.caret = if (u.all) t.n else t.after(u.caret),
                Key.home => u.caret = 0,
                Key.end => u.caret = t.n,
                else => continue,
            }
            u.all = false;
        }
        if (u.in.ctrl) return changed;
        for (u.in.typed) |ch| {
            if (ch < 32 or ch == 127) continue;
            if (u.all) {
                t.n = 0;
                u.caret = 0;
                u.all = false;
            }
            var b: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(ch, &b) catch continue;
            u.caret = t.insert(u.caret, b[0..n]);
            changed = true;
        }
        return changed;
    }
};

test "a shortcut's letter stays out of the field, also while held" {
    var held: [256]bool = @splat(false);
    var u: Ui = undefined;
    u.mute = null;
    u.in = .{ .typed = &.{'e'}, .down = &held };
    held[18] = true;
    u.spend(18);
    try std.testing.expectEqual(0, u.in.typed.len);
    u.in.typed = &.{ 'e', 'e', '5' };
    u.hush();
    try std.testing.expectEqualSlices(u21, &.{'5'}, u.in.typed);
    held[18] = false;
    u.in.typed = &.{'e'};
    u.hush();
    try std.testing.expectEqual(1, u.in.typed.len);
}
