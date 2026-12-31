const std = @import("std");
const m = @import("math.zig");
const k = @import("kernel.zig");
const V3 = m.V3;

pub const Run = *const fn (count: usize, job: *const fn (*anyopaque, usize) void, arg: *anyopaque) void;

pub const Camera = struct {
    target: V3 = .{ 0, 0, 0 },
    yaw: f64 = std.math.degreesToRadians(45.0),
    pitch: f64 = std.math.degreesToRadians(35.264),
    scale: f64 = 5,
    cx: f64 = 0,
    cy: f64 = 0,
    roll: f64 = 0,
    way: m.Place = .{},

    pub fn right(c: Camera) V3 {
        const x = V3{ @cos(c.yaw), @sin(c.yaw), 0 };
        const y = V3{ -@sin(c.yaw) * @sin(c.pitch), @cos(c.yaw) * @sin(c.pitch), @cos(c.pitch) };
        return c.way.back(m.scale(x, @cos(c.roll)) + m.scale(y, @sin(c.roll)));
    }
    pub fn back(c: Camera) V3 {
        return c.way.back(.{ @sin(c.yaw) * @cos(c.pitch), -@cos(c.yaw) * @cos(c.pitch), @sin(c.pitch) });
    }
    pub fn stand(c: Camera, way: m.Place) Camera {
        var o = c;
        o.way = way;
        return o.aimed(c.right(), c.back());
    }
    pub fn aimed(c: Camera, x: V3, b: V3) Camera {
        var o = c;
        const r = c.way.turn(x);
        const n = c.way.turn(b);
        const flat = std.math.hypot(n[0], n[1]);
        o.pitch = std.math.atan2(n[2], flat);
        o.yaw = if (flat > 1e-6) std.math.atan2(n[0], -n[1]) else std.math.atan2(r[1], r[0]);
        o.roll = 0;
        const level = c.way.turn(o.right());
        o.roll = std.math.atan2(m.dot(r, m.cross(n, level)), m.dot(r, level));
        if (@abs(o.roll) < 1e-9) o.roll = 0;
        return o;
    }
    pub fn rotated(c: Camera, axis: V3, angle: f64) Camera {
        const p = m.Place.turning(.{ 0, 0, 0 }, axis, angle);
        return c.aimed(p.turn(c.right()), p.turn(c.back()));
    }
    pub fn between(c: Camera, d: Camera, part: f64) Camera {
        var o = c;
        o.target = c.target + m.scale(d.target - c.target, part);
        o.scale = c.scale * std.math.pow(f64, d.scale / c.scale, part);
        const p = m.quaternion(.{ c.right(), c.up(), c.back() });
        const q = m.quaternion(.{ d.right(), d.up(), d.back() });
        const all = m.basis(m.slerp(p, q, part));
        return o.aimed(all[0], all[2]);
    }
    pub fn seenFrom(c: Camera, side: V3) Camera {
        const n = m.unit(side);
        const b = c.way.turn(c.back());
        const by = m.dot(b, n);
        const axis = m.cross(b, n);
        const now = c.way.turn(c.up());
        const up_ = if (m.len(axis) < 1e-6 or by < -0.999) now else m.Place.turning(.{ 0, 0, 0 }, axis, std.math.atan2(m.len(axis), by)).turn(now);
        const straight = @reduce(.Max, @abs(n)) > 0.99;
        var best: V3 = up_;
        var most: f64 = -2;
        for (0..27) |i| {
            const v = V3{ @floatFromInt(i % 3), @floatFromInt(i / 3 % 3), @floatFromInt(i / 9) } - @as(V3, @splat(1));
            const long = m.len(v);
            if (long < 0.5 or long > @as(f64, if (straight) 1.1 else 1.5) or @abs(m.dot(v, n)) > 1e-6) continue;
            const q = m.scale(v, 1 / long);
            const fit_ = m.dot(q, up_) + q[2] * 2e-3 + q[1] * std.math.sign(n[2]) * 1e-3;
            if (fit_ > most) {
                most = fit_;
                best = q;
            }
        }
        return c.aimed(c.way.back(m.cross(best, n)), c.way.back(n));
    }
    pub fn enter(c: Camera, from: m.Place, to: m.Place) Camera {
        var o = c;
        o.target = to.inverse().at(from.at(c.target));
        o.way = turned(to.then(turned(from).inverse()).then(turned(c.way)));
        return o;
    }
    fn turned(p: m.Place) m.Place {
        return p.then(m.Place.moving(-p.shift()));
    }
    pub fn up(c: Camera) V3 {
        return m.cross(c.back(), c.right());
    }
    pub fn project(c: Camera, p: V3) V3 {
        const d = p - c.target;
        return .{ c.cx + m.dot(d, c.right()) * c.scale, c.cy - m.dot(d, c.up()) * c.scale, -m.dot(d, c.back()) * c.scale };
    }
    pub fn unproject(c: Camera, s: V3) V3 {
        return c.target + m.scale(c.right(), (s[0] - c.cx) / c.scale) - m.scale(c.up(), (s[1] - c.cy) / c.scale) - m.scale(c.back(), s[2] / c.scale);
    }
    pub fn onPlane(c: Camera, x: f64, y: f64, f: m.Frame) ?m.V2 {
        const p = c.unproject(.{ x, y, 0 });
        const d = c.back();
        const slope = m.dot(d, f.n);
        if (@abs(slope) < 0.02) return null;
        return f.of(p - m.scale(d, f.height(p) / slope));
    }
    pub fn facing(c: Camera, f: m.Frame) Camera {
        return c.aimed(f.x, f.n);
    }
    pub fn fit(c: Camera, lo: V3, hi: V3, w: f64, h: f64) Camera {
        var o = c;
        o.target = m.scale(lo + hi, 0.5);
        const half = m.scale(hi - lo, 0.5);
        var x: f64 = 1e-3;
        var y: f64 = 1e-3;
        for (0..3) |i| {
            x += @abs(c.right()[i]) * half[i];
            y += @abs(c.up()[i]) * half[i];
        }
        o.scale = @min(w / x, h / y) * 0.5 * 0.86;
        return o;
    }
};

pub const Line = struct { a: V3, b: V3, color: u32, half: f32, alpha: f32 = 1, bias: f32 = 2.5 };

pub const Mark = enum(u8) { none, hot, chosen, goal };
pub const Coat = struct { color: u32, look: i32 };
pub const Scene = struct {
    cam: Camera,
    mesh: ?*const k.Mesh = null,
    around: ?*const k.Mesh = null,
    tool: ?*const k.Mesh = null,
    tool_color: u32 = 0,
    marks: []const Mark = &.{},
    fresh: u32 = 0,
    coat: ?Coat = null,
    cut: ?m.Frame = null,
    lines: []const Line = &.{},
    edge_half: f32 = 0.7,
    top: u32,
    bottom: u32,
    body: u32,
    hot_color: u32,
    chosen_color: u32,
    goal_color: u32,
    edge_color: u32,
    wire: bool = false,
    around_wire: bool = false,
    wire_color: u32 = 0,
};

const capped: Paint = .{ .base = .{ 214, 128, 74 }, .shine = .{ 0, 0, 0 }, .flat = true };
const Vertex = struct { x: f32, y: f32, z: f32, lum: f32, spec: f32 };
const Segment = struct { x0: f32, y0: f32, z0: f32, x1: f32, y1: f32, z1: f32, color: u32, half: f32, alpha: f32, bias: f32, cut: bool = false };
const Paint = struct { base: [3]f32, shine: [3]f32, flat: bool = false };
const Point = struct { x: f32, y: f32, z: f32 };
const Piece = struct { part: *const k.Part, verts: usize, points: usize, edges: []const k.Edge, ways: [3]V3, target: V3 };
const Job = union(enum) {
    verts: struct { piece: *const Piece, from: usize, to: usize },
    points: struct { piece: *const Piece, from: usize, to: usize },
};
const Block = struct { piece: *const Piece, from: usize, to: usize, edges: bool, base: usize = 0, kept: usize = 0, y0: f32 = 0, y1: f32 = 0 };
const band = 32;
const chunk = 4096;
pub const samples = 8;
const jitter = [samples][2]f32{ .{ 0, 0 }, .{ 0.375, -0.125 }, .{ -0.375, 0.125 }, .{ 0.125, 0.375 }, .{ -0.125, -0.375 }, .{ 0.25, 0.25 }, .{ -0.25, -0.25 }, .{ 0.4375, 0.4375 } };

pub const View = struct {
    a: std.mem.Allocator,
    run: Run,
    w: usize = 0,
    h: usize = 0,
    pixels: []u32 = &.{},
    depth: []f32 = &.{},
    ids: []u32 = &.{},
    seen: []f32 = &.{},
    sums: [][3]u16 = &.{},
    taken: u32 = 0,
    back: []u32 = &.{},
    back_depth: []f32 = &.{},
    back_sums: [][3]u16 = &.{},
    back_taken: u32 = 0,
    back_paints: std.ArrayListUnmanaged(Paint) = .empty,

    verts: std.ArrayListUnmanaged(Vertex) = .empty,
    points: std.ArrayListUnmanaged(Point) = .empty,
    pieces: std.ArrayListUnmanaged(Piece) = .empty,
    jobs: std.ArrayListUnmanaged(Job) = .empty,
    blocks: std.ArrayListUnmanaged(Block) = .empty,
    kept: std.ArrayListUnmanaged(u8) = .empty,
    body_blocks: usize = 0,
    segments: std.ArrayListUnmanaged(Segment) = .empty,
    paints: std.ArrayListUnmanaged(Paint) = .empty,
    ways: [3]V3 = undefined,
    scene: *const Scene = undefined,
    shift: [2]f32 = .{ 0, 0 },
    bare: bool = false,
    knife: ?[4]f32 = null,

    pub fn resize(v: *View, w: usize, h: usize) !void {
        if (v.w == w and v.h == h) return;
        const n = w * h;
        v.pixels = try v.a.realloc(v.pixels, n);
        v.depth = try v.a.realloc(v.depth, n);
        v.ids = try v.a.realloc(v.ids, n);
        v.seen = try v.a.realloc(v.seen, n);
        v.sums = try v.a.realloc(v.sums, n);
        v.back = try v.a.realloc(v.back, n);
        v.back_depth = try v.a.realloc(v.back_depth, n);
        v.back_sums = try v.a.realloc(v.back_sums, n);
        v.w = w;
        v.h = h;
        v.taken = 0;
        v.back_taken = 0;
    }
    pub fn deinit(v: *View) void {
        inline for (.{ v.pixels, v.depth, v.ids, v.seen, v.sums, v.back, v.back_depth, v.back_sums }) |b| v.a.free(b);
        inline for (.{ &v.verts, &v.points, &v.pieces, &v.jobs, &v.blocks, &v.kept, &v.segments, &v.paints, &v.back_paints }) |l| l.deinit(v.a);
    }

    pub fn restart(v: *View, around: bool) void {
        v.taken = 0;
        if (around) v.back_taken = 0;
    }
    pub fn finished(v: *const View) bool {
        return v.taken >= samples;
    }

    pub fn draw(v: *View, s: *const Scene) !void {
        if (v.finished() or v.w == 0 or v.h == 0) return;
        v.scene = s;
        if (s.around) |g| if (v.back_taken < samples) {
            if (v.back_taken == 0) try v.paintAll(g, &v.back_paints, false);
            v.bare = s.around_wire;
            try v.prepare(v.back_taken, g, null, v.bare or v.back_taken > 0);
            v.run((v.h + band - 1) / band, rowsBack, v);
            v.back_taken += 1;
        };
        if (s.mesh) |g| if (v.taken == 0) try v.paintAll(g, &v.paints, true);
        v.bare = s.wire;
        try v.prepare(v.taken, s.mesh, s.tool, true);
        for (s.lines) |l| try v.segment(s.cam.project(l.a), s.cam.project(l.b), l.color, l.half, l.alpha, l.bias);
        v.run((v.h + band - 1) / band, rows, v);
        v.taken += 1;
    }

    fn prepare(v: *View, sample: usize, mesh: ?*const k.Mesh, tool: ?*const k.Mesh, edges: bool) !void {
        const s = v.scene;
        v.shift = jitter[sample];
        v.ways = .{ s.cam.right(), s.cam.up(), s.cam.back() };
        v.knife = if (s.cut) |f| blk: {
            const x = m.dot(v.ways[0], f.n) / s.cam.scale;
            const y = -m.dot(v.ways[1], f.n) / s.cam.scale;
            const z = -m.dot(v.ways[2], f.n) / s.cam.scale;
            break :blk .{ @floatCast(f.height(s.cam.target) - x * (s.cam.cx + v.shift[0]) - y * (s.cam.cy + v.shift[1])), @floatCast(x), @floatCast(y), @floatCast(z) };
        } else null;
        inline for (.{ &v.pieces, &v.jobs, &v.blocks, &v.segments }) |l| l.clearRetainingCapacity();
        const count = (if (mesh) |g| g.part_count else 0) + (if (tool) |g| g.part_count else 0);
        try v.pieces.ensureTotalCapacity(v.a, count);
        var room: [3]usize = .{ 0, 0, 0 };
        if (mesh) |g| try v.gather(g, edges, v.bare, &room);
        v.body_blocks = v.blocks.items.len;
        if (tool) |g| try v.gather(g, false, false, &room);
        try v.verts.resize(v.a, room[0]);
        try v.points.resize(v.a, room[1]);
        try v.kept.resize(v.a, room[2]);
        v.run(v.jobs.items.len, transform, v);
        v.run(v.blocks.items.len, bound, v);
    }

    pub fn faceAt(v: *const View, x: i32, y: i32) ?usize {
        const i = v.index(x, y) orelse return null;
        return if (v.ids[i] == 0) null else v.ids[i] - 1;
    }
    pub fn depthAt(v: *const View, x: i32, y: i32) ?f64 {
        const i = v.index(x, y) orelse return null;
        return if (v.ids[i] == 0) null else v.seen[i];
    }
    pub fn front(v: *const View, x: i32, y: i32, z: f64) bool {
        const i = v.index(x, y) orelse return true;
        return z < v.seen[i] + 3;
    }
    fn index(v: *const View, x: i32, y: i32) ?usize {
        if (v.taken == 0 or x < 0 or y < 0 or x >= v.w or y >= v.h) return null;
        return @as(usize, @intCast(y)) * v.w + @as(usize, @intCast(x));
    }

    fn gather(v: *View, g: *const k.Mesh, edges: bool, bare: bool, room: *[3]usize) !void {
        const c = v.scene.cam;
        for (g.parts[0..g.part_count]) |*p| {
            if (p.triangles == 0) continue;
            const at: m.Place = .{ .m = p.at };
            const placed = p.placed != 0;
            const middle = c.project(if (placed) at.at(m.scale(@as(V3, p.lo) + @as(V3, p.hi), 0.5)) else m.scale(@as(V3, p.lo) + @as(V3, p.hi), 0.5));
            const half = m.scale(@as(V3, p.hi) - @as(V3, p.lo), 0.5 * c.scale);
            const ways: [3]V3 = if (placed) .{ at.back(v.ways[0]), at.back(v.ways[1]), at.back(v.ways[2]) } else v.ways;
            var x: f64 = 2;
            var y: f64 = 2;
            for (0..3) |i| {
                x += @abs(ways[0][i]) * half[i];
                y += @abs(ways[1][i]) * half[i];
            }
            if (middle[0] + x < 0 or middle[1] + y < 0 or middle[0] - x > @as(f64, @floatFromInt(v.w)) or middle[1] - y > @as(f64, @floatFromInt(v.h))) continue;
            v.pieces.appendAssumeCapacity(.{ .part = p, .verts = room[0], .points = room[1], .edges = g.edges[p.first_edge..][0..p.edges], .ways = ways, .target = if (placed) at.back(c.target - at.shift()) else c.target });
            const piece = &v.pieces.items[v.pieces.items.len - 1];
            var from: usize = 0;
            const solid_ = !bare or v.marked(g, p);
            if (solid_) while (from < p.vertices) : (from += chunk) try v.jobs.append(v.a, .{ .verts = .{ .piece = piece, .from = from, .to = @min(from + chunk, p.vertices) } });
            from = 0;
            if (solid_) while (from < p.triangles) : (from += 256) try v.blocks.append(v.a, .{ .piece = piece, .from = from, .to = @min(from + 256, p.triangles), .edges = false, .base = room[2] + from });
            if (solid_) {
                room[0] += p.vertices;
                room[2] += p.triangles;
            }
            if (!edges or p.edges == 0 or @max(x, y) < 5) continue;
            const last = k.spanOf(p, piece.edges[p.edges - 1], p.edges - 1);
            const points = last[0] + last[1];
            from = 0;
            while (from < points) : (from += chunk) try v.jobs.append(v.a, .{ .points = .{ .piece = piece, .from = from, .to = @min(from + chunk, points) } });
            from = 0;
            while (from < p.edges) : (from += 24) try v.blocks.append(v.a, .{ .piece = piece, .from = from, .to = @min(from + 24, p.edges), .edges = true });
            room[1] += points;
        }
    }
    fn marked(v: *const View, g: *const k.Mesh, p: *const k.Part) bool {
        const marks = v.scene.marks;
        if (v.scene.mesh != g) return false;
        const n = (@intFromPtr(p) - @intFromPtr(g.parts)) / @sizeOf(k.Part);
        const end = if (n + 1 < g.part_count) g.parts[n + 1].first_face else g.face_count;
        for (marks[@min(p.first_face, marks.len)..@min(end, marks.len)]) |x| if (x != .none) return true;
        return false;
    }
    fn paintAll(v: *View, g: *const k.Mesh, to: *std.ArrayListUnmanaged(Paint), own_marks: bool) !void {
        const s = v.scene;
        try to.resize(v.a, g.face_count);
        const coat = if (own_marks) s.coat else null;
        const marks = if (own_marks) s.marks else &.{};
        const fresh = if (own_marks) s.fresh else 0;
        for (to.items, g.faces[0..g.face_count], 0..) |*o, f, i| {
            const look = if (coat) |c| c.look | k.c.CZ_COLORED else f.look;
            const own = if (look & k.c.CZ_COLORED == 0) s.body else if (coat) |c| c.color else f.color;
            const color = switch (if (i < marks.len) marks[i] else .none) {
                .goal => s.goal_color,
                .chosen => s.chosen_color,
                .hot => mix(own, s.hot_color, 0.8),
                .none => if (fresh != 0 and f.name >> 16 == fresh) mix(own, s.hot_color, 0.45) else own,
            };
            const shine: f32 = switch (look & 3) {
                k.c.CZ_MATTE => 5,
                k.c.CZ_SATIN => 34,
                k.c.CZ_GLOSSY => 62,
                else => 24,
            };
            const metal = look & k.c.CZ_METAL != 0;
            o.flat = false;
            for (0..3) |n| {
                const x: f32 = @floatFromInt(color >> @intCast(16 - 8 * n) & 255);
                o.base[n] = 14 + x * (if (metal) @as(f32, 0.86) else 0.945);
                o.shine[n] = if (metal) shine * (0.5 + x / 255) else shine;
            }
        }
    }
    fn transform(arg: *anyopaque, job: usize) void {
        const v: *View = @ptrCast(@alignCast(arg));
        const c = v.scene.cam;
        const piece = switch (v.jobs.items[job]) {
            inline else => |t| t.piece,
        };
        const right = piece.ways[0];
        const up = piece.ways[1];
        const back = piece.ways[2];
        const target = piece.target;
        const key = comptime m.unit(.{ -0.35, 0.6, 0.72 });
        const fill = comptime m.unit(.{ 0.75, -0.15, 0.6 });
        const shine = comptime m.unit(m.unit(.{ -0.35, 0.6, 0.72 }) + V3{ 0, 0, 1 });
        switch (v.jobs.items[job]) {
            .verts => |t| {
                const part = t.piece.part;
                for (v.verts.items[t.piece.verts + t.from .. t.piece.verts + t.to], t.from..) |*o, i| {
                    const d = V3{ part.points[i * 3], part.points[i * 3 + 1], part.points[i * 3 + 2] } - target;
                    const n: V3 = .{ part.normals[i * 3], part.normals[i * 3 + 1], part.normals[i * 3 + 2] };
                    var q: V3 = .{ m.dot(n, right), m.dot(n, up), m.dot(n, back) };
                    if (q[2] < 0) q = -q;
                    const gleam = @max(0, m.dot(q, shine));
                    const g8 = gleam * gleam * gleam * gleam * gleam * gleam * gleam * gleam;
                    o.* = .{
                        .x = @floatCast(c.cx + m.dot(d, right) * c.scale + v.shift[0]),
                        .y = @floatCast(c.cy - m.dot(d, up) * c.scale + v.shift[1]),
                        .z = @floatCast(-m.dot(d, back) * c.scale),
                        .lum = @floatCast(0.5 + 0.42 * @max(0, m.dot(q, key)) + 0.26 * @max(0, m.dot(q, fill))),
                        .spec = @floatCast(g8 * g8),
                    };
                }
            },
            .points => |t| for (v.points.items[t.piece.points + t.from .. t.piece.points + t.to], t.from..) |*o, i| {
                const l = t.piece.part.lines;
                const d = V3{ l[i * 3], l[i * 3 + 1], l[i * 3 + 2] } - target;
                o.* = .{
                    .x = @floatCast(c.cx + m.dot(d, right) * c.scale + v.shift[0]),
                    .y = @floatCast(c.cy - m.dot(d, up) * c.scale + v.shift[1]),
                    .z = @floatCast(-m.dot(d, back) * c.scale),
                };
            },
        }
    }
    fn bound(arg: *anyopaque, job: usize) void {
        const v: *View = @ptrCast(@alignCast(arg));
        const b = &v.blocks.items[job];
        var lo = std.math.inf(f32);
        var hi = -std.math.inf(f32);
        if (b.edges) {
            for (b.from..b.to) |i| for (v.along(b.piece, i)) |q| {
                lo = @min(lo, q.y);
                hi = @max(hi, q.y);
            };
        } else {
            const tool = job >= v.body_blocks;
            const hollow = !tool and (b.piece.part.closed == 0 or v.knife != null);
            b.kept = 0;
            for (b.from..b.to) |i| {
                const p = v.corners(b.piece, i);
                if (!hollow and area(p) > 0) continue;
                const y0 = @min(p[0].y, p[1].y, p[2].y);
                const y1 = @max(p[0].y, p[1].y, p[2].y);
                if (@ceil(y0 - 0.5) >= @ceil(y1 - 0.5)) continue;
                if (@ceil(@min(p[0].x, p[1].x, p[2].x) - 0.5) >= @ceil(@max(p[0].x, p[1].x, p[2].x) - 0.5)) continue;
                v.kept.items[b.base + b.kept] = @intCast(i - b.from);
                b.kept += 1;
                lo = @min(lo, y0);
                hi = @max(hi, y1);
            }
        }
        b.y0 = lo - 3 * v.scene.edge_half - 1;
        b.y1 = hi + 3 * v.scene.edge_half + 1;
    }
    fn along(v: *const View, p: *const Piece, i: usize) []const Point {
        const s = k.spanOf(p.part, p.edges[i], i);
        return v.points.items[p.points + s[0] ..][0..s[1]];
    }

    fn segment(v: *View, a: V3, b: V3, color: u32, half: f32, alpha: f32, bias: f32) !void {
        const w: f64 = @floatFromInt(v.w);
        const h: f64 = @floatFromInt(v.h);
        const r: f64 = half + 1;
        if (@max(a[0], b[0]) < -r or @max(a[1], b[1]) < -r or @min(a[0], b[0]) > w + r or @min(a[1], b[1]) > h + r) return;
        try v.segments.append(v.a, .{
            .x0 = @as(f32, @floatCast(a[0])) + v.shift[0],
            .y0 = @as(f32, @floatCast(a[1])) + v.shift[1],
            .z0 = @floatCast(a[2]),
            .x1 = @as(f32, @floatCast(b[0])) + v.shift[0],
            .y1 = @as(f32, @floatCast(b[1])) + v.shift[1],
            .z1 = @floatCast(b[2]),
            .color = color,
            .half = half,
            .alpha = alpha,
            .bias = bias,
        });
    }

    fn backdrop(v: *const View, y: usize) u32 {
        return mix(v.scene.top, v.scene.bottom, @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(v.h)));
    }
    fn bodies(v: *View, y0: usize, y1: usize, paints: []const Paint, first: bool) void {
        const top: f32 = @floatFromInt(y0);
        const low: f32 = @floatFromInt(y1);
        for (v.blocks.items[0..v.body_blocks]) |b| if (!b.edges and b.y1 >= top and b.y0 <= low) {
            const part = b.piece.part;
            for (v.kept.items[b.base..][0..b.kept]) |n| {
                const i = b.from + n;
                const p = v.corners(b.piece, i);
                const behind = area(p) > 0;
                if (v.bare) {
                    const at = part.first_face + part.owners[i];
                    if (at >= v.scene.marks.len or v.scene.marks[at] == .none or behind and part.closed != 0) continue;
                }
                if (behind and part.closed != 0) {
                    if (v.knife != null) v.solid(y0, y1, p, &capped, 0);
                    continue;
                }
                const face: u32 = @intCast(part.first_face + part.owners[i]);
                v.solid(y0, y1, p, &paints[face], if (first) face + 1 else 0);
            }
        };
    }
    fn wires(v: *View, y0: usize, y1: usize, paints: []const Paint) void {
        const s = v.scene;
        const top: f32 = @floatFromInt(y0);
        const low: f32 = @floatFromInt(y1);
        for (v.blocks.items[0..v.body_blocks]) |b| if (b.edges and b.y1 >= top and b.y0 <= low) {
            for (b.piece.edges[b.from..b.to], b.from..) |e, i| {
                const smooth = e.smooth != 0;
                const points = v.along(b.piece, i);
                const color = if (v.bare) blk: {
                    const base = paints[@intCast(@max(0, e.faces[0]))].base;
                    break :blk mix(s.wire_color, (@as(u32, @intFromFloat(@min(255, base[0]))) << 16) | (@as(u32, @intFromFloat(@min(255, base[1]))) << 8) | @as(u32, @intFromFloat(@min(255, base[2]))), 0.35);
                } else s.edge_color;
                const half = s.edge_half * @as(f32, if (v.bare) (if (smooth) 1 else 1.3) else if (smooth) 0.8 else 1);
                const alpha: f32 = if (v.bare) (if (smooth) 0.6 else 1) else if (smooth) 0.32 else 0.9;
                if (points.len == 0) continue;
                var p = points[0];
                for (points[1..], 2..) |q, n| {
                    if (n < points.len and @abs(q.x - p.x) + @abs(q.y - p.y) < 0.75) continue;
                    defer p = q;
                    if (@max(p.y, q.y) + 3 < top or @min(p.y, q.y) - 3 > low) continue;
                    v.stroke(y0, y1, &.{ .x0 = p.x, .y0 = p.y, .z0 = p.z, .x1 = q.x, .y1 = q.y, .z1 = q.z, .color = color, .half = half, .alpha = alpha, .bias = 2.5, .cut = true });
                }
            }
        };
    }
    fn rowsBack(arg: *anyopaque, job: usize) void {
        const v: *View = @ptrCast(@alignCast(arg));
        const y0 = job * band;
        const y1 = @min(y0 + band, v.h);
        const first = v.back_taken == 0;
        for (y0..y1) |y| @memset(v.pixels[y * v.w ..][0..v.w], v.backdrop(y));
        @memset(v.depth[y0 * v.w .. y1 * v.w], std.math.inf(f32));
        v.bodies(y0, y1, v.back_paints.items, false);
        if (first) @memcpy(v.back_depth[y0 * v.w .. y1 * v.w], v.depth[y0 * v.w .. y1 * v.w]);
        v.wires(y0, y1, v.back_paints.items);
        const n = v.back_taken + 1;
        for (y0..y1) |y| {
            const c = v.backdrop(y);
            for (v.back_sums[y * v.w ..][0..v.w], v.pixels[y * v.w ..][0..v.w], v.back[y * v.w ..][0..v.w]) |*sum, p, *o| {
                const q = mix(c, p, if (v.bare) 0.55 else 0.4);
                for (sum, [3]u16{ @truncate(q >> 16 & 255), @truncate(q >> 8 & 255), @truncate(q & 255) }) |*t, x| t.* = if (first) x else t.* + x;
                o.* = (@as(u32, sum[0]) / n) << 16 | (@as(u32, sum[1]) / n) << 8 | (@as(u32, sum[2]) / n);
            }
        }
    }

    fn rows(arg: *anyopaque, job: usize) void {
        const v: *View = @ptrCast(@alignCast(arg));
        const y0 = job * band;
        const y1 = @min(y0 + band, v.h);
        const s = v.scene;
        if (s.around != null) @memcpy(v.pixels[y0 * v.w .. y1 * v.w], v.back[y0 * v.w .. y1 * v.w]) else for (y0..y1) |y| @memset(v.pixels[y * v.w ..][0..v.w], v.backdrop(y));
        @memset(v.depth[y0 * v.w .. y1 * v.w], std.math.inf(f32));
        const first = v.taken == 0;
        if (first) @memset(v.ids[y0 * v.w .. y1 * v.w], 0);
        const top: f32 = @floatFromInt(y0);
        const low: f32 = @floatFromInt(y1);
        v.bodies(y0, y1, v.paints.items, first);
        if (first) @memcpy(v.seen[y0 * v.w .. y1 * v.w], v.depth[y0 * v.w .. y1 * v.w]);
        v.wires(y0, y1, v.paints.items);
        if (s.around != null) for (v.pixels[y0 * v.w .. y1 * v.w], v.depth[y0 * v.w .. y1 * v.w], v.back[y0 * v.w .. y1 * v.w], v.back_depth[y0 * v.w .. y1 * v.w]) |*p, z, q, near| {
            if (z < std.math.inf(f32) and near < z - 0.5) p.* = mix(p.*, q, 0.3);
        };
        for (v.blocks.items[v.body_blocks..]) |b| if (b.y1 >= top and b.y0 <= low) for (v.kept.items[b.base..][0..b.kept]) |n| {
            const p = v.corners(b.piece, b.from + n);
            if (area(p) < 0) v.glass(y0, y1, p, s.tool_color);
        };
        for (v.segments.items) |*l| v.stroke(y0, y1, l);
        const n = v.taken + 1;
        for (v.sums[y0 * v.w .. y1 * v.w], v.pixels[y0 * v.w .. y1 * v.w]) |*sum, *p| {
            const c = [3]u16{ @truncate(p.* >> 16 & 255), @truncate(p.* >> 8 & 255), @truncate(p.* & 255) };
            for (sum, c) |*t, x| t.* = if (first) x else t.* + x;
            if (!first) p.* = (@as(u32, sum[0]) / n) << 16 | (@as(u32, sum[1]) / n) << 8 | (@as(u32, sum[2]) / n);
        }
    }

    fn corners(v: *const View, p: *const Piece, i: usize) [3]Vertex {
        const at = p.part.indices[i * 3 ..][0..3];
        const verts = v.verts.items[p.verts..];
        return .{ verts[at[0]], verts[at[1]], verts[at[2]] };
    }
    fn area(p: [3]Vertex) f32 {
        return (p[1].x - p[0].x) * (p[2].y - p[0].y) - (p[2].x - p[0].x) * (p[1].y - p[0].y);
    }

    fn solid(v: *View, y0: usize, y1: usize, corner: [3]Vertex, paint: *const Paint, id: u32) void {
        var t = Spans.of(corner, y0, y1, v.w) orelse return;
        while (t.next()) |r| {
            const at = r.y * v.w;
            var z = t.valueAt(.z, r);
            var lum = t.valueAt(.lum, r);
            var spec = t.valueAt(.spec, r);
            var side = v.sideOf(r);
            for (at + r.x0..at + r.x1) |i| {
                if (z < v.depth[i] and side[0] + side[2] * z <= 0) {
                    v.depth[i] = z;
                    var c: u32 = 0;
                    const lit = if (paint.flat) 1 else lum;
                    inline for (0..3) |n| c = c << 8 | @as(u32, @intFromFloat(std.math.clamp(paint.base[n] * lit + paint.shine[n] * spec, 0, 255)));
                    v.pixels[i] = c;
                    if (v.taken == 0) v.ids[i] = id;
                }
                side[0] += side[1];
                z += t.dx.z;
                lum += t.dx.lum;
                spec += t.dx.spec;
            }
        }
    }
    fn sideOf(v: *const View, r: Row) [3]f32 {
        const q = v.knife orelse return .{ 0, 0, 0 };
        return .{ q[0] + q[1] * (@as(f32, @floatFromInt(r.x0)) + 0.5) + q[2] * (@as(f32, @floatFromInt(r.y)) + 0.5), q[1], q[3] };
    }
    fn glass(v: *View, y0: usize, y1: usize, corner: [3]Vertex, color: u32) void {
        var t = Spans.of(corner, y0, y1, v.w) orelse return;
        while (t.next()) |r| {
            const at = r.y * v.w;
            var z = t.valueAt(.z, r);
            var lum = t.valueAt(.lum, r);
            for (at + r.x0..at + r.x1) |i| {
                const c = mix(0, color, std.math.clamp(lum, 0, 1));
                v.pixels[i] = mix(v.pixels[i], c, if (z <= v.depth[i] + 0.5) 0.6 else 0.22);
                z += t.dx.z;
                lum += t.dx.lum;
            }
        }
    }

    fn stroke(v: *View, y0: usize, y1: usize, l: *const Segment) void {
        const reach = l.half + 1;
        const top = @max(@as(f32, @floatFromInt(y0)), @floor(@min(l.y0, l.y1) - reach));
        const low = @min(@as(f32, @floatFromInt(y1)), @ceil(@max(l.y0, l.y1) + reach));
        if (top >= low) return;
        const dx = l.x1 - l.x0;
        const dy = l.y1 - l.y0;
        const long = @sqrt(dx * dx + dy * dy);
        const over = 1 / @max(long * long, 1e-9);
        const wide: f32 = @floatFromInt(v.w);
        for (@intFromFloat(top)..@intFromFloat(low)) |y| {
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            var from = @min(l.x0, l.x1) - reach;
            var to = @max(l.x0, l.x1) + reach;
            if (@abs(dy) > 0.01) {
                const x = l.x0 + (py - l.y0) * dx / dy;
                const side = reach * long / @abs(dy);
                from = @max(from, x - side);
                to = @min(to, x + side);
            }
            from = @max(0, @floor(from));
            to = @min(wide, @ceil(to));
            if (from >= to) continue;
            for (@intFromFloat(from)..@intFromFloat(to)) |x| {
                const px = @as(f32, @floatFromInt(x)) + 0.5;
                const t = std.math.clamp(((px - l.x0) * dx + (py - l.y0) * dy) * over, 0, 1);
                const ex = px - l.x0 - dx * t;
                const ey = py - l.y0 - dy * t;
                const cover = l.half + 0.5 - @sqrt(ex * ex + ey * ey);
                if (cover <= 0) continue;
                const i = y * v.w + x;
                const z = l.z0 + (l.z1 - l.z0) * t;
                if (z - l.bias > v.depth[i]) continue;
                if (l.cut) if (v.knife) |q| if (q[0] + q[1] * px + q[2] * py + q[3] * z > 0) continue;
                v.pixels[i] = mix(v.pixels[i], l.color, @min(1, cover) * l.alpha);
            }
        }
    }
};

pub const Row = struct { y: usize, x0: usize, x1: usize };

pub const Spans = struct {
    p: [3]Vertex,
    dx: Vertex = undefined,
    dy: Vertex = undefined,
    y: usize,
    end: usize,
    wide: f32,

    fn of(corner: [3]Vertex, y0: usize, y1: usize, w: usize) ?Spans {
        var p = corner;
        if (p[1].y < p[0].y) std.mem.swap(Vertex, &p[0], &p[1]);
        if (p[2].y < p[1].y) std.mem.swap(Vertex, &p[1], &p[2]);
        if (p[1].y < p[0].y) std.mem.swap(Vertex, &p[0], &p[1]);
        const lo: f32 = @floatFromInt(y0);
        const hi: f32 = @floatFromInt(y1);
        if (p[2].y < lo or p[0].y > hi) return null;
        const wide: f32 = @floatFromInt(w);
        if (@max(p[0].x, p[1].x, p[2].x) < 0 or @min(p[0].x, p[1].x, p[2].x) > wide) return null;
        const size = View.area(p);
        if (@abs(size) < 1e-7) return null;
        var s: Spans = .{ .p = p, .wide = wide, .y = @intFromFloat(@max(lo, @ceil(p[0].y - 0.5))), .end = @intFromFloat(std.math.clamp(@ceil(p[2].y - 0.5), lo, hi)) };
        if (s.y >= s.end) return null;
        inline for (.{ "z", "lum", "spec" }) |n| {
            const q1 = @field(p[1], n) - @field(p[0], n);
            const q2 = @field(p[2], n) - @field(p[0], n);
            @field(s.dx, n) = (q1 * (p[2].y - p[0].y) - q2 * (p[1].y - p[0].y)) / size;
            @field(s.dy, n) = (q2 * (p[1].x - p[0].x) - q1 * (p[2].x - p[0].x)) / size;
        }
        return s;
    }
    pub fn flat(q: [3]m.V2, y0: usize, y1: usize, w: usize) ?Spans {
        var p: [3]Vertex = undefined;
        for (&p, q) |*o, c| o.* = .{ .x = @floatCast(c[0]), .y = @floatCast(c[1]), .z = 0, .lum = 0, .spec = 0 };
        return of(p, y0, y1, w);
    }
    pub fn next(s: *Spans) ?Row {
        while (s.y < s.end) {
            const y = s.y;
            s.y += 1;
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            const long = crossing(s.p[0], s.p[2], py);
            const short = if (py < s.p[1].y) crossing(s.p[0], s.p[1], py) else crossing(s.p[1], s.p[2], py);
            const x0 = @max(0, @ceil(@min(long, short) - 0.5));
            const x1 = @min(s.wide, @ceil(@max(long, short) - 0.5));
            if (x0 < x1) return .{ .y = y, .x0 = @intFromFloat(x0), .x1 = @intFromFloat(x1) };
        }
        return null;
    }
    fn crossing(a: Vertex, b: Vertex, y: f32) f32 {
        const d = b.y - a.y;
        return if (d <= 0) a.x else a.x + (b.x - a.x) * ((y - a.y) / d);
    }
    fn valueAt(s: *const Spans, comptime what: enum { z, lum, spec }, r: Row) f32 {
        const n = @tagName(what);
        const x = @as(f32, @floatFromInt(r.x0)) + 0.5 - s.p[0].x;
        const y = @as(f32, @floatFromInt(r.y)) + 0.5 - s.p[0].y;
        return @field(s.p[0], n) + @field(s.dx, n) * x + @field(s.dy, n) * y;
    }
};

pub fn mix(p: u32, q: u32, t: f32) u32 {
    const n: u32 = @intFromFloat(std.math.clamp(t, 0, 1) * 256);
    const rb = ((p & 0xFF00FF) * (256 - n) + (q & 0xFF00FF) * n) >> 8 & 0xFF00FF;
    const g = ((p & 0xFF00) * (256 - n) + (q & 0xFF00) * n) >> 8 & 0xFF00;
    return rb | g;
}

test "camera there and back" {
    const c: Camera = .{ .target = .{ 1, 2, 3 }, .yaw = 0.7, .pitch = -0.4, .scale = 12, .cx = 300, .cy = 200 };
    const p: V3 = .{ 10, -4, 7 };
    const q = c.unproject(c.project(p));
    for (0..3) |i| try std.testing.expectApproxEqAbs(p[i], q[i], 1e-9);
}
test "camera goes into a part and back without a jump" {
    const c: Camera = .{ .target = .{ 1, 2, 3 }, .yaw = 0.7, .pitch = 0.4, .scale = 12, .cx = 300, .cy = 200 };
    const at = m.Place.turning(.{ 1, 0, 0 }, .{ 0.3, 1, -0.5 }, 1.1).then(m.Place.moving(.{ 5, 6, 7 }));
    const in = c.enter(.{}, at);
    const p: V3 = .{ 3, -4, 8 };
    const out = in.enter(at, .{});
    for (0..3) |i| {
        try std.testing.expectApproxEqAbs(c.project(at.at(p))[i], in.project(p)[i], 1e-9);
        try std.testing.expectApproxEqAbs(c.project(p)[i], out.project(p)[i], 1e-9);
        try std.testing.expectApproxEqAbs(in.back()[i], in.stand(.{}).back()[i], 1e-9);
    }
}
test "camera faces a plane" {
    for ([_]V3{ .{ 0, 0, 1 }, .{ 0, 0, -1 }, .{ 0, -1, 0 }, .{ 1, 0, 0 }, .{ 0.6, 0, 0.8 } }) |n| {
        const f = m.Frame.on(.{ 5, 6, 7 }, n);
        const c = (Camera{}).facing(f);
        for (0..3) |i| {
            try std.testing.expectApproxEqAbs(f.x[i], c.right()[i], 1e-9);
            try std.testing.expectApproxEqAbs(f.y()[i], c.up()[i], 1e-9);
        }
    }
}
