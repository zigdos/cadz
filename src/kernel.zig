const std = @import("std");
const host = @import("host");
const m = @import("math.zig");
pub const c = @cImport(@cInclude("occt.h"));

pub const Mesh = c.cz_mesh;
pub const Part = c.cz_part;
pub const Face = c.cz_face;
pub const Edge = c.cz_edge;
pub const Curve = c.cz_curve;
pub const Fine = c.cz_fine;
pub const Props = c.cz_props;
pub const Hole = c.cz_hole;
pub const Thread = c.cz_screw_of;
pub const Gap = c.cz_gap;
pub const Item = c.cz_item;
pub const Set = c.cz_group_of;
pub const Op = enum(c_int) { join = 0, cut = 1, intersect = 2, new = 3 };
pub const Error = error{Kernel};

pub fn problem() []const u8 {
    return std.mem.span(c.cz_error());
}
pub fn version() []const u8 {
    return std.mem.span(c.cz_version());
}
var stopping = std.atomic.Value(bool).init(false);
extern fn cz_tick() void;
pub fn stopped() bool {
    if (host.alone) cz_tick();
    return stopping.load(.monotonic);
}
pub fn begin() void {
    stopping.store(false, .monotonic);
    c.cz_begin();
}
pub fn stop() void {
    stopping.store(true, .monotonic);
    c.cz_stop();
}
pub fn late() bool {
    return c.cz_late() != 0;
}
pub fn patience(seconds: f64) void {
    c.cz_patience(seconds);
}
pub const Progress = struct { stage: []const u8, done: f32 };
pub fn progress() Progress {
    var done: f32 = 0;
    const stage = c.cz_progress(&done);
    return .{ .stage = std.mem.span(stage), .done = std.math.clamp(done, 0, 1) };
}
fn frameOf(f: m.Frame) c.cz_frame {
    return .{ .o = f.o, .x = f.x, .n = f.n };
}

pub const Detail = struct { name: []const u8, about: []const u8, within: f64, angle: f64 };
pub const details = [_]Detail{
    .{ .name = "Draft", .about = "Within 0.1 mm. Small files, visible facets.", .within = 0.1, .angle = 0.5 },
    .{ .name = "Normal", .about = "Within 0.03 mm. Fine for most 3D prints.", .within = 0.03, .angle = 0.35 },
    .{ .name = "High", .about = "Within 0.01 mm. Finer than printers can show.", .within = 0.01, .angle = 0.25 },
};
pub const best = 2;
pub const Shape = struct {
    p: *c.cz_shape,
    refs: usize = 1,

    fn of(p: ?*c.cz_shape) Error!*Shape {
        const q = p orelse return error.Kernel;
        const s = @import("mem.zig").gpa.create(Shape) catch {
            c.cz_free(q);
            return error.Kernel;
        };
        s.* = .{ .p = q };
        return s;
    }
    pub fn keep(s: *Shape) *Shape {
        _ = @atomicRmw(usize, &s.refs, .Add, 1, .monotonic);
        return s;
    }
    pub fn drop(s: *Shape) void {
        if (@atomicRmw(usize, &s.refs, .Sub, 1, .acq_rel) > 1) return;
        c.cz_free(s.p);
        @import("mem.zig").gpa.destroy(s);
    }

    pub fn regions(f: m.Frame, curves: []const Curve) Error!*Shape {
        return of(c.cz_regions(&frameOf(f), curves.ptr, curves.len));
    }
    pub fn extrude(s: *const Shape, faces: []const i32, dir: m.V3, start: f64, end: f64, feature: u32) Error!*Shape {
        const d: [3]f64 = dir;
        return of(c.cz_extrude(s.p, faces.ptr, faces.len, &d, start, end, feature));
    }
    pub fn extrudeTo(s: *const Shape, faces: []const i32, dir: m.V3, part: *const Shape, face: usize, at: [3]f64, feature: u32) Error!*Shape {
        const d: [3]f64 = dir;
        return of(c.cz_extrude_to(s.p, faces.ptr, faces.len, &d, part.p, @intCast(face), &at, null, feature));
    }
    pub fn extrudeToPlane(s: *const Shape, faces: []const i32, dir: m.V3, at: [3]f64, n: [3]f64, feature: u32) Error!*Shape {
        const d: [3]f64 = dir;
        return of(c.cz_extrude_to(s.p, faces.ptr, faces.len, &d, null, 0, &at, &n, feature));
    }
    pub fn drills(f: m.Frame, points: []const [2]f64, h: Hole, through: f64, feature: u32) Error!*Shape {
        return of(c.cz_drills(&frameOf(f), @ptrCast(points.ptr), points.len, &h, through, feature));
    }
    pub fn revolve(s: *const Shape, faces: []const i32, o: m.V3, d: m.V3, start: f64, end: f64, feature: u32) Error!*Shape {
        const p: [3]f64 = o;
        const q: [3]f64 = d;
        return of(c.cz_revolve(s.p, faces.ptr, faces.len, &p, &q, start, end, feature));
    }
    pub fn path(f: m.Frame, curves: []const Curve) Error!*Shape {
        return of(c.cz_path(&frameOf(f), curves.ptr, curves.len));
    }
    pub fn pathOf(s: *const Shape, edges: []const i32) Error!*Shape {
        return of(c.cz_path_of(s.p, edges.ptr, edges.len));
    }
    pub fn sweep(s: *const Shape, faces: []const i32, along: *const Shape, onto: bool, feature: u32) Error!*Shape {
        return of(c.cz_sweep(s.p, faces.ptr, faces.len, along.p, @intFromBool(onto), feature));
    }
    pub fn pipe(along: *const Shape, diameter: f64, feature: u32) Error!*Shape {
        return of(c.cz_pipe(along.p, diameter, feature));
    }
    pub fn loft(a: std.mem.Allocator, from: []const *Shape, faces: []const i32, ruled: bool, feature: u32) Error!*Shape {
        const all = try raw(a, from);
        defer a.free(all);
        return of(c.cz_loft(all.ptr, faces.ptr, faces.len, @intFromBool(ruled), feature));
    }
    pub fn fillet(s: *const Shape, edges: []const i32, size: f64, chamfer: bool, feature: u32) Error!*Shape {
        return of(c.cz_fillet(s.p, edges.ptr, edges.len, size, @intFromBool(chamfer), feature));
    }
    pub fn chain(s: *const Shape, a: std.mem.Allocator, edges: []const i32) Error![]usize {
        const Found = struct {
            a: std.mem.Allocator,
            list: std.ArrayListUnmanaged(usize) = .empty,
            fn tell(ctx: ?*anyopaque, i: i32) callconv(.c) void {
                const o: *@This() = @ptrCast(@alignCast(ctx.?));
                o.list.append(o.a, @intCast(i)) catch {};
            }
        };
        var out: Found = .{ .a = a };
        errdefer out.list.deinit(a);
        if (c.cz_round_chain(s.p, edges.ptr, edges.len, Found.tell, &out) == 0) return error.Kernel;
        return out.list.toOwnedSlice(a) catch error.Kernel;
    }
    pub fn draft(s: *const Shape, faces: []const i32, f: m.Frame, angle: f64, feature: u32) Error!*Shape {
        const o: [3]f64 = f.o;
        const n: [3]f64 = f.n;
        return of(c.cz_draft(s.p, faces.ptr, faces.len, &o, &n, angle, feature));
    }
    pub fn shell(s: *const Shape, faces: []const i32, body: ?usize, wall: f64, feature: u32) Error!*Shape {
        return of(c.cz_shell(s.p, faces.ptr, faces.len, if (body) |b| @intCast(b) else -1, wall, feature));
    }
    pub fn push(s: *const Shape, faces: []const i32, by: f64, feature: u32) Error!*Shape {
        return of(c.cz_push(s.p, faces.ptr, faces.len, by, feature));
    }
    pub fn thread(s: *const Shape, face: usize, how: Thread, step: enum(c_int) { ring, groove }, feature: u32) Error!*Shape {
        return of(c.cz_screw(s.p, @intCast(face), &how, @intFromEnum(step), feature));
    }
    pub fn split(s: *const Shape, bodies: []const i32, f: m.Frame, face: ?usize, keep_: i32, feature: u32) Error!*Shape {
        return of(c.cz_split(s.p, bodies.ptr, bodies.len, &frameOf(f), if (face) |n| @intCast(n) else -1, keep_, feature));
    }
    pub fn take(s: *const Shape, bodies: []const i32, others: bool) Error!*Shape {
        return of(c.cz_take(s.p, bodies.ptr, bodies.len, @intFromBool(others)));
    }
    pub fn group(a: std.mem.Allocator, all: []const *Shape) Error!*Shape {
        const p = try raw(a, all);
        defer a.free(p);
        return of(c.cz_group(p.ptr, p.len));
    }
    fn raw(a: std.mem.Allocator, all: []const *Shape) Error![]?*const c.cz_shape {
        const p = a.alloc(?*const c.cz_shape, all.len) catch return error.Kernel;
        for (p, all) |*q, x| q.* = x.p;
        return p;
    }
    pub fn placed(s: *const Shape, by: m.Place, feature: u32) Error!*Shape {
        return of(c.cz_placed(s.p, &by.m, feature));
    }
    pub fn mirrored(s: *const Shape, f: m.Frame, feature: u32) Error!*Shape {
        return of(c.cz_mirrored(s.p, &frameOf(f), feature));
    }
    pub fn painted(s: *const Shape, color: u32, look: i32, name: [:0]const u8) Error!*Shape {
        return of(c.cz_painted(s.p, color, look, name.ptr));
    }
    pub fn combine(s: *const Shape, tool: *const Shape, op: Op) Error!*Shape {
        return of(c.cz_boolean(s.p, tool.p, @intFromEnum(op)));
    }

    pub fn regionAt(s: *const Shape, f: m.Frame, p: m.V2) ?usize {
        const i = c.cz_region_at(s.p, &frameOf(f), p[0], p[1]);
        return if (i < 0) null else @intCast(i);
    }
    pub fn mesh(s: *Shape) Error!*const Mesh {
        return c.cz_tessellate(s.p) orelse error.Kernel;
    }
    pub fn area(s: *const Shape, face: usize) f64 {
        return c.cz_area(s.p, @intCast(face));
    }
    pub fn length(s: *const Shape, edge: usize) f64 {
        return c.cz_length(s.p, @intCast(edge));
    }
    pub fn between(s: *const Shape, a: Spot, t: *const Shape, b: Spot) ?Gap {
        var g: Gap = undefined;
        return if (c.cz_between(s.p, @intFromBool(a.edge), @intCast(a.i), t.p, @intFromBool(b.edge), @intCast(b.i), &g) != 0) g else null;
    }
    pub fn overlap(s: *const Shape, a: m.Place, t: *const Shape, b: m.Place) f64 {
        return c.cz_overlap(s.p, &a.m, t.p, &b.m);
    }
    pub fn faceCurves(s: *const Shape, face: usize, f: m.Frame, out: *Curves) Error!void {
        if (c.cz_face_curves(s.p, @intCast(face), &frameOf(f), Curves.add, out) == 0 or out.full) return error.Kernel;
    }
    pub fn viewCurves(s: *const Shape, f: m.Frame, hidden: bool, out: *Curves) Error!void {
        if (c.cz_view_curves(s.p, &frameOf(f), @intFromBool(hidden), Curves.add, out) == 0 or out.full) return error.Kernel;
    }
    pub fn loose(s: *const Shape) ?[]const u8 {
        return if (c.cz_loose(s.p)) |t| std.mem.span(t) else null;
    }
    pub fn refined(s: *const Shape, detail: Detail) Error!*Shape {
        return of(c.cz_refined(s.p, detail.within, detail.angle));
    }
    pub fn measure(s: *const Shape) Error!Props {
        var p: Props = undefined;
        return if (c.cz_measure(s.p, &p) != 0) p else error.Kernel;
    }

    pub fn toStep(s: *const Shape, a: std.mem.Allocator, name: [:0]const u8) Error![]u8 {
        var out: Out = .{ .a = a };
        errdefer out.list.deinit(a);
        if (c.cz_step_write(s.p, name.ptr, Out.write, &out) == 0) return error.Kernel;
        return out.list.toOwnedSlice(a) catch error.Kernel;
    }
    pub fn toStl(s: *const Shape, a: std.mem.Allocator, detail: Detail) Error![]u8 {
        var out: Out = .{ .a = a };
        errdefer out.list.deinit(a);
        if (c.cz_stl_write(s.p, detail.within, detail.angle, Out.write, &out) == 0) return error.Kernel;
        return out.list.toOwnedSlice(a) catch error.Kernel;
    }
};

pub const Spot = struct { edge: bool = false, i: usize };
pub const Curves = struct {
    a: std.mem.Allocator,
    list: std.ArrayListUnmanaged(Curve) = .empty,
    hidden: std.ArrayListUnmanaged(Curve) = .empty,
    full: bool = false,

    fn add(ctx: ?*anyopaque, one: [*c]const Curve, hidden: c_int) callconv(.c) void {
        const o: *Curves = @ptrCast(@alignCast(ctx.?));
        (if (hidden != 0) &o.hidden else &o.list).append(o.a, one.*) catch {
            o.full = true;
        };
    }
    pub fn deinit(o: *Curves) void {
        o.list.deinit(o.a);
        o.hidden.deinit(o.a);
    }
};
pub fn offset(from: []const Curve, by: f64, out: *Curves) Error!void {
    if (c.cz_offset(from.ptr, from.len, by, Curves.add, out) == 0 or out.full) return error.Kernel;
}

pub const Tree = struct {
    p: *c.cz_tree,

    pub fn read(data: []const u8) Error!Tree {
        return .{ .p = c.cz_step_tree(data.ptr, data.len) orelse return error.Kernel };
    }
    pub fn ofMeshes(all: []const c.cz_soup, scale: f64, round: bool) Error!Tree {
        return .{ .p = c.cz_mesh_tree(all.ptr, all.len, scale, @intFromBool(round)) orelse return error.Kernel };
    }
    pub fn free(t: Tree) void {
        c.cz_tree_free(t.p);
    }
    pub fn parts(t: Tree) usize {
        return c.cz_tree_parts(t.p);
    }
    pub fn items(t: Tree) usize {
        return c.cz_tree_items(t.p);
    }
    pub fn name(t: Tree, part_: usize) []const u8 {
        return std.mem.span(c.cz_tree_name(t.p, part_));
    }
    pub fn item(t: Tree, i: usize) struct { part: usize, at: m.Place, group: ?usize } {
        var p: m.Place = .{};
        var g: i32 = -1;
        const n = c.cz_tree_item(t.p, i, &p.m, &g);
        return .{ .part = n, .at = p, .group = if (g < 0) null else @intCast(g) };
    }
    pub fn groups(t: Tree) usize {
        return c.cz_tree_groups(t.p);
    }
    pub fn group(t: Tree, i: usize) struct { name: []const u8, parent: ?usize } {
        var g: i32 = -1;
        const own = c.cz_tree_group(t.p, i, &g);
        return .{ .name = std.mem.span(own), .parent = if (g < 0) null else @intCast(g) };
    }
    pub fn part(t: Tree, i: usize, feature: u32) Error!*Shape {
        return Shape.of(c.cz_tree_part(t.p, i, feature));
    }
    pub fn whole(t: Tree, feature: u32) Error!*Shape {
        return Shape.of(c.cz_tree_whole(t.p, feature));
    }
    pub fn write(a: std.mem.Allocator, shapes: []const *Shape, names: []const [*:0]const u8, all: []const Item, sets: []const Set, title: [:0]const u8) Error![]u8 {
        const p = try Shape.raw(a, shapes);
        defer a.free(p);
        var out: Out = .{ .a = a };
        errdefer out.list.deinit(a);
        if (c.cz_tree_write(p.ptr, @ptrCast(names.ptr), p.len, all.ptr, all.len, sets.ptr, sets.len, title.ptr, Out.write, &out) == 0) return error.Kernel;
        return out.list.toOwnedSlice(a) catch error.Kernel;
    }
};

const Out = struct {
    a: std.mem.Allocator,
    list: std.ArrayListUnmanaged(u8) = .empty,
    fn write(ctx: ?*anyopaque, p: [*c]const u8, n: usize) callconv(.c) c_int {
        const o: *Out = @ptrCast(@alignCast(ctx.?));
        o.list.appendSlice(o.a, p[0..n]) catch return 0;
        return 1;
    }
};

pub fn fineTriangles(f: *const Fine) usize {
    return c.cz_fine_triangles(f);
}
pub fn spanOf(p: *allowzero const Part, e: Edge, i: usize) [2]usize {
    if (p.spans == null) return .{ @intCast(e.first), @intCast(e.count) };
    return .{ @intCast(p.spans[i * 2]), @intCast(p.spans[i * 2 + 1]) };
}
fn world(p: *allowzero const Part, q: m.V3) m.V3 {
    return if (p.placed != 0) (m.Place{ .m = p.at }).at(q) else q;
}
pub fn pointOf(p: *allowzero const Part, i: usize) m.V3 {
    return world(p, .{ p.points[i * 3], p.points[i * 3 + 1], p.points[i * 3 + 2] });
}
pub fn lineOf(g: *const Mesh, e: Edge, i: usize) m.V3 {
    const p = &g.parts[@intCast(e.part)];
    const at = @as(usize, @intCast(e.first)) + i;
    return world(p, .{ p.lines[at * 3], p.lines[at * 3 + 1], p.lines[at * 3 + 2] });
}

pub const Path = struct {
    p: Part,
    first: usize,
    count: usize,

    pub fn of(p: Part, e: Edge, i: usize) Path {
        const s = spanOf(&p, e, i - p.first_edge);
        return .{ .p = p, .first = s[0], .count = s[1] };
    }
    pub fn at(l: Path, i: usize) m.V3 {
        const q = l.p.lines[(l.first + i) * 3 ..];
        return world(&l.p, .{ q[0], q[1], q[2] });
    }
};
pub fn middleOf(g: *const Mesh, i: usize) m.V3 {
    const e = g.edges[i];
    const n: usize = @intCast(e.count);
    if (e.kind == c.CZ_CIRCLE and m.len(lineOf(g, e, 0) - lineOf(g, e, n - 1)) < 1e-4) return e.center;
    if (n % 2 == 1) return lineOf(g, e, n / 2);
    return m.scale(lineOf(g, e, n / 2 - 1) + lineOf(g, e, n / 2), 0.5);
}
pub fn partOf(g: *const Mesh, face: usize) usize {
    var i = g.part_count;
    while (i > 1 and g.parts[i - 1].first_face > face) i -= 1;
    return i - 1;
}

pub const Triangle = struct { p: [3]m.V3, face: usize };
pub const Triangles = struct {
    g: *const Mesh,
    part: usize = 0,
    at: usize = 0,

    pub fn next(t: *Triangles) ?Triangle {
        while (t.part < t.g.part_count) {
            const p: *const Part = @ptrCast(&t.g.parts[t.part]);
            if (t.at == p.triangles) {
                t.part += 1;
                t.at = 0;
                continue;
            }
            defer t.at += 1;
            var o: Triangle = .{ .p = undefined, .face = p.first_face + p.owners[t.at] };
            for (&o.p, 0..) |*q, k| q.* = pointOf(p, p.indices[t.at * 3 + k]);
            return o;
        }
        return null;
    }
};
pub fn triangles(g: *const Mesh) Triangles {
    return .{ .g = g };
}
