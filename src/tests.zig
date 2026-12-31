const std = @import("std");
const m = @import("math.zig");
const k = @import("kernel.zig");
const sk = @import("sketch.zig");
const doc = @import("doc.zig");
const project = @import("project.zig");
const letters = @import("letters.zig");
const meshes = @import("meshes.zig");
const t = std.testing;

comptime {
    _ = m;
    _ = sk;
    _ = @import("render.zig");
    _ = @import("pump.zig");
    _ = @import("settings.zig");
    _ = @import("touchpad.zig");
    _ = @import("library.zig");
    _ = @import("drawing.zig");
    _ = @import("solver.zig");
    _ = @import("shaping.zig");
    _ = @import("thread.zig");
    _ = @import("names.zig");
    _ = @import("trials.zig");
}

const ground: doc.Plane = .{ .o = .{ 0, 0, 0 }, .x = .{ 1, 0, 0 }, .n = .{ 0, 0, 1 } };

fn block(d: *doc.Doc, w: f64, h: f64, z: f64) !void {
    const s = try d.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{.{ .rect = .{ .a = .{ 0, 0 }, .b = .{ w, h } } }} } });
    _ = try d.add(null, .{ .extrude = .{ .sketch = d.features[s].id, .picks = &.{.{ w / 2, h / 2 }}, .distance = z } });
}
fn topOf(d: *doc.Doc) !struct { doc.FaceRef, m.Frame } {
    const g = try d.solid().?.mesh();
    var best: usize = 0;
    for (g.faces[0..g.face_count], 0..) |f, i| if (f.kind == k.c.CZ_PLANE and f.normal[2] > 0.99 and (g.faces[best].normal[2] < 0.99 or f.point[2] > g.faces[best].point[2])) {
        best = i;
    };
    return .{ doc.refOf(g, best), m.Frame.on(g.faces[best].point, g.faces[best].normal) };
}
fn volume(d: *doc.Doc) !f64 {
    const p = try d.solid().?.measure();
    try t.expect(p.valid != 0);
    return p.volume;
}
fn fine(d: *doc.Doc) !void {
    for (d.features) |f| if (f.problem.len > 0) {
        std.debug.print("{s}: {s}\n", .{ f.name, f.problem });
        return error.Feature;
    };
}

test "block, hole, change, undo, save, load" {
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 40, 30, 10);
    try fine(&d);
    try t.expectApproxEqRel(12000, try volume(&d), 1e-9);
    const top = try topOf(&d);
    const at = try d.add(null, .{ .hole = .{ .plane = doc.Plane.of(top[1], top[0]), .points = &.{ .{ 10, 10 }, .{ 30, 20 } }, .diameter = 5 } });
    try fine(&d);
    const drilled = 12000 - 2 * std.math.pi * 6.25 * 10;
    try t.expectApproxEqRel(drilled, try volume(&d), 1e-6);

    var e = d.features[1].kind;
    e.extrude.distance = 25;
    try d.set(1, e);
    try fine(&d);
    try t.expectApproxEqRel(30000 - 2 * std.math.pi * 6.25 * 25, try volume(&d), 1e-6);
    try t.expectApproxEqAbs(25, d.features[at].frame.o[2], 1e-9);
    try t.expect(d.step(true));
    try t.expectApproxEqRel(drilled, try volume(&d), 1e-6);
    try t.expect(d.step(false));

    var p = try project.Project.init(t.allocator);
    defer p.deinit();
    _ = try p.addPart("Block", try d.clone(t.allocator), .{}, null);
    const text = try p.save(t.allocator);
    defer t.allocator.free(text);
    var l = try project.Project.load(t.allocator, text);
    defer l.deinit();
    const same = l.of(l.state.parts[1].id);
    try fine(same);
    try t.expectApproxEqRel(try volume(&d), try volume(same), 1e-9);
}

test "crossing shapes make separate areas" {
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    const s = try d.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{ .{ .circle = .{ .c = .{ 0, 0 }, .r = 10 } }, .{ .circle = .{ .c = .{ 10, 0 }, .r = 10 } }, .{ .circle = .{ .c = .{ -4, 0 }, .r = 2 } } } } });
    const g = try d.features[s].regions.?.mesh();
    try t.expectEqual(4, g.face_count);
    const id = d.features[s].id;
    _ = try d.add(null, .{ .extrude = .{ .sketch = id, .picks = &.{.{ 5, 0 }}, .distance = 1 } });
    try fine(&d);
    const lens = 100 * (2 * std.math.pi / 3.0 - @sqrt(3.0) / 2.0);
    try t.expectApproxEqRel(lens, try volume(&d), 1e-6);
}

test "slot cut, face pull, drill heads" {
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 40, 30, 10);
    const top = try topOf(&d);
    const s = try d.add(null, .{ .sketch = .{ .plane = doc.Plane.of(top[1], top[0]), .entities = &.{.{ .slot = .{ .a = .{ 10, 10 }, .b = .{ 20, 10 }, .r = 3 } }} } });
    _ = try d.add(null, .{ .extrude = .{ .sketch = d.features[s].id, .picks = &.{.{ 15, 10 }}, .distance = -4, .op = .cut } });
    try fine(&d);
    const slot = (10 * 6 + std.math.pi * 9) * 4.0;
    try t.expectApproxEqRel(12000 - slot, try volume(&d), 1e-6);
    const now = try topOf(&d);
    _ = try d.add(null, .{ .extrude = .{ .face = now[0], .distance = 5 } });
    try fine(&d);
    try t.expectApproxEqRel(18000 - slot * 2.25, try volume(&d), 1e-6);
    const last = try topOf(&d);
    const was = try volume(&d);
    _ = try d.add(null, .{ .hole = .{ .plane = doc.Plane.of(last[1], last[0]), .points = &.{.{ 33, 22 }}, .diameter = 4, .head = 8, .head_depth = 3 } });
    try fine(&d);
    try t.expectApproxEqRel(was - std.math.pi * (4 * 12 + 16 * 3.0), try volume(&d), 1e-6);
}

fn faceAt(g: *const k.Mesh, p: m.V3) usize {
    var best: usize = 0;
    for (g.faces[0..g.face_count], 0..) |f, i| if (m.len(@as(m.V3, f.center) - p) < m.len(@as(m.V3, g.faces[best].center) - p)) {
        best = i;
    };
    return best;
}

test "extrude to a face: opposite, slanted, round" {
    const pi = std.math.pi;
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 40, 30, 10);
    const top = try topOf(&d);
    const s = try d.add(null, .{ .sketch = .{ .plane = doc.Plane.of(top[1], top[0]), .entities = &.{.{ .circle = .{ .c = .{ 20, 15 }, .r = 3 } }} } });
    const id = d.features[s].id;
    const picks = [_][2]f64{.{ 20, 15 }};
    var g = try d.solid().?.mesh();
    const under = faceAt(g, .{ 20, 15, 0 });
    const cut = try d.add(null, .{ .extrude = .{ .sketch = id, .picks = &picks, .op = .cut, .to = .{ .face = doc.refOf(g, under), .point = .{ 20, 15, 0 } } } });
    try fine(&d);
    try t.expectApproxEqRel(12000 - pi * 90, try volume(&d), 1e-6);
    var e = d.features[1].kind;
    e.extrude.distance = 25;
    try d.set(1, e);
    try fine(&d);
    try t.expectApproxEqRel(30000 - pi * 225, try volume(&d), 1e-6);
    try t.expect(d.step(true));
    _ = cut;

    const wedge: doc.Plane = .{ .o = .{ 0, 0, 0 }, .x = .{ 1, 0, 0 }, .n = .{ 0, -1, 0 } };
    var w = try doc.Doc.init(t.allocator);
    defer w.deinit();
    const o = try w.add(null, .{ .sketch = .{ .plane = wedge, .entities = &.{ .{ .line = .{ .a = .{ 0, 0 }, .b = .{ 40, 0 } } }, .{ .line = .{ .a = .{ 40, 0 }, .b = .{ 40, 20 } } }, .{ .line = .{ .a = .{ 40, 20 }, .b = .{ 0, 10 } } }, .{ .line = .{ .a = .{ 0, 10 }, .b = .{ 0, 0 } } } } } });
    _ = try w.add(null, .{ .extrude = .{ .sketch = w.features[o].id, .picks = &.{.{ 20, 5 }}, .distance = 20, .both = true } });
    try fine(&w);
    try t.expectApproxEqRel(24000, try volume(&w), 1e-6);
    const c = try w.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{.{ .circle = .{ .c = .{ 20, 0 }, .r = 3 } }} } });
    g = try w.solid().?.mesh();
    const slope = faceAt(g, .{ 20, 0, 15 });
    _ = try w.add(null, .{ .extrude = .{ .sketch = w.features[c].id, .picks = &.{.{ 20, 0 }}, .op = .cut, .to = .{ .face = doc.refOf(g, slope), .point = .{ 20, 0, 15 } } } });
    try fine(&w);
    try t.expectApproxEqRel(24000 - pi * 9 * 15, try volume(&w), 1e-6);

    var r = try doc.Doc.init(t.allocator);
    defer r.deinit();
    const bar = try r.add(null, .{ .sketch = .{ .plane = wedge, .entities = &.{.{ .circle = .{ .c = .{ 0, 20 }, .r = 10 } }} } });
    _ = try r.add(null, .{ .extrude = .{ .sketch = r.features[bar].id, .picks = &.{.{ 0, 20 }}, .distance = 20, .both = true } });
    const foot = try r.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{.{ .rect = .{ .a = .{ -5, -5 }, .b = .{ 5, 5 } } }} } });
    g = try r.solid().?.mesh();
    const round = for (g.faces[0..g.face_count], 0..) |f, i| {
        if (f.kind == k.c.CZ_CYLINDER) break i;
    } else unreachable;
    const before = try volume(&r);
    const area = 200 - (25 * @sqrt(3.0) + 100 * pi / 6.0);
    _ = try r.add(null, .{ .extrude = .{ .sketch = r.features[foot].id, .picks = &.{.{ 0, 0 }}, .to = .{ .face = doc.refOf(g, round), .point = .{ 0, 0, 10 } } } });
    try fine(&r);
    try t.expectApproxEqRel(before + area * 10, try volume(&r), 1e-5);
    var far = r.features[3].kind;
    far.extrude.to.?.point = .{ 0, 0, 30 };
    try r.set(3, far);
    try fine(&r);
    try t.expectApproxEqRel(before + area * 10, try volume(&r), 1e-5);
}

var left_out: usize = 0;
test "STL: detail, and the volume" {
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 40, 30, 10);
    var last: usize = 0;
    for (k.details) |detail| {
        const plain = try d.solid().?.toStl(t.allocator, detail);
        defer t.allocator.free(plain);
        try t.expectEqual(84 + 12 * 50, plain.len);
    }
    _ = try d.add(null, .{ .hole = .{ .plane = .{ .o = .{ 0, 0, 10 }, .x = .{ 1, 0, 0 }, .n = .{ 0, 0, 1 } }, .points = &.{.{ 20, 15 }}, .diameter = 12 } });
    try fine(&d);
    const real = try volume(&d);
    for (k.details) |detail| {
        const stl = try d.solid().?.toStl(t.allocator, detail);
        defer t.allocator.free(stl);
        try t.expect(stl.len > last);
        last = stl.len;
        const count = std.mem.readInt(u32, stl[80..84], .little);
        try t.expectEqual(84 + 50 * @as(usize, count), stl.len);
        var all: f64 = 0;
        for (0..count) |i| {
            var p: [3]m.V3 = undefined;
            for (&p, 1..) |*q, n| for (0..3) |j| {
                q[j] = @as(f32, @bitCast(std.mem.readInt(u32, stl[84 + i * 50 + n * 12 + j * 4 ..][0..4], .little)));
            };
            all += m.dot(p[0], m.cross(p[1], p[2])) / 6;
        }
        try t.expect(@abs(all - real) < detail.within * std.math.pi * 12 * 10);
    }
}

test "only the solid that is touched changes" {
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    const s = try d.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{ .{ .rect = .{ .a = .{ 0, 0 }, .b = .{ 10, 10 } } }, .{ .rect = .{ .a = .{ 50, 0 }, .b = .{ 60, 10 } } } } } });
    _ = try d.add(null, .{ .extrude = .{ .sketch = d.features[s].id, .picks = &.{ .{ 5, 5 }, .{ 55, 5 } }, .distance = 10 } });
    const was = try d.solid().?.mesh();
    try t.expectEqual(2, was.part_count);
    _ = try d.add(null, .{ .hole = .{ .plane = .{ .o = .{ 0, 0, 10 }, .x = .{ 1, 0, 0 }, .n = .{ 0, 0, 1 } }, .points = &.{.{ 5, 5 }}, .diameter = 4 } });
    try fine(&d);
    const now = try d.solid().?.mesh();
    try t.expectEqual(2, now.part_count);
    try t.expectEqual(was.parts[1].points, now.parts[0].points);
    try t.expectApproxEqRel(2000 - std.math.pi * 40, try volume(&d), 1e-6);
}

test "colors are kept by changes and by STEP" {
    const file = std.posix.getenv("CADZ_COLORED") orelse return error.SkipZigTest;
    const data = try std.fs.cwd().readFileAlloc(t.allocator, file, 1 << 28);
    defer t.allocator.free(data);
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    _ = try d.add("a", .{ .import = .{ .file = "a", .data = data } });
    const g = try d.solid().?.mesh();
    const color = g.faces[0].color;
    const top = try topOf(&d);
    _ = try d.add(null, .{ .hole = .{ .plane = doc.Plane.of(top[1], top[0]), .points = &.{middleOf(g, top[1], faceAt(g, top[0].at))}, .diameter = 1, .depth = 1 } });
    try fine(&d);
    const step = try d.solid().?.toStep(t.allocator, "a");
    defer t.allocator.free(step);
    var back = try doc.Doc.init(t.allocator);
    defer back.deinit();
    _ = try back.add("b", .{ .import = .{ .file = "b", .data = step } });
    for ([_]*doc.Doc{ &d, &back }) |x| {
        const q = try x.solid().?.mesh();
        for (q.faces[0..q.face_count]) |f| {
            try t.expect(f.look & k.c.CZ_COLORED != 0);
            try t.expectEqual(color, f.color);
            try t.expectEqualStrings(std.mem.span(g.faces[0].material), std.mem.span(f.material));
        }
    }
}

test "a lost face is told, not a crash" {
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 10, 10, 10);
    const top = try topOf(&d);
    _ = try d.add(null, .{ .hole = .{ .plane = doc.Plane.of(top[1], .{ .name = 999, .at = .{ 0, 0, 0 } }), .points = &.{.{ 5, 5 }} } });
    try t.expect(d.features[2].problem.len > 0);
    try t.expectApproxEqRel(1000, try volume(&d), 1e-9);
    try t.expectError(error.BadFile, project.Project.load(t.allocator, "{}"));
    try t.expectError(error.BadFile, project.Project.load(t.allocator, "{\"cadz\": 1}"));
    try t.expectError(error.Newer, project.Project.load(t.allocator, "{\"cadz\": 3}"));
}

fn middleOf(g: *const k.Mesh, f: m.Frame, face: usize) [2]f64 {
    var best: m.V2 = .{ 0, 0 };
    var size: f64 = 0;
    var it = k.triangles(g);
    while (it.next()) |x| if (x.face == face) {
        const p = f.of(x.p[0]);
        const q = f.of(x.p[1]);
        const r = f.of(x.p[2]);
        const a = q - p;
        const b = r - p;
        const s = @abs(a[0] * b[1] - a[1] * b[0]);
        if (s > size) {
            size = s;
            best = m.scale2(p + q + r, 1.0 / 3.0);
        }
    };
    return best;
}

test "drill, extrude, and cut real parts (CADZ_PARTS=folder, CADZ_PART=name)" {
    const folder = std.posix.getenv("CADZ_PARTS") orelse return error.SkipZigTest;
    var dir = try std.fs.cwd().openDir(folder, .{ .iterate = true });
    defer dir.close();
    var it = dir.iterate();
    var bad: usize = 0;
    while (try it.next()) |f| if (std.mem.endsWith(u8, f.name, ".step") and std.mem.startsWith(u8, f.name, std.posix.getenv("CADZ_PART") orelse "")) {
        var timer = try std.time.Timer.start();
        work(dir, f.name) catch |e| {
            bad += 1;
            std.debug.print("{s}: {s}\n", .{ f.name, @errorName(e) });
            continue;
        };
        std.debug.print("{s}: ok, {d} ms\n", .{ f.name, timer.read() / std.time.ns_per_ms });
    };
    try t.expectEqual(0, bad);
}

fn threadAndText(d: *doc.Doc) !void {
    const thread = @import("thread.zig");
    @import("basicz").picture.own = .{ @embedFile("mono"), @embedFile("sans") };
    const g = try d.solid().?.mesh();
    var refs: [4]doc.FaceRef = undefined;
    var pitch: [4]f64 = undefined;
    var n: usize = 0;
    var flat: usize = 0;
    for (g.faces[0..g.face_count], 0..) |f, i| {
        if (f.kind == k.c.CZ_PLANE and (g.faces[flat].kind != k.c.CZ_PLANE or f.area > g.faces[flat].area)) flat = i;
        if (n == refs.len or f.kind != k.c.CZ_CYLINDER or f.radius < 1 or f.radius > 8) continue;
        const q = thread.nearest(f.radius * 2, doc.hollow(g, i)).pitch;
        if (f.area < 2 * std.math.pi * f.radius * q * 4) continue;
        refs[n] = doc.refOf(g, i);
        pitch[n] = q;
        n += 1;
    }
    const f = m.Frame.on(g.faces[flat].point, g.faces[flat].normal);
    const plane = doc.Plane.of(f, doc.refOf(g, flat));
    const at = middleOf(g, f, flat);
    for (refs[0..n], pitch[0..n]) |r, q| {
        const was = try volume(d);
        const i = try d.add(null, .{ .thread = .{ .faces = &.{r}, .pitch = q } });
        if (d.features[i].problem.len > 0) std.debug.print("  thread: {s}\n", .{d.features[i].problem}) else {
            const now = try volume(d);
            std.debug.print("  thread, pitch {d}: {d:.1}\n", .{ q, was - now });
            if (now >= was) return error.Thread;
        }
        try t.expect(d.step(true));
    }
    for ([_]k.Op{ .cut, .join }) |op| {
        const was = try volume(d);
        _ = try d.add(null, .{ .text = .{ .plane = plane, .at = at, .words = "R&8", .size = 3, .depth = 0.4, .turn = 15, .op = op } });
        try fine(d);
        if ((try volume(d) < was) != (op == .cut)) return error.Text;
        try t.expect(d.step(true));
    }
}
fn work(dir: std.fs.Dir, name: []const u8) !void {
    const data = try dir.readFileAlloc(t.allocator, name, 1 << 28);
    defer t.allocator.free(data);
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    _ = try d.add(name, .{ .import = .{ .file = name, .data = data } });
    try fine(&d);
    try threadAndText(&d);
    var used = [_]u64{0} ** 3;
    for (&used, 0..) |*u, n| {
        const g = try d.solid().?.mesh();
        var i: usize = g.face_count;
        for (g.faces[0..g.face_count], 0..) |f, j| if (f.kind == k.c.CZ_PLANE and std.mem.indexOfScalar(u64, used[0..n], f.name) == null and (i == g.face_count or f.area > g.faces[i].area)) {
            i = j;
        };
        u.* = g.faces[i].name;
        const f = m.Frame.on(g.faces[i].point, g.faces[i].normal);
        const plane = doc.Plane.of(f, doc.refOf(g, i));
        const at = middleOf(g, f, i);
        const far = m.len(@as(m.V3, g.hi) - @as(m.V3, g.lo));

        var was = try volume(&d);
        const s = try d.add(null, .{ .sketch = .{ .plane = plane, .entities = &.{.{ .circle = .{ .c = at, .r = 2 } }} } });
        _ = try d.add(null, .{ .extrude = .{ .sketch = d.features[s].id, .picks = &.{at}, .distance = 5 } });
        try fine(&d);
        var now = try volume(&d);
        if (now <= was or now > was + std.math.pi * 20 + 0.05) {
            std.debug.print("boss {d} -> {d}: {d}\n", .{ was, now, now - was });
            return error.Boss;
        }
        was = now;
        _ = try d.add(null, .{ .extrude = .{ .sketch = d.features[s].id, .picks = &.{at}, .distance = -1.5, .op = .cut } });
        try fine(&d);
        now = try volume(&d);
        if (now >= was or now < was - std.math.pi * 6 - 0.05) return error.Cut;
        was = now;
        _ = try d.add(null, .{ .hole = .{ .plane = plane, .points = &.{at}, .diameter = 1.6, .head = 3, .head_depth = 1 } });
        try fine(&d);
        now = try volume(&d);
        if (now >= was) return error.Hole;
        if (was - now > std.math.pi * 0.64 * far + 10) return error.HoleTooBig;
    }
    const v = try volume(&d);
    var e = d.features[2].kind;
    e.extrude.distance = 7;
    try d.set(2, e);
    try fine(&d);
    try t.expect(d.step(true));
    try t.expectApproxEqRel(v, try volume(&d), 1e-6);

    const step = try d.solid().?.toStep(t.allocator, "part");
    defer t.allocator.free(step);
    var back = try doc.Doc.init(t.allocator);
    defer back.deinit();
    _ = try back.add(name, .{ .import = .{ .file = name, .data = step } });
    try fine(&back);
    try t.expectApproxEqRel(v, try volume(&back), 1e-4);
}

fn near(p: m.V3) FaceAt {
    return .{ .p = p };
}
const FaceAt = struct {
    p: m.V3,
    fn of(q: FaceAt, d: *doc.Doc) !doc.FaceRef {
        const g = try d.solid().?.mesh();
        return doc.refOf(g, faceAt(g, q.p));
    }
};
fn edgeNear(d: *doc.Doc, p: m.V3) !doc.EdgeRef {
    const g = try d.solid().?.mesh();
    var best: usize = 0;
    for (0..g.edge_count) |i| if (m.len(k.middleOf(g, i) - p) < m.len(k.middleOf(g, best) - p)) {
        best = i;
    };
    return doc.edgeRef(g, best);
}
fn planeAt(o: m.V3, n: m.V3) doc.Plane {
    return doc.Plane.of(m.Frame.on(o, n), null);
}
fn bodies(d: *doc.Doc, n: usize) !void {
    try t.expectEqual(n, (try d.solid().?.mesh()).part_count);
}
fn is(d: *doc.Doc, v: f64) !void {
    try fine(d);
    try t.expectApproxEqRel(v, try volume(d), 1e-5);
}

test "revolve, whole and in part" {
    const pi = std.math.pi;
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    const s = try d.add(null, .{ .sketch = .{ .plane = planeAt(.{ 0, 0, 0 }, .{ 0, -1, 0 }), .entities = &.{ .{ .rect = .{ .a = .{ 5, 0 }, .b = .{ 10, 20 } } }, .{ .line = .{ .a = .{ 0, 0 }, .b = .{ 0, 30 } } } } } });
    const id = d.features[s].id;
    const r = try d.add(null, .{ .revolve = .{ .sketch = id, .picks = &.{.{ 7, 5 }}, .axis = .{ .line = .{ .sketch = id, .at = .{ 0, 15 } } } } });
    try is(&d, pi * 75 * 20);
    var e = d.features[r].kind;
    e.revolve.angle = 90;
    try d.set(r, e);
    try is(&d, pi * 75 * 5);
    e.revolve.both = true;
    try d.set(r, e);
    try is(&d, pi * 75 * 5);
    e.revolve.axis = .{ .o = .{ 7, 0, 0 } };
    try d.set(r, e);
    try t.expect(d.features[r].problem.len > 0);
}

test "fillet and chamfer: edges, faces, after a change" {
    const pi = std.math.pi;
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 40, 30, 10);
    const f = try d.add(null, .{ .fillet = .{ .edges = &.{try edgeNear(&d, .{ 0, 0, 5 })}, .size = 4 } });
    try is(&d, 12000 - (16 - pi * 4) * 10);
    var e = d.features[1].kind;
    e.extrude.distance = 25;
    try d.set(1, e);
    try is(&d, 30000 - (16 - pi * 4) * 25);
    try t.expect(d.step(true));
    var c = d.features[f].kind;
    c.fillet.chamfer = true;
    try d.set(f, c);
    try is(&d, 12000 - 8 * 10);
    try d.set(f, .{ .fillet = .{ .faces = &.{(try topOf(&d))[0]}, .size = 2, .chamfer = true } });
    try is(&d, 12000 - 2 * 140 + 4 * 8.0 / 3.0);
    c.fillet.size = 100;
    try d.set(f, c);
    try t.expect(d.features[f].problem.len > 0);
}

fn drawnBadly(s: *k.Shape) !usize {
    const g = try s.mesh();
    const areas = try t.allocator.alloc(f64, g.face_count);
    defer t.allocator.free(areas);
    @memset(areas, 0);
    var all = k.triangles(g);
    while (all.next()) |q| areas[q.face] += m.len(m.cross(q.p[1] - q.p[0], q.p[2] - q.p[0])) / 2;
    var n: usize = 0;
    for (areas, 0..) |v, i| n += @intFromBool(@abs(v - s.area(i)) > 0.02 + 0.03 * s.area(i));
    return n;
}

test "drawing that was stopped starts over" {
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 40, 30, 10);
    const s = d.solid().?;
    _ = try s.mesh();
    const later = struct {
        fn later(us: u64) void {
            std.time.sleep(us * std.time.ns_per_us);
            k.stop();
        }
    }.later;
    var stopped: usize = 0;
    for (0..80) |i| {
        const round = try s.fillet(&.{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11 }, 2 + 0.01 * @as(f64, @floatFromInt(i)), false, 9);
        defer round.drop();
        const h = try std.Thread.spawn(.{}, later, .{i * 40});
        if (round.mesh()) |_| {} else |_| stopped += 1;
        h.join();
        k.begin();
        try t.expectEqual(0, try drawnBadly(round));
    }
    try t.expect(stopped > 0);
}

test "sweeps: wires, bends, corners, rings, shapes away from the path" {
    const E = @import("sketch.zig").Entity;
    const pi = std.math.pi;
    const Case = struct { []const E, f64, bool };
    const bend = [_]E{ .{ .arc = .{ .c = .{ 10, 0 }, .r = 10, .from = pi / 2.0, .to = pi } }, .{ .arc = .{ .c = .{ 10, 20 }, .r = 10, .from = -pi / 2.0, .to = 0 } } };
    for ([_]Case{
        .{ &.{.{ .line = .{ .a = .{ 0, 0 }, .b = .{ 30, 0 } } }}, 30, true },
        .{ &bend, 10 * pi, true },
        .{ &.{ .{ .line = .{ .a = .{ 0, 0 }, .b = .{ 30, 0 } } }, .{ .line = .{ .a = .{ 30, 0 }, .b = .{ 30, 25 } } } }, 55, true },
        .{ &.{ .{ .line = .{ .a = .{ 0, 0 }, .b = .{ 30, 0 } } }, .{ .line = .{ .a = .{ 30, 0 }, .b = .{ 10, 15 } } } }, 55, true },
        .{ &.{.{ .circle = .{ .c = .{ 0, 0 }, .r = 10 } }}, 20 * pi, true },
        .{ &.{ .{ .arc = .{ .c = .{ 10, 0 }, .r = 10, .from = pi / 2.0, .to = pi } }, .{ .arc = .{ .c = .{ 10, 5 }, .r = 5, .from = 0, .to = pi / 2.0 } } }, 0, false },
        .{ &.{.{ .arc = .{ .c = .{ 0, 0 }, .r = 0.6, .from = 0, .to = 3 } }}, 0, false },
    }, 0..) |case, n| {
        var d = try doc.Doc.init(t.allocator);
        defer d.deinit();
        const path = try d.add(null, .{ .sketch = .{ .plane = ground, .entities = case[0] } });
        const id = d.features[path].id;
        const wire = try d.add(null, .{ .sweep = .{ .path = id, .round = 2 } });
        errdefer std.debug.print("case {d}: {s}\n", .{ n, d.features[wire].problem });
        if (case[1] == 0) {
            if (n == 6) try t.expect(d.features[wire].problem.len > 0);
            continue;
        }
        try t.expectEqualStrings("", d.features[wire].problem);
        try t.expectApproxEqRel(pi * case[1], try volume(&d), 0.03);
        var o = try doc.Doc.init(t.allocator);
        defer o.deinit();
        const side: doc.Plane = .{ .o = .{ 0, 0, 0 }, .x = .{ 1, 0, 0 }, .n = .{ 0, 1, 0 } };
        const shape = try o.add(null, .{ .sketch = .{ .plane = side, .entities = &.{.{ .circle = .{ .c = .{ -7, 9 }, .r = 1 } }} } });
        const way = try o.add(null, .{ .sketch = .{ .plane = ground, .entities = case[0] } });
        const s = try o.add(null, .{ .sweep = .{ .sketch = o.features[shape].id, .picks = &.{.{ -7, 9 }}, .path = o.features[way].id, .onto = true } });
        errdefer std.debug.print("shape {d}: {s}\n", .{ n, o.features[s].problem });
        try t.expectEqualStrings("", o.features[s].problem);
        try t.expectApproxEqRel(pi * case[1], try volume(&o), 0.03);
    }
}

test "a threaded screw repeated around another axis" {
    if (std.posix.getenv("CADZ_SCREW") == null) return error.SkipZigTest;
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    const o = try d.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{.{ .circle = .{ .c = .{ 0, 0 }, .r = 1.5 } }} } });
    _ = try d.add(null, .{ .extrude = .{ .sketch = d.features[o].id, .picks = &.{.{ 0, 0 }}, .distance = 10 } });
    const h = try d.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{.{ .circle = .{ .c = .{ 0, 0 }, .r = 2.75 } }} } });
    _ = try d.add(null, .{ .extrude = .{ .sketch = d.features[h].id, .picks = &.{.{ 0, 0 }}, .distance = -3 } });
    const g = try d.solid().?.mesh();
    const side = for (g.faces[0..g.face_count], 0..) |f, i| {
        if (f.kind == k.c.CZ_CYLINDER and @abs(f.radius - 1.5) < 1e-6) break i;
    } else return error.NoFace;
    const n = try d.add(null, .{ .thread = .{ .faces = &.{doc.refOf(g, side)}, .pitch = 0.5 } });
    try t.expectEqualStrings("", d.features[n].problem);
    const away = std.fmt.parseFloat(f64, std.posix.getenv("CADZ_SCREW").?) catch 0;
    const body = doc.refOf(try d.solid().?.mesh(), 0);
    var clock = try std.time.Timer.start();
    const p = try d.add(null, .{ .pattern = .{ .bodies = &.{body}, .round = true, .axis = .{ .o = .{ 0, 0, away }, .d = .{ 1, 0, 0 } }, .count = 6 } });
    std.debug.print("{d} ms, {d} bodies, {s}\n", .{ clock.read() / 1000000, d.bodyCount(), d.features[p].problem });
}

test "the wheel and the mouse turn the view freely" {
    const Camera = @import("render.zig").Camera;
    var c: Camera = .{ .yaw = 0, .pitch = 0 };
    const same = struct {
        fn same(a: m.V3, b: m.V3) !void {
            try t.expect(m.len(a - b) < 1e-9);
        }
    }.same;
    for ([_][2]m.V3{ .{ .{ 1, 0, 0 }, .{ 0, 0, 1 } }, .{ .{ 0, 0, 1 }, .{ -1, 0, 0 } }, .{ .{ 0, 1, 0 }, .{ -1, 0, 0 } }, .{ .{ 0, 1, 1 }, .{ -1, 0, 0 } }, .{ .{ 0, 0, 1 }, .{ -1, 0, 0 } } }) |q| {
        const was = c;
        c = c.seenFrom(q[0]);
        try same(c.back(), m.unit(q[0]));
        try same(c.up(), q[1]);
        try same(was.between(c, 0).right(), was.right());
        try same(was.between(c, 1).up(), c.up());
    }
    c = .{};
    try same((Camera{}).seenFrom(.{ 0, 0, 1 }).up(), .{ 0, 1, 0 });
    var d = c;
    for (0..90) |_| d = d.rotated(d.right(), std.math.tau / 90.0);
    try same(d.back(), c.back());
    try same(d.up(), c.up());
    d = c.rotated(c.up(), 0.3).rotated(c.back(), 0.7);
    const f: m.Frame = .{ .x = d.right(), .n = d.back() };
    try same(c.facing(f).up(), d.up());
}

test "a face of a plain box is tilted without choosing a plane" {
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 40, 30, 10);
    const f = try d.add(null, .{ .tilt = .{ .faces = &.{try near(.{ 40, 15, 5 }).of(&d)}, .angle = 45 } });
    try t.expectEqualStrings("", d.features[f].problem);
    try is(&d, 12000 - 10 * 10 * 30 / 2);
    try d.set(f, .{ .tilt = .{ .faces = &.{(try topOf(&d))[0]}, .angle = 5 } });
    try t.expectEqualStrings("", d.features[f].problem);
}

test "tilt, shell, push and pull" {
    const pi = std.math.pi;
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 40, 30, 10);
    const f = try d.add(null, .{ .tilt = .{ .faces = &.{try near(.{ 40, 15, 5 }).of(&d)}, .plane = ground, .angle = 45 } });
    try fine(&d);
    try t.expectApproxEqRel(@abs(try volume(&d) - 12000), 0.5 * 100 * 30, 1e-6);
    try t.expect(d.step(true));
    _ = f;
    _ = try d.add(null, .{ .shell = .{ .faces = &.{(try topOf(&d))[0]}, .wall = 2 } });
    try is(&d, 12000 - 36 * 26 * 8);
    try t.expect(d.step(true));
    _ = try d.add(null, .{ .shell = .{ .body = (try topOf(&d))[0], .wall = 2 } });
    try is(&d, 12000 - 36 * 26 * 6);
    try t.expect(d.step(true));
    _ = try d.add(null, .{ .shell = .{ .faces = &.{(try topOf(&d))[0]}, .wall = 2, .outside = true } });
    try is(&d, 44 * 34 * 12 - 12000);
    try t.expect(d.step(true));
    const top = try topOf(&d);
    _ = try d.add(null, .{ .hole = .{ .plane = doc.Plane.of(top[1], top[0]), .points = &.{.{ 20, 15 }}, .diameter = 6 } });
    const wall = try near(.{ 20, 15, 5 }).of(&d);
    const p = try d.add(null, .{ .push = .{ .faces = &.{wall}, .distance = -1 } });
    try is(&d, 12000 - pi * 160);
    try d.set(p, .{ .push = .{ .faces = &.{wall}, .distance = 1 } });
    try is(&d, 12000 - pi * 40);
    try d.set(p, .{ .push = .{ .faces = &.{try near(.{ 40, 15, 5 }).of(&d)}, .distance = 5 } });
    try is(&d, 13500 - pi * 90);
}

test "split, combine, move, delete bodies" {
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 40, 30, 10);
    const s = try d.add(null, .{ .split = .{ .plane = planeAt(.{ 10, 0, 0 }, .{ 1, 0, 0 }) } });
    try is(&d, 12000);
    try bodies(&d, 2);
    const small = try near(.{ 0, 15, 5 }).of(&d);
    const large = try near(.{ 40, 15, 5 }).of(&d);
    const a = try d.add(null, .{ .move = .{ .bodies = &.{small}, .place = m.Place.moving(.{ 5, 0, 0 }) } });
    try is(&d, 12000);
    try d.set(a, .{ .combine = .{ .bodies = &.{large}, .tools = &.{small} } });
    try is(&d, 12000);
    try bodies(&d, 1);
    try d.set(a, .{ .move = .{ .bodies = &.{small}, .place = m.Place.moving(.{ 5, 0, 0 }), .copy = true } });
    try bodies(&d, 3);
    try is(&d, 15000);
    const c = try d.add(null, .{ .combine = .{ .bodies = &.{large}, .tools = &.{try near(.{ 5, 15, 5 }).of(&d)}, .op = .cut } });
    try is(&d, 9000 - 1500 + 3000);
    try d.set(c, .{ .remove = .{ .bodies = &.{large} } });
    try is(&d, 6000);
    try d.set(c, .{ .combine = .{ .bodies = &.{large}, .tools = &.{large} } });
    try t.expect(d.features[c].problem.len > 0);
    try d.set(s, .{ .split = .{ .plane = planeAt(.{ 10, 0, 0 }, .{ 1, 0, 0 }), .keep = .back } });
    try t.expectApproxEqRel(3000, (try d.features[s].solid.?.measure()).volume, 1e-6);
}

test "mirror and patterns: bodies and steps" {
    const pi = std.math.pi;
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 40, 30, 10);
    const body = try near(.{ 20, 0, 5 }).of(&d);
    const q = try d.add(null, .{ .mirror = .{ .bodies = &.{body}, .plane = planeAt(.{ 0, 0, 0 }, .{ 1, 0, 0 }) } });
    try is(&d, 24000);
    try bodies(&d, 1);
    try d.set(q, .{ .mirror = .{ .bodies = &.{body}, .plane = planeAt(.{ -5, 0, 0 }, .{ 1, 0, 0 }), .join = false } });
    try is(&d, 24000);
    try bodies(&d, 2);
    try t.expect(d.step(true));
    try t.expect(d.step(true));
    const top = try topOf(&d);
    const h = try d.add(null, .{ .hole = .{ .plane = doc.Plane.of(top[1], top[0]), .points = &.{.{ 5, 5 }}, .diameter = 4 } });
    const id = d.features[h].id;
    const p = try d.add(null, .{ .pattern = .{ .step = id, .count = 4, .gap = 10, .rows = 3, .row_gap = 10 } });
    try is(&d, 12000 - 12 * pi * 40);
    try d.set(p, .{ .pattern = .{ .step = id, .round = true, .count = 2, .axis = .{ .o = .{ 20, 15, 0 }, .d = .{ 0, 0, 1 } } } });
    try is(&d, 12000 - 2 * pi * 40);
    try d.set(p, .{ .mirror = .{ .step = id, .plane = planeAt(.{ 20, 0, 0 }, .{ 1, 0, 0 }) } });
    try is(&d, 12000 - 2 * pi * 40);
    try d.set(p, .{ .pattern = .{ .bodies = &.{body}, .count = 3, .gap = 50, .join = false } });
    try bodies(&d, 3);
    try is(&d, 3 * (12000 - pi * 40));
}

test "sweep and loft" {
    const pi = std.math.pi;
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    const a = try d.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{.{ .circle = .{ .c = .{ 0, 0 }, .r = 2 } }} } });
    const b = try d.add(null, .{ .sketch = .{ .plane = planeAt(.{ 0, 0, 0 }, .{ 0, -1, 0 }), .entities = &.{ .{ .line = .{ .a = .{ 0, 0 }, .b = .{ 0, 20 } } }, .{ .line = .{ .a = .{ 0, 20 }, .b = .{ 30, 20 } } } } } });
    _ = try d.add(null, .{ .sweep = .{ .sketch = d.features[a].id, .picks = &.{.{ 0, 0 }}, .path = d.features[b].id } });
    try is(&d, pi * 4 * 50);
    const up_ = sk.Entity{ .line = .{ .a = .{ 0, 0 }, .b = .{ 0, 40 } } };
    const bend = sk.Entity{ .arc = .{ .c = .{ 20, 40 }, .r = 20, .from = pi / 2.0, .to = pi } };
    for ([_][2]sk.Entity{ .{ up_, bend }, .{ bend, up_ } }) |both| {
        try d.set(b, .{ .sketch = .{ .plane = d.features[b].kind.sketch.plane, .entities = &both } });
        try is(&d, pi * 4 * (40 + 10 * pi));
        const at = try d.solid().?.measure();
        for ([_]f64{ -2, -2, 0, 20, 2, 62 }, [_]f64{ at.lo[0], at.lo[1], at.lo[2], at.hi[0], at.hi[1], at.hi[2] }) |should, v| try t.expectApproxEqAbs(should, v, 0.01);
    }

    var l = try doc.Doc.init(t.allocator);
    defer l.deinit();
    const low = try l.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{.{ .rect = .{ .a = .{ -10, -10 }, .b = .{ 10, 10 } } }} } });
    const datum = try l.add(null, .{ .datum = .{ .a = ground, .distance = 30 } });
    var up = planeAt(.{ 0, 0, 30 }, .{ 0, 0, 1 });
    up.datum = l.features[datum].id;
    const high = try l.add(null, .{ .sketch = .{ .plane = up, .entities = &.{.{ .rect = .{ .a = .{ -5, -5 }, .b = .{ 5, 5 } } }} } });
    const sections = [_]doc.Section{ .{ .sketch = l.features[low].id }, .{ .sketch = l.features[high].id } };
    _ = try l.add(null, .{ .loft = .{ .sections = &sections, .ruled = true } });
    try is(&l, 7000);
    try l.set(datum, .{ .datum = .{ .a = ground, .distance = 60 } });
    try is(&l, 14000);
}

test "planes: offset, angle, middle" {
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 40, 30, 10);
    const top = try topOf(&d);
    const a = doc.Plane.of(top[1], top[0]);
    const p = try d.add(null, .{ .datum = .{ .way = .middle, .a = a, .b = ground } });
    try fine(&d);
    try t.expectApproxEqAbs(5, d.features[p].frame.o[2], 1e-9);
    try d.set(p, .{ .datum = .{ .way = .angle, .a = a, .axis = .{ .edge = try edgeNear(&d, .{ 20, 0, 10 }) }, .angle = 90 } });
    try fine(&d);
    try t.expectApproxEqAbs(0, d.features[p].frame.n[2], 1e-9);
    try t.expectApproxEqAbs(0, d.features[p].frame.height(.{ 13, 0, 4 }), 1e-9);

    const edge: doc.Axis = .{ .edge = try edgeNear(&d, .{ 20, 0, 10 }) };
    const way = @sqrt(0.5);
    for ([_]doc.Datum{
        .{ .way = .offset, .a = a, .axis = edge, .distance = 8, .tilt = 45 },
        .{ .way = .angle, .a = a, .axis = edge, .angle = 45, .shift = 8 },
        .{ .way = .offset, .a = a, .distance = 8, .tilt = -45 },
    }, [_]f64{ 8 * way, 8, 8 * way }) |x, far| {
        try d.set(p, .{ .datum = x });
        try fine(&d);
        const f = d.features[p].frame;
        try t.expectApproxEqAbs(way, f.n[2], 1e-9);
        if (x.axis != null) try t.expectApproxEqAbs(-far, f.height(.{ 20, 0, 10 }), 1e-9);
        if (x.way == .offset and x.axis != null) try t.expectApproxEqAbs(0, f.height(.{ 20, 0, 18 }), 1e-9);
    }
}

test "assembly: linked and independent copies, STEP there and back" {
    var p = try project.Project.init(t.allocator);
    defer p.deinit();
    const first = p.state.items[0];
    try block(p.of(first.part), 40, 30, 10);
    const link = try p.duplicate(0, true, m.Place.moving(.{ 100, 0, 0 }));
    const own = try p.duplicate(0, false, m.Place.turning(.{ 0, 0, 0 }, .{ 0, 0, 1 }, 1).then(m.Place.moving(.{ 0, 100, 0 })));
    try t.expectEqual(first.part, p.state.items[p.item(link).?].part);
    try t.expect(first.part != p.state.items[p.item(own).?].part);
    try t.expectEqual(2, p.copies(first.part));
    var e = p.of(first.part).features[1].kind;
    e.extrude.distance = 20;
    try p.of(first.part).set(1, e);
    try p.setMaterial(first.part, project.materials[3], 0);

    const all = try p.flat(t.allocator, null);
    defer all.drop();
    try t.expectApproxEqRel(24000 * 2 + 12000, (try all.measure()).volume, 1e-6);

    var s: project.Scene = .{ .a = t.allocator };
    defer s.deinit();
    const g = (try s.refresh(&p, &.{}, .{}, null)).?;
    try t.expectEqual(3, g.part_count);
    try t.expectApproxEqAbs(140, g.hi[0], 1e-6);
    const o = s.owner(.{ .i = 7 }).?;
    try t.expectEqual(1, o.item);
    try t.expectEqual(1, o.spot.i);

    const step = try p.toStep(t.allocator, "Two and one", null, &left_out);
    defer t.allocator.free(step);
    var b = try project.Project.step_file(t.allocator, "a.step", step);
    defer b.deinit();
    try t.expectEqual(2, b.state.parts.len);
    try t.expectEqual(3, b.state.items.len);
    try t.expectEqual(b.state.items[0].part, b.state.items[1].part);
    for (p.state.items, b.state.items) |x, y| {
        try t.expectEqualStrings(p.part(x.part).name, b.part(y.part).name);
        for (&x.at.m, &y.at.m) |u, v| try t.expectApproxEqAbs(u, v, 1e-9);
        try t.expectApproxEqRel(try volume(p.of(x.part)), try volume(b.of(y.part)), 1e-6);
    }
    const f = (try b.of(b.state.items[0].part).solid().?.mesh()).faces[0];
    try t.expectEqual(project.materials[3].color, f.color);
    try t.expectEqualStrings("Brass", std.mem.span(f.material));

    const text = try b.save(t.allocator);
    defer t.allocator.free(text);
    try t.expect(text.len < step.len * 3 / 2);
    var l = try project.Project.load(t.allocator, text);
    defer l.deinit();
    try t.expectEqual(3, l.state.items.len);
    try t.expectApproxEqRel(24000, try volume(l.of(l.state.items[1].part)), 1e-6);

    try p.separate(p.item(link).?);
    try t.expectEqual(1, p.copies(first.part));
    try p.remove(&.{ first.id, own });
    try t.expectEqual(1, p.state.parts.len);
    try t.expect(p.step(true) != null and p.step(true) != null);
    try t.expectEqual(2, p.copies(first.part));

    try t.expect(p.dirty());
    const more = try p.append(&b, null);
    defer t.allocator.free(more);
    try t.expectEqual(6, p.state.items.len);
}

test "assembly: groups in groups, STEP and file there and back" {
    var p = try project.Project.init(t.allocator);
    defer p.deinit();
    const a = p.state.items[0].id;
    try block(p.of(p.state.items[0].part), 10, 10, 10);
    const b = try p.duplicate(0, true, m.Place.moving(.{ 20, 0, 0 }));
    const c = try p.duplicate(0, false, m.Place.moving(.{ 40, 0, 0 }));
    const d = try p.duplicate(0, true, m.Place.moving(.{ 60, 0, 0 }));
    const foot = try p.bind(&.{ a, b });
    try p.call(foot, "Foot", 0);
    const leg = try p.bind(&.{ a, b, c });
    try p.call(leg, "Leg", 0);
    try t.expectEqual(leg, p.group(foot).?.parent.?);
    const twin = try p.copyGroup(leg, true, m.Place.moving(.{ 0, 50, 0 }));
    const own = try p.members(t.allocator, twin);
    defer t.allocator.free(own);
    try t.expectEqual(3, own.len);
    try t.expectEqual(4, p.state.groups.len);
    try t.expectEqual(7, p.state.items.len);

    const Path = struct {
        fn of(q: *const project.Project, i: project.Item, out: []u8) []const u8 {
            var n: usize = 0;
            var g = i.group;
            while (g) |id| {
                const x = q.group(id).?;
                n += (std.fmt.bufPrint(out[n..], "{s}<", .{x.name}) catch unreachable).len;
                g = x.parent;
            }
            return out[0..n];
        }
    };
    const text = try p.save(t.allocator);
    defer t.allocator.free(text);
    const step = try p.toStep(t.allocator, "Robot", null, &left_out);
    defer t.allocator.free(step);
    var again = [2]project.Project{ try project.Project.load(t.allocator, text), try project.Project.step_file(t.allocator, "r.step", step) };
    defer for (&again) |*q| q.deinit();
    for (&again) |*q| {
        try t.expectEqual(4, q.state.groups.len);
        try t.expectEqual(7, q.state.items.len);
        try t.expectEqual(2, q.state.parts.len);
        for (p.state.items) |i| {
            const same = for (q.state.items) |x| {
                if (m.len(x.at.shift() - i.at.shift()) < 1e-6) break x;
            } else return error.Lost;
            var e: [200]u8 = undefined;
            var f: [200]u8 = undefined;
            try t.expectEqualStrings(Path.of(&p, i, &e), Path.of(q, same, &f));
        }
    }
    const more = try again[0].append(&again[1], "Robot");
    defer t.allocator.free(more);
    try t.expectEqual(9, again[0].state.groups.len);

    try p.unbind(leg);
    try t.expectEqual(null, p.group(foot).?.parent);
    try p.remove(&.{ a, b });
    try t.expectEqual(null, p.group(foot));
    try t.expectEqual(null, p.state.items[p.item(d).?].group);
    try t.expect(p.step(true) != null);
    try t.expect(p.group(foot) != null);
}

test "saving replaces a file whole, through links, and keeps its rights" {
    const host = @import("host");
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    const dir = try tmp.dir.realpathAlloc(t.allocator, ".");
    defer t.allocator.free(dir);
    try tmp.dir.writeFile(.{ .sub_path = "a.cadz", .data = "a much longer old text" });
    const f = try tmp.dir.openFile("a.cadz", .{});
    if (std.fs.has_executable_bit) try f.chmod(0o640);
    f.close();
    try tmp.dir.symLink("a.cadz", "b.cadz", .{});
    const name = try std.fs.path.join(t.allocator, &.{ dir, "b.cadz" });
    defer t.allocator.free(name);
    try t.expect(host.replace(name, "new"));
    var b: [64]u8 = undefined;
    try t.expectEqualStrings("new", try tmp.dir.readFile("a.cadz", &b));
    if (std.fs.has_executable_bit) try t.expectEqual(0o640, (try tmp.dir.statFile("a.cadz")).mode & 0o777);
    try t.expectEqualStrings("a.cadz", try tmp.dir.readLink("b.cadz", &b));
    const lock = try std.fs.path.join(t.allocator, &.{ dir, "lock" });
    defer t.allocator.free(lock);
    const one = host.hold(lock).?;
    try t.expectEqual(null, host.hold(lock));
    host.letGo(one);
    host.letGo(host.hold(lock).?);
}

test "one undo for parts and the assembly" {
    var p = try project.Project.init(t.allocator);
    defer p.deinit();
    const first = p.state.items[0].part;
    try block(p.of(first), 10, 10, 10);
    _ = try p.duplicate(0, false, .{});
    const other = p.state.items[1].part;
    try block(p.of(other), 5, 5, 5);
    try p.call(try p.bind(&.{ p.state.items[0].id, p.state.items[1].id }), "F", 7);
    const g = p.state.groups[0].id;
    try p.call(g, "Fo", 7);
    try p.call(g, "Foot", 7);
    try t.expectEqual(null, p.step(true).?.part);
    try t.expectEqualStrings("Group", p.state.groups[0].name);
    try t.expectEqual(null, p.step(true).?.part);
    const had = p.of(other).features.len;
    try t.expectEqual(other, p.step(true).?.part.?);
    try t.expect(p.of(other).features.len < had);
    try t.expectEqual(other, p.step(false).?.part.?);
    try t.expectEqual(had, p.of(other).features.len);
    _ = p.step(true);
    _ = p.step(true);
    try t.expectEqual(null, p.step(true).?.part);
    try t.expectEqual(1, p.state.items.len);
    try t.expectEqual(first, p.step(true).?.part.?);
    try p.setMaterial(first, project.materials[0], 0);
    try t.expect(!p.canStep(false));
}

test "open an assembly (CADZ_ASSEMBLY=file)" {
    const file = std.posix.getenv("CADZ_ASSEMBLY") orelse return error.SkipZigTest;
    const data = try std.fs.cwd().readFileAlloc(t.allocator, file, 1 << 30);
    defer t.allocator.free(data);
    var timer = try std.time.Timer.start();
    var p = try project.Project.step_file(t.allocator, "a.step", data);
    defer p.deinit();
    std.debug.print("{d} parts, {d} items, {d} ms\n", .{ p.state.parts.len, p.state.items.len, timer.lap() / std.time.ns_per_ms });
    for (p.state.groups) |g| std.debug.print("  group {s} in {?d} ({d})\n", .{ g.name, g.parent, g.id });
    try t.expect(p.state.groups.len > 0);
    for (p.state.parts[0..@min(8, p.state.parts.len)]) |q| std.debug.print("  {s} x{d}\n", .{ q.name, p.copies(q.id) });
    const all = try p.flat(t.allocator, null);
    defer all.drop();
    const v = (try all.measure());
    std.debug.print("volume {d}, {d} solids\n", .{ v.volume, v.solids });
    timer.reset();
    const step = try p.toStep(t.allocator, "again", null, &left_out);
    defer t.allocator.free(step);
    var b = try project.Project.step_file(t.allocator, "b.step", step);
    defer b.deinit();
    std.debug.print("again: {d} parts, {d} items, {d} ms\n", .{ b.state.parts.len, b.state.items.len, timer.lap() / std.time.ns_per_ms });
    try t.expectEqual(p.state.parts.len, b.state.parts.len);
    try t.expectEqual(p.state.items.len, b.state.items.len);
    try t.expectEqual(p.state.groups.len, b.state.groups.len);
    const both = try b.flat(t.allocator, null);
    defer both.drop();
    try t.expectApproxEqRel(v.volume, (try both.measure()).volume, 1e-4);
}
test "bodies become parts, all linked copies with them" {
    var p = try project.Project.init(t.allocator);
    defer p.deinit();
    const d = p.of(p.state.items[0].part);
    try block(d, 30, 10, 10);
    _ = try d.add(null, .{ .split = .{ .plane = .{ .o = .{ 12, 0, 0 }, .x = .{ 0, 1, 0 }, .n = .{ 1, 0, 0 } } } });
    _ = try d.add(null, .{ .split = .{ .plane = .{ .o = .{ 0, 4, 0 }, .x = .{ 1, 0, 0 }, .n = .{ 0, 1, 0 } } } });
    try t.expectEqual(4, d.bodyCount());
    try d.reveal(0, true);
    try d.call(0, "Outline", 0);
    _ = try p.duplicate(0, true, m.Place.moving(.{ 0, 40, 0 }));
    const g = (try p.spread(0)).?;
    try t.expectEqual(4, p.state.parts.len);
    try t.expectEqual(8, p.state.items.len);
    try t.expectEqual(2, p.state.groups.len);
    const ids = try p.members(t.allocator, g);
    defer t.allocator.free(ids);
    try t.expectEqual(4, ids.len);
    var sum: f64 = 0;
    for (p.state.parts) |q| {
        try t.expectEqual(1, p.of(q.id).bodyCount());
        sum += (try p.of(q.id).solid().?.measure()).volume;
    }
    try t.expectApproxEqRel(3000, sum, 1e-9);
    const text = try p.save(t.allocator);
    defer t.allocator.free(text);
    var again = try project.Project.load(t.allocator, text);
    defer again.deinit();
    for (p.state.parts, again.state.parts) |x, y| {
        try t.expectApproxEqRel((try p.of(x.id).solid().?.measure()).volume, (try again.of(y.id).solid().?.measure()).volume, 1e-9);
        try t.expectEqual(true, again.of(y.id).features[0].show.?);
        try t.expectEqualStrings("Outline", again.of(y.id).features[0].name);
    }
    try t.expect(p.step(true) != null);
    try t.expectEqual(4, p.of(p.state.items[0].part).bodyCount());
}
test "write tests/robot.step (CADZ_ROBOT=1)" {
    if (std.posix.getenv("CADZ_ROBOT") == null) return error.SkipZigTest;
    var p = try project.Project.init(t.allocator);
    defer p.deinit();
    const a = p.state.items[0].id;
    try block(p.of(p.state.items[0].part), 10, 10, 10);
    const b = try p.duplicate(0, true, m.Place.turning(.{ 0, 0, 0 }, .{ 1, 1, 0 }, 0.8).then(m.Place.moving(.{ 20, 0, 0 })));
    const c = try p.duplicate(0, false, m.Place.moving(.{ 40, 0, 0 }));
    _ = try p.duplicate(0, true, m.Place.moving(.{ 60, 0, 0 }));
    try p.call(try p.bind(&.{ a, b }), "Foot", 0);
    const leg = try p.bind(&.{ a, b, c });
    try p.call(leg, "Leg", 0);
    _ = try p.copyGroup(leg, true, m.Place.moving(.{ 0, 50, 0 }));
    const step = try p.toStep(t.allocator, "Robot", null, &left_out);
    defer t.allocator.free(step);
    try std.fs.cwd().writeFile(.{ .sub_path = "tests/robot.step", .data = step });
}

test "joints: chains, limits, turning around, copies, files" {
    const joints = @import("joints.zig");
    const nearby = struct {
        fn nearby(a: m.V3, b: m.V3) !void {
            try t.expect(m.len(a - b) < 1e-9);
        }
    }.nearby;
    var p = try project.Project.init(t.allocator);
    defer p.deinit();
    try block(p.of(p.state.items[0].part), 10, 10, 10);
    _ = try p.duplicate(0, true, m.Place.moving(.{ 20, 0, 0 }));
    _ = try p.duplicate(0, true, m.Place.moving(.{ 40, 0, 0 }));
    _ = try p.duplicate(0, true, m.Place.moving(.{ 0, 50, 0 }));
    var id: [4]u32 = undefined;
    for (&id, p.state.items) |*o, i| o.* = i.id;
    try p.join(&.{id[1]}, id[1], id[0], .{}, .{ .kind = .hinge, .o = .{ 15, 0, 0 } });
    try p.join(&.{id[2]}, id[2], id[1], .{}, .{ .kind = .hinge, .o = .{ 35, 0, 0 }, .hi = 45 });
    try t.expectError(error.Joined, p.join(&.{id[0]}, id[0], id[2], .{}, .{ .kind = .fixed }));
    var hip = p.mover(&.{ id[1], id[2] }).?;
    try t.expectEqual(id[1], hip.a);
    hip.v = 90;
    try p.setJoint(hip, 0);
    try nearby(p.state.items[1].at.shift(), .{ 15, 5, 0 });
    try nearby(p.state.items[2].at.shift(), .{ 15, 25, 0 });
    var knee = p.mover(&.{id[2]}).?;
    knee.v = 300;
    try p.setJoint(knee, 0);
    try t.expectEqual(45, p.mover(&.{id[2]}).?.v);
    try t.expectEqual(null, p.mover(&.{ id[0], id[2] }));
    try p.setPlaces(&.{id[1]}, m.Place.moving(.{ 0, 0, 7 }), 0);
    for (p.state.items[0..3]) |i| try t.expectApproxEqAbs(7, i.at.shift()[2], 1e-9);
    try t.expectEqual(0, p.state.items[3].at.shift()[2]);

    const before = p.state.items;
    try p.join(&.{id[2]}, id[2], id[3], .{}, .{ .kind = .slider, .d = .{ 0, 0, 1 }, .v = 0 });
    try t.expect(joints.sound(p.state.joints));
    for (before, p.state.items) |x, y| for (&x.at.m, &y.at.m) |a, b| try t.expectApproxEqAbs(a, b, 1e-9);
    try t.expectEqual(null, p.holder(id[3]));
    try t.expectEqual(null, p.mover(&id));
    var up = p.mover(&.{id[2]}).?;
    try t.expectEqual(joints.Kind.slider, up.kind);
    up.v = 3;
    try p.setJoint(up, 0);
    for (p.state.items[0..3]) |i| try t.expectApproxEqAbs(10, i.at.shift()[2], 1e-9);
    const g = try p.bind(&.{ id[0], id[1], id[2] });
    _ = try p.copyGroup(g, true, m.Place.moving(.{ 100, 0, 0 }));
    try t.expectEqual(5, p.state.joints.len);

    const text = try p.save(t.allocator);
    defer t.allocator.free(text);
    var q = try project.Project.load(t.allocator, text);
    defer q.deinit();
    try t.expectEqual(5, q.state.joints.len);
    try q.remove(&.{id[1]});
    try t.expectEqual(3, q.state.joints.len);
}

test "named sizes: all parts follow, renames, one undo, merging, lost names" {
    const a = t.allocator;
    var p = try project.Project.init(a);
    defer p.deinit();
    const sizes = [_]m.Size{ .{ .name = "wall", .text = "2" }, .{ .name = "long", .text = "wall*10" } };
    {
        var r = try p.resizing(&sizes, &.{});
        defer r.deinit(a);
        try p.resize(&r);
    }
    const first = p.of(p.state.items[0].part);
    const s = try first.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{.{ .rect = .{ .a = .{ 0, 0 }, .b = .{ 20, 10 } } }}, .rules = &.{
        .{ .kind = .fixed, .a = .{ .e = 0, .at = 0 } },
        .{ .kind = .width, .a = .{ .e = 0, .at = 0 }, .b = .{ .e = 0, .at = 2 }, .v = 20, .text = "long" },
        .{ .kind = .height, .a = .{ .e = 0, .at = 0 }, .b = .{ .e = 0, .at = 2 }, .v = 10 },
    } } });
    var w = try first.adding(null, .{ .extrude = .{ .sketch = first.features[s].id, .picks = &.{.{ 5, 5 }}, .distance = -2 } });
    try first.linking(&w, &.{.{ .field = "distance", .text = "-(wall)" }});
    first.work(&w);
    try first.accept(w);
    _ = try p.duplicate(0, false, .{});
    const second = p.of(p.state.items[1].part);
    try t.expectApproxEqAbs(400, try volume(first), 1e-6);

    const more = [_]m.Size{ .{ .name = "w", .text = "3" }, .{ .name = "long", .text = "w*10" } };
    {
        var r = try p.resizing(&more, &.{.{ .from = "wall", .to = "w" }});
        defer r.deinit(a);
        for (r.docs, r.drafts) |d, *x| d.work(x);
        try p.resize(&r);
        try t.expectEqual(0, r.lost);
    }
    for ([_]*doc.Doc{ first, second }) |d| try t.expectApproxEqAbs(900, try volume(d), 1e-6);
    try t.expectEqualStrings("-(w)", second.features[1].links[0].text);
    try t.expectEqual(null, p.step(true).?.part);
    for ([_]*doc.Doc{ first, second }) |d| try t.expectApproxEqAbs(400, try volume(d), 1e-6);
    try t.expectEqualStrings("wall", p.state.sizes[0].name);
    _ = p.step(false);
    for ([_]*doc.Doc{ first, second }) |d| try t.expectApproxEqAbs(900, try volume(d), 1e-6);

    const text = try p.save(a);
    defer a.free(text);
    var q = try project.Project.load(a, text);
    defer q.deinit();
    const odd = [_]m.Size{ .{ .name = "w", .text = "4" }, .{ .name = "long", .text = "w*10" } };
    {
        var r = try q.resizing(&odd, &.{});
        defer r.deinit(a);
        for (r.docs, r.drafts) |d, *x| d.work(x);
        try q.resize(&r);
    }
    const ids = try p.append(&q, null);
    defer a.free(ids);
    try t.expectEqual(3, p.state.sizes.len);
    try t.expectEqualStrings("w_2", p.state.sizes[2].name);
    try t.expectEqualStrings("-(w_2)", p.of(p.state.items[2].part).features[1].links[0].text);
    {
        var r = try p.resizing(&.{}, &.{});
        defer r.deinit(a);
        try t.expect(r.lost > 0);
        for (r.docs, r.drafts) |d, *x| d.work(x);
        try p.resize(&r);
    }
    try t.expectApproxEqAbs(900, try volume(first), 1e-6);
}

fn roundAt(d: *doc.Doc, r: f64) !doc.FaceRef {
    const g = try d.solid().?.mesh();
    for (g.faces[0..g.face_count], 0..) |f, i| if (f.kind == k.c.CZ_CYLINDER and @abs(f.radius - r) < 1e-6) return doc.refOf(g, i);
    return error.NoFace;
}
fn threaded(d: *doc.Doc, x: doc.Thread, least: f64, most: f64) !void {
    const was = try volume(d);
    const i = try d.add(null, .{ .thread = x });
    try fine(d);
    const now = try volume(d);
    if (was - now < least or was - now > most) {
        std.debug.print("the thread took {d}, not {d} to {d}\n", .{ was - now, least, most });
        return error.Thread;
    }
    try t.expectEqual(1, (try d.solid().?.mesh()).part_count);
    _ = i;
}
test "threads: a shaft, a shoulder, a hole, a blind hole, loose, left, in part" {
    const pi = std.math.pi;
    const cross = struct {
        fn cross(r: f64, pitch: f64, depth: f64, inside: bool) f64 {
            const root: f64 = if (inside) pitch / 8 else pitch * 7 / 8 - 2 * depth * @tan(pi / 6.0);
            const mouth = root + 2 * depth * @tan(pi / 6.0);
            return (root + mouth) / 2 * depth * 2 * pi * (if (inside) r + depth * 0.4 else r - depth * 0.4) / pitch;
        }
    }.cross;
    {
        var d = try doc.Doc.init(t.allocator);
        defer d.deinit();
        const s = try d.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{.{ .circle = .{ .c = .{ 0, 0 }, .r = 3 } }} } });
        _ = try d.add(null, .{ .extrude = .{ .sketch = d.features[s].id, .picks = &.{.{ 0, 0 }}, .distance = 20 } });
        const side = try roundAt(&d, 3);
        const each = cross(3, 1, 0.6134, false);
        try threaded(&d, .{ .faces = &.{side} }, each * 18.5, each * 20.5);
        try t.expect(d.step(true));
        try threaded(&d, .{ .faces = &.{side}, .length = 8, .left = true }, each * 6.5, each * 8.5);
        try t.expect(d.step(true));
        try threaded(&d, .{ .faces = &.{side}, .loose = 0.2 }, each * 18.5 + pi * (9 - 2.9 * 2.9) * 19.9, each * 20.5 + pi * (9 - 2.9 * 2.9) * 20.1);
        try t.expect(d.step(true));
        const head = try d.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{.{ .circle = .{ .c = .{ 0, 0 }, .r = 6 } }} } });
        _ = try d.add(null, .{ .extrude = .{ .sketch = d.features[head].id, .picks = &.{.{ 0, 0 }}, .distance = -4 } });
        try fine(&d);
        try threaded(&d, .{ .faces = &.{side} }, each * 18, each * 20.2);
        const g = try d.solid().?.mesh();
        try t.expectApproxEqAbs(-4, g.parts[0].lo[2], 1e-6);
    }
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 40, 30, 10);
    const top = try topOf(&d);
    _ = try d.add(null, .{ .hole = .{ .plane = doc.Plane.of(top[1], top[0]), .points = &.{ .{ 10, 10 }, .{ 30, 10 } }, .diameter = 5, .depth = 0 } });
    try fine(&d);
    const each = cross(2.5, 1, 0.5, true);
    try threaded(&d, .{ .faces = &.{ try near(.{ 12.5, 10, 5 }).of(&d), try near(.{ 32.5, 10, 5 }).of(&d) } }, each * 18, each * 21);
    try t.expect(d.step(true));
    try t.expect(d.step(true));
    _ = try d.add(null, .{ .hole = .{ .plane = doc.Plane.of(top[1], top[0]), .points = &.{.{ 10, 10 }}, .diameter = 5, .depth = 8 } });
    try threaded(&d, .{ .faces = &.{try roundAt(&d, 2.5)} }, each * 6, each * 8.2);
}

test "polygons and gears: areas, sizes, breaking apart, meshing" {
    const pi = std.math.pi;
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    const s = try d.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{.{ .polygon = .{ .c = .{ 3, 4 }, .r = 10, .turn = 0.3 } }} } });
    _ = try d.add(null, .{ .extrude = .{ .sketch = d.features[s].id, .picks = &.{.{ 3, 4 }}, .distance = 2 } });
    try fine(&d);
    try t.expectApproxEqRel(150 * @sqrt(3.0) * 2, try volume(&d), 1e-6);
    var e: sk.Entity = .{ .polygon = .{ .c = .{ 0, 0 }, .r = 10 } };
    e.setSize(0, 5.5);
    var b: [8]sk.Size = undefined;
    try t.expectApproxEqAbs(5.5, e.sizes(&b)[0].v, 1e-9);
    try t.expectApproxEqAbs(5.5 / @cos(pi / 6.0), e.sizes(&b)[1].v, 1e-9);

    for ([_][3]f64{ .{ 20, 1, 5 }, .{ 9, 2, 0 }, .{ 60, 1.5, 20 }, .{ 120, 0.5, 8 } }) |q| {
        var clock = try std.time.Timer.start();
        const g: sk.Gear = .{ .c = .{ 1, 2 }, .n = @intFromFloat(q[0]), .module = q[1], .bore = q[2] };
        var o = try doc.Doc.init(t.allocator);
        defer o.deinit();
        const i = try o.add(null, .{ .sketch = .{ .plane = ground, .entities = &.{.{ .gear = g }} } });
        _ = try o.add(null, .{ .extrude = .{ .sketch = o.features[i].id, .picks = &.{.{ 1 + g.radius() - g.module, 2 }}, .distance = 1 } });
        try fine(&o);
        const disk = pi * g.radius() * g.radius() - pi * q[2] * q[2] / 4;
        const v = try volume(&o);
        try t.expect(v < disk and v > disk - 0.6 * pi * g.radius() * g.module * 2 * 0.5);
        if (clock.read() > 4e9) std.debug.print("gear {d}: {d} ms\n", .{ q[0], clock.read() / 1000000 });
    }
    var set: @import("shaping.zig").Set = .{ .a = t.allocator };
    defer set.deinit();
    _ = try set.add(.{ .gear = .{ .c = .{ 0, 0 }, .n = 20 } }, false);
    _ = try set.add(.{ .gear = .{ .c = .{ 20, 3 }, .n = 30 } }, false);
    try set.rule(.{ .kind = .tangent, .a = .{ .e = 0, .at = 20 }, .b = .{ .e = 1, .at = 20 } });
    try t.expectApproxEqAbs(25, m.dist2(set.entities.items[0].gear.c, set.entities.items[1].gear.c), 1e-6);
    _ = try set.explode(0);
    try t.expect(set.entities.items.len > 20 * 8);
}

test "text: cut and raised, letters with holes, turned, odd letters" {
    @import("basicz").picture.own = .{ @embedFile("mono"), @embedFile("sans") };
    var d = try doc.Doc.init(t.allocator);
    defer d.deinit();
    try block(&d, 80, 30, 5);
    const top = try topOf(&d);
    var x: doc.Text = .{ .plane = doc.Plane.of(top[1], top[0]), .at = .{ 40, 15 }, .words = "I", .size = 6, .depth = 1 };
    const i = try d.add(null, .{ .text = x });
    try fine(&d);
    const bar = 12000 - try volume(&d);
    try t.expect(bar > 3 and bar < 8);
    x.words = "B8&%@ \u{416}\u{e9}g";
    try d.set(i, .{ .text = x });
    try fine(&d);
    const cut = 12000 - try volume(&d);
    x.op = .join;
    x.turn = 20;
    try d.set(i, .{ .text = x });
    try fine(&d);
    try t.expectApproxEqRel(cut, try volume(&d) - 12000, 1e-4);
    x.words = "O";
    x.op = .cut;
    x.fixed = true;
    try d.set(i, .{ .text = x });
    try fine(&d);
    const g = try d.solid().?.mesh();
    var tops: usize = 0;
    for (g.faces[0..g.face_count]) |f| tops += @intFromBool(f.kind == k.c.CZ_PLANE and f.normal[2] > 0.99 and @abs(f.center[2] - 5) < 1e-6);
    try t.expectEqual(2, tops);
    var arena: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena.deinit();
    x.outlines = try letters.cut(arena.allocator(), @embedFile("sans"), "OK");
    x.fixed = false;
    const plain = x;
    try d.set(i, .{ .text = x });
    try fine(&d);
    const with = try volume(&d);
    x.outlines = &.{};
    try d.set(i, .{ .text = x });
    try t.expectApproxEqAbs(with, try volume(&d), 1e-2);
    x = plain;
    x.words = "OKAY";
    try d.set(i, .{ .text = x });
    try t.expect(d.features[i].problem.len > 0);
    x.outlines = &.{};
    x.words = "\u{1F600}";
    try d.set(i, .{ .text = x });
    try t.expect(d.features[i].problem.len > 0);
}

test "every letter is filled where it should be, turned as well" {
    @import("basicz").picture.own = .{ @embedFile("mono"), @embedFile("sans") };
    for (33..127) |ch| for ([_]f64{ 0, 20, 90 }) |deg| {
        var o = try letters.draw(t.allocator, &.{@intCast(ch)}, 6, std.math.degreesToRadians(deg), .{ 40, 15 }, ch % 2 == 0, &.{});
        defer o.deinit(t.allocator);
        var real: f64 = 0;
        for (o.lines.items) |l| real -= (l[0][0] * l[1][1] - l[1][0] * l[0][1]) / 2;
        const s = try k.Shape.regions(ground.frame(), o.curves.items);
        defer s.drop();
        var some: std.ArrayListUnmanaged(i32) = .empty;
        defer some.deinit(t.allocator);
        try doc.solidAreas(t.allocator, try s.mesh(), ground.frame(), &o, &some);
        var got: f64 = 0;
        for (some.items) |i| got += s.area(@intCast(i));
        t.expectApproxEqRel(real, got, 0.02) catch |e| {
            std.debug.print("{c} at {d}\n", .{ @as(u8, @intCast(ch)), deg });
            return e;
        };
    };
}

fn throughMesh(p: *const project.Project, to: meshes.Format, unit: usize) !project.Project {
    return comesBack(p, to, unit, false);
}
fn comesBack(p: *const project.Project, to: meshes.Format, unit: usize, round: bool) !project.Project {
    var w: meshes.Writer = .init(t.allocator, to, unit, k.details[k.best]);
    defer w.deinit();
    try meshes.addAll(&w, p, null);
    return madeOf((try w.files(to, "a"))[0].data, unit, round);
}
fn fromMesh(data: []const u8, unit: usize) !project.Project {
    return madeOf(data, unit, false);
}
fn madeOf(data: []const u8, unit: usize, round: bool) !project.Project {
    const soup = try meshes.read(t.allocator, data, null);
    defer t.allocator.free(soup.body);
    const text = try soup.text(t.allocator, meshes.units[unit].mm, round);
    defer t.allocator.free(text);
    return project.Project.step_file(t.allocator, "a.x", text);
}
fn stlOf(tris: []const [3][3]f32) ![]u8 {
    const o = try t.allocator.alloc(u8, 84 + 50 * tris.len);
    @memset(o, 0);
    std.mem.writeInt(u32, o[80..84], @intCast(tris.len), .little);
    for (tris, 0..) |q, i| for (q, 0..) |p, j| for (p, 0..) |v, n| {
        std.mem.writeInt(u32, o[84 + i * 50 + 12 + j * 12 + n * 4 ..][0..4], @bitCast(v), .little);
    };
    return o;
}
fn boxTris(at: [3]f32, size: f32, inward: bool) [12][3][3]f32 {
    const sides = [6][4]u3{ .{ 0, 2, 3, 1 }, .{ 4, 5, 7, 6 }, .{ 0, 1, 5, 4 }, .{ 2, 6, 7, 3 }, .{ 0, 4, 6, 2 }, .{ 1, 3, 7, 5 } };
    var o: [12][3][3]f32 = undefined;
    for (sides, 0..) |q, i| for ([2][3]usize{ .{ 0, 1, 2 }, .{ 0, 2, 3 } }, 0..) |c, j| for (0..3) |n| {
        const v = q[c[if (inward) 2 - n else n]];
        for (0..3) |x| o[i * 2 + j][n][x] = at[x] + (if (v >> @intCast(x) & 1 != 0) size else 0);
    };
    return o;
}

test "a part comes back from every mesh format as a solid to work on" {
    for ([_]struct { meshes.Format, usize }{ .{ .x, 0 }, .{ .x, 2 }, .{ .obj, 1 }, .{ .obj, 3 }, .{ .glb, meshes.meter }, .{ .stl, 0 } }) |way| {
        var p = try project.Project.init(t.allocator);
        defer p.deinit();
        const d = p.of(p.state.parts[0].id);
        try block(d, 30, 20, 10);
        const top = try topOf(d);
        _ = try d.add(null, .{ .hole = .{ .plane = doc.Plane.of(top[1], top[0]), .points = &.{top[1].of(.{ 15, 10, 10 })}, .diameter = 6 } });
        try fine(d);
        const real = try volume(d);
        try t.expect(real < 6000 - 250);
        var back = try throughMesh(&p, way[0], way[1]);
        defer back.deinit();
        const e = back.of(back.state.parts[0].id);
        try t.expectEqual(null, e.solid().?.loose());
        try t.expectEqual(1, e.bodyCount());
        try t.expectApproxEqRel(real, try volume(e), 1e-3);
        const flat = try topOf(e);
        _ = try e.add(null, .{ .hole = .{ .plane = doc.Plane.of(flat[1], flat[0]), .points = &.{flat[1].of(.{ 5, 5, 10 })}, .diameter = 4 } });
        try fine(e);
        const cut = try volume(e);
        try t.expectApproxEqRel(real - std.math.pi * 40, cut, 1e-3);
        const step = try back.toStep(t.allocator, "a", null, &left_out);
        defer t.allocator.free(step);
        var again = try project.Project.step_file(t.allocator, "a.step", step);
        defer again.deinit();
        try t.expectApproxEqRel(cut, try volume(again.of(again.state.parts[0].id)), 1e-6);
    }
}

test "placed parts and colors go through a mesh file" {
    var p = try project.Project.init(t.allocator);
    defer p.deinit();
    const d = p.of(p.state.parts[0].id);
    try block(d, 30, 20, 10);
    try p.setPlace(0, m.Place.turning(.{ 0, 0, 0 }, .{ 0, 0, 1 }, std.math.pi / 2.0), 0);
    try p.setMaterial(p.state.parts[0].id, project.materials[3], 0);
    var back = try throughMesh(&p, .x, 0);
    defer back.deinit();
    const f = (try back.of(back.state.parts[0].id).solid().?.mesh()).faces[0];
    try t.expect(f.look & k.c.CZ_COLORED != 0);
    try t.expectEqual(project.materials[3].color, f.color);
    const q = try back.of(back.state.parts[0].id).solid().?.measure();
    try t.expectApproxEqAbs(-20, q.lo[0], 1e-3);
    try t.expectApproxEqAbs(30, q.hi[1], 1e-3);
    try t.expectApproxEqAbs(10, q.hi[2], 1e-3);
}

test "hollow, inside out, touching, and open meshes" {
    const solid = boxTris(.{ 0, 0, 0 }, 10, false);
    const cases = [_]struct { [12][3][3]f32, bool, f64, usize }{
        .{ boxTris(.{ 2, 2, 2 }, 6, true), false, 784, 1 },
        .{ boxTris(.{ 30, 0, 0 }, 5, false), false, 1125, 2 },
        .{ boxTris(.{ 10, 0, 0 }, 10, false), false, 2000, 2 },
        .{ boxTris(.{ 10, 10, 0 }, 10, false), false, 2000, 2 },
        .{ boxTris(.{ 30, 0, 0 }, 5, true), true, 1125, 2 },
    };
    for (cases) |x| {
        const data = try stlOf(&(boxTris(.{ 0, 0, 0 }, 10, x[1]) ++ x[0]));
        defer t.allocator.free(data);
        var p = try fromMesh(data, 0);
        defer p.deinit();
        const d = p.of(p.state.parts[0].id);
        try t.expectApproxEqRel(x[2], try volume(d), 1e-6);
        try t.expectEqual(x[3], d.bodyCount());
    }
    const data = try stlOf(solid[2..]);
    defer t.allocator.free(data);
    var p = try fromMesh(data, 1);
    defer p.deinit();
    const id = p.state.parts[0].id;
    const d = p.of(id);
    try t.expect(std.mem.indexOf(u8, d.solid().?.loose().?, "4 open edges") != null);
    const size = try d.solid().?.measure();
    try t.expectApproxEqAbs(100, size.hi[0] - size.lo[0], 1e-3);
    try t.expectError(error.Loose, p.toStep(t.allocator, "a", null, &left_out));
    const stl = try d.solid().?.toStl(t.allocator, k.details[k.best]);
    defer t.allocator.free(stl);
    try t.expectEqual(84 + 50 * 10, stl.len);
    const moved = try d.solid().?.placed(m.Place.moving(.{ 5, 0, 0 }), 0);
    defer moved.drop();
    try t.expectApproxEqAbs(size.lo[0] + 5, (try moved.measure()).lo[0], 1e-3);
    const n = try d.add(null, .{ .hole = .{ .plane = ground, .points = &.{.{ 5, 5 }}, .diameter = 2, .depth = 1 } });
    try t.expectEqualStrings(doc.loose, d.features[n].problem);
}

test "a wall inside a mesh is dropped" {
    const all = boxTris(.{ 0, 0, 0 }, 10, false) ++ boxTris(.{ 10, 0, 0 }, 10, false) ++ boxTris(.{ 20, 0, 0 }, 10, true);
    var some: std.ArrayListUnmanaged([3][3]f32) = .empty;
    defer some.deinit(t.allocator);
    for (all, 0..) |x, i| {
        const at = x[0][0];
        const wall = x[1][0] == at and x[2][0] == at and (at == 10 or at == 20);
        if (!wall or i < 12 or (i < 24 and at == 20)) try some.append(t.allocator, x);
    }
    try t.expectEqual(36 - 4, some.items.len);
    const data = try stlOf(some.items);
    defer t.allocator.free(data);
    var p = try fromMesh(data, 0);
    defer p.deinit();
    const d = p.of(p.state.parts[0].id);
    try t.expectEqual(null, d.solid().?.loose());
    try t.expectApproxEqRel(3000, try volume(d), 1e-6);
    try t.expectEqual(1, d.bodyCount());
    const n = try d.add(null, .{ .hole = .{ .plane = ground, .points = &.{.{ 15, 5 }}, .diameter = 2, .depth = 1 } });
    try t.expectEqualStrings("", d.features[n].problem);
}

fn countOf(d: *doc.Doc, kind: i32, r: f64) !usize {
    const g = try d.solid().?.mesh();
    var n: usize = 0;
    for (g.faces[0..g.face_count]) |f| n += @intFromBool(f.kind == kind and @abs(f.radius - r) < 1e-3);
    return n;
}

test "round shapes of a mesh become round again" {
    for ([_]struct { meshes.Format, usize }{ .{ .x, 0 }, .{ .x, 2 }, .{ .obj, 1 }, .{ .glb, meshes.meter }, .{ .stl, 0 } }) |way| for ([_]bool{ false, true }) |turned| {
        var p = try project.Project.init(t.allocator);
        defer p.deinit();
        const d = p.of(p.state.parts[0].id);
        try block(d, 60, 40, 12);
        const top = try topOf(d);
        const plane = doc.Plane.of(top[1], top[0]);
        _ = try d.add(null, .{ .hole = .{ .plane = plane, .points = &.{ top[1].of(.{ 15, 10, 12 }), top[1].of(.{ 45, 30, 12 }) }, .diameter = 6 } });
        _ = try d.add(null, .{ .hole = .{ .plane = plane, .points = &.{top[1].of(.{ 30, 20, 12 })}, .diameter = 9, .depth = 5 } });
        try fine(d);
        if (turned) try p.setPlace(0, m.Place.turning(.{ 3, 4, 5 }, m.unit(.{ 1, 2, 3 }), 0.7), 0);
        const real = try volume(d);
        var back = try comesBack(&p, way[0], way[1], true);
        defer back.deinit();
        const e = back.of(back.state.parts[0].id);
        try t.expectEqual(null, e.solid().?.loose());
        try t.expectApproxEqRel(real, try volume(e), 1e-5);
        try t.expectEqual((try d.solid().?.mesh()).face_count, (try e.solid().?.mesh()).face_count);
        try t.expectEqual(2, try countOf(e, k.c.CZ_CYLINDER, 3));
        try t.expectEqual(1, try countOf(e, k.c.CZ_CYLINDER, 4.5));
        const step = try back.toStep(t.allocator, "a", null, &left_out);
        defer t.allocator.free(step);
        var again = try project.Project.step_file(t.allocator, "a.step", step);
        defer again.deinit();
        const q = again.of(again.state.parts[0].id);
        try t.expectEqual(2, try countOf(q, k.c.CZ_CYLINDER, 3));
        const g = try q.solid().?.mesh();
        const hole = for (g.faces[0..g.face_count], 0..) |f, i| {
            if (f.kind == k.c.CZ_CYLINDER and @abs(f.radius - 3) < 1e-3) break i;
        } else return error.NoFace;
        const was = try volume(q);
        _ = try q.add(null, .{ .push = .{ .faces = &.{doc.refOf(g, hole)}, .distance = -1 } });
        try fine(q);
        try t.expectEqual(1, try countOf(q, k.c.CZ_CYLINDER, 4));
        try t.expectApproxEqRel(was - std.math.pi * 12 * (16 - 9), try volume(q), 1e-5);
    };
}

test "nuts stay flat-sided, drill tips and cones become round" {
    const cases = [_]struct { usize, f32, f32, usize }{ .{ 6, 5, 10, 8 }, .{ 12, 5, 10, 14 }, .{ 16, 5, 10, 3 }, .{ 40, 5, 10, 3 }, .{ 40, 2, 10, 3 }, .{ 40, 5, 14, 3 }, .{ 40, 0, 10, 2 } };
    for (cases) |x| {
        const n, const upper, const tip, const faces = x;
        var tris: std.ArrayListUnmanaged([3][3]f32) = .empty;
        defer tris.deinit(t.allocator);
        for (0..n) |i| {
            var p: [2][2][3]f32 = undefined;
            for (0..2) |j| {
                const u = @as(f64, @floatFromInt((i + j) % n)) * 2 * std.math.pi / @as(f64, @floatFromInt(n));
                for ([2]f32{ 5, upper }, [2]f32{ 0, 10 }, 0..) |r, z, q| p[q][j] = .{ @floatCast(r * @cos(u)), @floatCast(r * @sin(u)), z };
            }
            try tris.append(t.allocator, .{ .{ 0, 0, 0 }, p[0][1], p[0][0] });
            try tris.append(t.allocator, .{ p[0][0], p[0][1], p[1][1] });
            if (upper == 0) continue;
            try tris.append(t.allocator, .{ p[0][0], p[1][1], p[1][0] });
            try tris.append(t.allocator, .{ .{ 0, 0, tip }, p[1][0], p[1][1] });
        }
        const data = try stlOf(tris.items);
        defer t.allocator.free(data);
        var p = try madeOf(data, 0, true);
        defer p.deinit();
        const d = p.of(p.state.parts[0].id);
        try t.expectEqual(null, d.solid().?.loose());
        try t.expectEqual(faces, (try d.solid().?.mesh()).face_count);
        if (faces > 3) continue;
        const real = std.math.pi * (10 * (25 + upper * upper + 5 * upper) + (tip - 10) * upper * upper) / 3;
        try t.expectApproxEqRel(real, try volume(d), 1e-5);
    }
}

test "damaged meshes are refused" {
    for ([_][]const u8{ "CADZMESH1 ", "CADZMESH1 1\n", "CADZMESH1 0\nAAAA", "CADZMESH1 1\n////////", "CADZMESH1 nan\nAQAAAA==" }) |x| {
        try t.expect(if (project.Project.step_file(t.allocator, "a", x)) |p| blk: {
            var q = p;
            q.deinit();
            break :blk false;
        } else |_| true);
    }
}

test "a mesh part is pushed fast, and Stop is heard inside a slow shell" {
    var p = try project.Project.init(t.allocator);
    defer p.deinit();
    const d = p.of(p.state.parts[0].id);
    try block(d, 30, 20, 10);
    const top = try topOf(d);
    _ = try d.add(null, .{ .hole = .{ .plane = doc.Plane.of(top[1], top[0]), .points = &.{ top[1].of(.{ 5, 5, 10 }), top[1].of(.{ 15, 5, 10 }), top[1].of(.{ 25, 5, 10 }), top[1].of(.{ 5, 15, 10 }), top[1].of(.{ 15, 15, 10 }), top[1].of(.{ 25, 15, 10 }) }, .diameter = 7 } });
    var back = try throughMesh(&p, .stl, 0);
    defer back.deinit();
    const e = back.of(back.state.parts[0].id);
    const real = try volume(e);
    const g = try e.solid().?.mesh();
    try t.expect(g.face_count > 150);
    const side = for (g.faces[0..g.face_count], 0..) |f, i| {
        if (f.normal[0] > 0.999 and f.point[0] > 29.9) break i;
    } else return error.NoFace;
    const face = doc.refOf(g, side);
    var clock = try std.time.Timer.start();
    _ = try e.add(null, .{ .push = .{ .faces = &.{face}, .distance = 2 } });
    try fine(e);
    try t.expectApproxEqRel(real + 400, try volume(e), 1e-5);
    try t.expect(clock.read() < 20 * std.time.ns_per_s);
    k.begin();
    defer k.begin();
    clock.reset();
    const later = try std.Thread.spawn(.{}, struct {
        fn run() void {
            std.time.sleep(400 * std.time.ns_per_ms);
            k.stop();
        }
    }.run, .{});
    _ = e.add(null, .{ .shell = .{ .body = doc.refOf(g, 0), .wall = 1, .outside = true } }) catch {};
    const took = clock.read();
    later.join();
    try t.expect(took < 15 * std.time.ns_per_s);
}

test "walls and pushes of flat-faced parts, with tilted neighbors as well" {
    var p = try project.Project.init(t.allocator);
    defer p.deinit();
    const d = p.of(p.state.parts[0].id);
    try block(d, 30, 20, 10);
    const top = try topOf(d);
    _ = try d.add(null, .{ .hole = .{ .plane = doc.Plane.of(top[1], top[0]), .points = &.{ top[1].of(.{ 8, 10, 10 }), top[1].of(.{ 22, 10, 10 }) }, .diameter = 8 } });
    const holes = std.math.pi * 2;
    for ([_]struct { bool, bool, f64 }{
        .{ false, false, 6000 - holes * 160 - (28 * 18 * 8 - holes * 25 * 8) },
        .{ false, true, 6000 - holes * 160 - (28 * 18 * 9 - holes * 25 * 9) },
        .{ true, false, 32 * 22 * 12 - holes * 9 * 12 - (6000 - holes * 160) },
    }) |x| {
        var back = try throughMesh(&p, .stl, 0);
        defer back.deinit();
        const e = back.of(back.state.parts[0].id);
        const face = (try topOf(e))[0];
        _ = try e.add(null, .{ .shell = .{ .faces = if (x[1]) &.{face} else &.{}, .body = face, .wall = 1, .outside = x[0] } });
        try fine(e);
        try t.expectApproxEqRel(x[2], try volume(e), 3e-3);
    }
    var back = try throughMesh(&p, .stl, 0);
    defer back.deinit();
    const e = back.of(back.state.parts[0].id);
    const g = try e.solid().?.mesh();
    const side = for (g.faces[0..g.face_count], 0..) |f, i| {
        if (f.normal[0] > 0.999 and f.point[0] > 29.9) break i;
    } else return error.NoFace;
    const real = try volume(e);
    _ = try e.add(null, .{ .tilt = .{ .faces = &.{doc.refOf(g, side)}, .plane = ground, .angle = 10 } });
    try fine(e);
    const tilted = try volume(e);
    const slope = @tan(std.math.degreesToRadians(10.0));
    try t.expectApproxEqAbs(1000 * slope, @abs(real - tilted), 0.1);
    const up = (try topOf(e))[0];
    _ = try e.add(null, .{ .push = .{ .faces = &.{up}, .distance = 2 } });
    try fine(e);
    const wide: f64 = if (tilted < real) 30 - 11 * slope else 30 + 11 * slope;
    try t.expectApproxEqAbs(wide * 40 - holes * 32, try volume(e) - tilted, 0.5);
}
