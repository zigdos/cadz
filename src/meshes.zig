const std = @import("std");
const bz = @import("basicz");
const models = @import("models");
const m = @import("math.zig");
const k = @import("kernel.zig");
const project = @import("project.zig");
const convert = models.convert;
const Scene = models.scene.Scene;
pub const Format = convert.Format;
pub const File = convert.File;

pub const Unit = struct { name: []const u8, mm: f64 };
pub const units = [_]Unit{ .{ .name = "mm", .mm = 1 }, .{ .name = "cm", .mm = 10 }, .{ .name = "m", .mm = 1000 }, .{ .name = "inch", .mm = 25.4 }, .{ .name = "foot", .mm = 304.8 } };
pub const meter = 2;
pub fn unitOf(name: []const u8) ?usize {
    for (units, 0..) |x, i| if (std.ascii.eqlIgnoreCase(x.name, name)) return i;
    return null;
}
pub fn usual(name: []const u8, last: usize) usize {
    return switch (Format.ofName(name) orelse return last) {
        .glb, .gltf => meter,
        .stl => 0,
        else => last,
    };
}
pub fn is(name: []const u8) bool {
    return Format.ofName(name) != null;
}

const mark = "CADZMESH1 ";
const rounded = " round";
pub fn holds(data: []const u8) bool {
    return std.mem.startsWith(u8, data, mark);
}

pub const Soup = struct {
    body: []u8,
    size: [3]f64,
    parts: usize,
    triangles: usize,

    pub fn text(s: Soup, a: std.mem.Allocator, mm: f64, round: bool) ![]u8 {
        return std.fmt.allocPrint(a, mark ++ "{d}{s}\n{s}", .{ mm, if (round) rounded else "", s.body });
    }
};

pub const Near = struct {
    sys: bz.system.System,
    folder: []const u8,

    pub fn of(sys: bz.system.System, name: []const u8) Near {
        return .{ .sys = sys, .folder = name[0..if (std.mem.lastIndexOfAny(u8, name, "/\\:")) |i| i + 1 else 0] };
    }
    fn get(ctx: *anyopaque, a: std.mem.Allocator, name: []const u8) ?[]u8 {
        const n: *Near = @ptrCast(@alignCast(ctx));
        const full = std.mem.concat(a, u8, &.{ n.folder, name }) catch return null;
        return n.sys.read(n.sys.ctx, a, full);
    }
};

pub const why = convert.why;
pub const ReadError = convert.Error;

pub fn read(a: std.mem.Allocator, data: []const u8, near: ?*Near) ReadError!Soup {
    var s = if (near) |n| try convert.readWith(a, data, .{ .ctx = n, .get = Near.get }) else try convert.read(a, data);
    defer s.deinit();
    var raw: std.ArrayListUnmanaged(u8) = .empty;
    defer raw.deinit(a);
    const w = raw.writer(a);
    var parts: u32 = 0;
    for (s.meshes.items) |q| parts += @intFromBool(q.faces.len > 0);
    if (parts == 0) return error.NoMesh;
    try w.writeInt(u32, parts, .little);
    for (s.meshes.items) |q| {
        if (q.faces.len == 0) continue;
        const name = q.name[0..@min(q.name.len, 200)];
        try w.writeInt(u32, @intCast(name.len), .little);
        try w.writeAll(name);
        try w.writeInt(u32, @intCast(q.points.len), .little);
        for (q.points) |p| for ([3]usize{ 0, 2, 1 }) |i| try w.writeInt(u32, @bitCast(if (std.math.isFinite(p[i])) p[i] else 0), .little);
        try w.writeInt(u32, @intCast(q.faces.len), .little);
        for (q.faces) |f| for ([3]usize{ 0, 2, 1 }) |i| try w.writeInt(u32, if (f.v[i] < q.points.len) f.v[i] else 0, .little);
        for (q.faces) |f| try w.writeInt(u32, colorOf(&s, f.material), .little);
    }
    const code = std.base64.standard.Encoder;
    const body = try a.alloc(u8, code.calcSize(raw.items.len));
    _ = code.encode(body, raw.items);
    const b = s.bounds();
    return .{ .body = body, .size = .{ b.hi[0] - b.lo[0], b.hi[2] - b.lo[2], b.hi[1] - b.lo[1] }, .parts = parts, .triangles = s.triangles() };
}
fn colorOf(s: *const Scene, material: ?u32) u32 {
    const i = material orelse return k.c.CZ_NO_COLOR;
    if (i >= s.materials.items.len) return k.c.CZ_NO_COLOR;
    const x = s.materials.items[i];
    if (x.diffuse[0] >= 1 and x.diffuse[1] >= 1 and x.diffuse[2] >= 1) return k.c.CZ_NO_COLOR;
    var o: u32 = 0;
    for (x.diffuse[0..3]) |v| o = o << 8 | @as(u32, @intFromFloat(@round(std.math.clamp(if (std.math.isNan(v)) 0 else v, 0, 1) * 255)));
    return o;
}

pub fn tree(a: std.mem.Allocator, data: []const u8) !k.Tree {
    var arena: std.heap.ArenaAllocator = .init(a);
    defer arena.deinit();
    const s = arena.allocator();
    const line = std.mem.indexOfScalar(u8, data, '\n') orelse return error.BadFile;
    const round = std.mem.endsWith(u8, data[0..line], rounded);
    const mm = std.fmt.parseFloat(f64, data[mark.len .. line - if (round) rounded.len else 0]) catch return error.BadFile;
    if (!std.math.isFinite(mm) or mm <= 0) return error.BadFile;
    const code = std.base64.standard.Decoder;
    const raw = try s.alloc(u8, code.calcSizeForSlice(data[line + 1 ..]) catch return error.BadFile);
    code.decode(raw, data[line + 1 ..]) catch return error.BadFile;
    var in: Reader = .{ .b = raw };
    const n = try in.number();
    if (n > raw.len) return error.BadFile;
    const all = try s.alloc(k.c.cz_soup, n);
    for (all) |*o| {
        const name = try s.dupeZ(u8, try in.take(try in.number()));
        const points = try in.numbers(s, 3);
        const corners = try in.numbers(s, 3);
        for (corners) |c| if (c >= points.len / 3) return error.BadFile;
        const colors = try s.alloc(u32, corners.len / 3);
        for (colors) |*c| c.* = try in.number();
        o.* = .{ .name = name.ptr, .points = @ptrCast(points.ptr), .count = points.len / 3, .corners = corners.ptr, .colors = colors.ptr, .triangles = colors.len };
    }
    return k.Tree.ofMeshes(all, mm, round);
}
const Reader = struct {
    b: []const u8,
    fn take(r: *Reader, n: usize) ![]const u8 {
        if (n > r.b.len) return error.BadFile;
        defer r.b = r.b[n..];
        return r.b[0..n];
    }
    fn number(r: *Reader) !u32 {
        return std.mem.readInt(u32, (try r.take(4))[0..4], .little);
    }
    fn numbers(r: *Reader, a: std.mem.Allocator, each: usize) ![]u32 {
        const n = @as(usize, try r.number()) * each;
        if (n > r.b.len / 4) return error.BadFile;
        const o = try a.alloc(u32, n);
        for (o) |*v| v.* = try r.number();
        return o;
    }
};

const plain = 0xBFC3C8;
pub const Writer = struct {
    a: std.mem.Allocator,
    s: Scene,
    scale: f64,
    detail: k.Detail,
    known: std.AutoHashMapUnmanaged(Look, u32) = .empty,
    const Look = struct { color: u32, look: i32, name: usize };

    pub fn init(a: std.mem.Allocator, to: Format, unit: usize, detail: k.Detail) Writer {
        const mm = if (to == .glb or to == .gltf) units[meter].mm else units[unit].mm;
        return .{ .a = a, .s = .init(a), .scale = 1 / mm, .detail = detail };
    }
    pub fn deinit(w: *Writer) void {
        w.known.deinit(w.a);
        w.s.deinit();
    }

    pub fn add(w: *Writer, shape: *k.Shape, at: m.Place, name: []const u8) !void {
        const fine = try shape.refined(w.detail);
        defer fine.drop();
        const g = try fine.mesh();
        const s = w.s.arena.allocator();
        var points: std.ArrayListUnmanaged([3]f32) = .empty;
        var faces: std.ArrayListUnmanaged(models.scene.Face) = .empty;
        var same: std.AutoHashMapUnmanaged([3]u32, u32) = .empty;
        defer same.deinit(w.a);
        for (g.parts[0..g.part_count]) |*p| {
            same.clearRetainingCapacity();
            const own: m.Place = if (p.placed != 0) .{ .m = p.at } else .{};
            for (0..p.triangles) |t| {
                const f = g.faces[p.first_face + p.owners[t]];
                var o: models.scene.Face = .{ .v = undefined, .n = undefined, .material = try w.material(f) };
                for ([3]usize{ 0, 2, 1 }, 0..) |from, to| {
                    const i = p.indices[t * 3 + from];
                    const v = m.scale(at.at(own.at(.{ p.points[i * 3], p.points[i * 3 + 1], p.points[i * 3 + 2] })), w.scale);
                    const n = at.turn(own.turn(.{ p.normals[i * 3], p.normals[i * 3 + 1], p.normals[i * 3 + 2] }));
                    const q = [3]f32{ @floatCast(v[0]), @floatCast(v[2]), @floatCast(v[1]) };
                    const e = try same.getOrPut(w.a, .{ @bitCast(q[0]), @bitCast(q[1]), @bitCast(q[2]) });
                    if (!e.found_existing) {
                        e.value_ptr.* = @intCast(points.items.len);
                        try points.append(s, q);
                    }
                    o.v[to] = e.value_ptr.*;
                    o.n[to] = models.scene.unit(.{ @floatCast(n[0]), @floatCast(n[2]), @floatCast(n[1]) });
                }
                if (o.v[0] == o.v[1] or o.v[1] == o.v[2] or o.v[0] == o.v[2]) continue;
                try faces.append(s, o);
            }
        }
        if (faces.items.len == 0) return;
        try w.s.meshes.append(s, .{ .name = try s.dupe(u8, name), .points = points.items, .faces = faces.items });
    }
    fn material(w: *Writer, f: k.Face) !u32 {
        const colored = f.look & k.c.CZ_COLORED != 0;
        const color = if (colored) f.color else plain;
        const e = try w.known.getOrPut(w.a, .{ .color = color, .look = f.look, .name = @intFromPtr(f.material) });
        if (e.found_existing) return e.value_ptr.*;
        const s = w.s.arena.allocator();
        var x: models.scene.Material = .{};
        for (x.diffuse[0..3], [3]u5{ 16, 8, 0 }) |*v, by| v.* = @as(f32, @floatFromInt(color >> by & 255)) / 255;
        const shine: f32 = switch (f.look & 3) {
            k.c.CZ_GLOSSY => 0.6,
            k.c.CZ_SATIN => 0.3,
            else => if (f.look & k.c.CZ_METAL != 0) 0.3 else 0,
        };
        if (shine > 0) {
            x.power = 20 + 60 * shine;
            x.specular = @splat(shine);
        }
        x.name = if (f.material != null and std.mem.span(f.material).len > 0) try s.dupe(u8, std.mem.span(f.material)) else try std.fmt.allocPrint(s, "Color_{X:0>6}", .{color});
        e.value_ptr.* = @intCast(w.s.materials.items.len);
        try w.s.materials.append(s, x);
        return e.value_ptr.*;
    }
    pub fn files(w: *Writer, to: Format, stem: []const u8) ![]File {
        if (w.s.meshes.items.len == 0) return error.Nothing;
        return (try convert.save(w.s.arena.allocator(), &w.s, "", to, stem, null)).files;
    }
};

pub fn addAll(w: *Writer, p: *const project.Project, only: ?[]const u32) !void {
    for (p.state.items) |i| {
        if (if (only) |o| std.mem.indexOfScalar(u32, o, i.id) == null else i.hidden) continue;
        const solid = p.of(i.part).solid() orelse continue;
        const s = try project.painted(w.a, solid, p.part(i.part).material);
        defer s.drop();
        try w.add(s, i.at, i.name);
        if (k.stopped()) return error.Kernel;
    }
}
