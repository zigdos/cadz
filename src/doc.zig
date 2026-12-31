const std = @import("std");
const m = @import("math.zig");
const k = @import("kernel.zig");
const sketch = @import("sketch.zig");
const solver = @import("solver.zig");
const names = @import("names.zig");
const thread = @import("thread.zig");
const letters = @import("letters.zig");
const library = @import("library.zig");
const Arena = @import("mem.zig").Arena;
const V3 = m.V3;

pub const FaceRef = struct { name: u64, at: [3]f64 };
pub const EdgeRef = struct { faces: [2]u64, at: [3]f64 };
pub const Plane = struct {
    o: [3]f64,
    x: [3]f64,
    n: [3]f64,
    face: ?FaceRef = null,
    datum: ?u32 = null,

    pub fn frame(p: Plane) m.Frame {
        return .{ .o = p.o, .x = p.x, .n = p.n };
    }
    pub fn of(f: m.Frame, face: ?FaceRef) Plane {
        return .{ .o = f.o, .x = f.x, .n = f.n, .face = face };
    }
};
pub const Axis = struct {
    o: [3]f64 = .{ 0, 0, 0 },
    d: [3]f64 = .{ 0, 0, 1 },
    edge: ?EdgeRef = null,
    face: ?FaceRef = null,
    line: ?struct { sketch: u32, at: [2]f64 } = null,
};

pub const Import = struct { file: []const u8, data: []const u8 = "", from: ?u32 = null, pick: ?u32 = null };
pub const Sketch = struct { plane: Plane, entities: []const sketch.Entity = &.{}, outline: bool = false, guides: []const bool = &.{}, rules: []const solver.Rule = &.{},

    pub fn guide(s: Sketch, i: usize) bool {
        return i < s.guides.len and s.guides[i];
    }
};
pub const Stop = struct { face: ?FaceRef = null, point: [3]f64, n: ?[3]f64 = null };
pub const Extrude = struct {
    sketch: ?u32 = null,
    picks: []const [2]f64 = &.{},
    face: ?FaceRef = null,
    distance: f64 = 10,
    through: bool = false,
    both: bool = false,
    to: ?Stop = null,
    op: k.Op = .join,
};
pub const Hole = struct {
    plane: Plane,
    points: []const [2]f64 = &.{},
    diameter: f64 = 3.4,
    depth: f64 = 0,
    head: f64 = 0,
    head_depth: f64 = 0,
    sink: f64 = 0,
    flat: bool = false,
};
pub const Revolve = struct {
    sketch: ?u32 = null,
    picks: []const [2]f64 = &.{},
    face: ?FaceRef = null,
    axis: Axis = .{},
    angle: f64 = 360,
    both: bool = false,
    op: k.Op = .join,
};
pub const Sweep = struct {
    sketch: ?u32 = null,
    picks: []const [2]f64 = &.{},
    face: ?FaceRef = null,
    path: ?u32 = null,
    edges: []const EdgeRef = &.{},
    round: f64 = 0,
    onto: bool = false,
    op: k.Op = .join,
};
pub const Section = struct { sketch: ?u32 = null, at: [2]f64 = .{ 0, 0 }, face: ?FaceRef = null };
pub const Loft = struct { sections: []const Section = &.{}, ruled: bool = false, op: k.Op = .join };
pub const Fillet = struct { edges: []const EdgeRef = &.{}, faces: []const FaceRef = &.{}, size: f64 = 1, chamfer: bool = false };
pub const Tilt = struct { faces: []const FaceRef = &.{}, plane: ?Plane = null, angle: f64 = 5 };
pub const Shell = struct { faces: []const FaceRef = &.{}, body: ?FaceRef = null, wall: f64 = 2, outside: bool = false };
pub const Push = struct { faces: []const FaceRef = &.{}, distance: f64 = 1 };
pub const Thread = struct { faces: []const FaceRef = &.{}, pitch: f64 = 1, length: f64 = 0, loose: f64 = 0, other_end: bool = false, left: bool = false };
pub const Text = struct {
    plane: ?Plane = null,
    at: [2]f64 = .{ 0, 0 },
    words: []const u8 = "",
    size: f64 = 8,
    depth: f64 = 0.6,
    turn: f64 = 0,
    fixed: bool = false,
    font: []const u8 = "",
    outlines: []const letters.Letter = &.{},
    op: k.Op = .cut,
};
pub const Split = struct { bodies: []const FaceRef = &.{}, plane: ?Plane = null, face: ?FaceRef = null, keep: enum(u2) { both, front, back } = .both };
pub const Combine = struct { bodies: []const FaceRef = &.{}, tools: []const FaceRef = &.{}, op: k.Op = .join, keep: bool = false };
pub const Mirror = struct { bodies: []const FaceRef = &.{}, step: ?u32 = null, plane: ?Plane = null, join: bool = true };
pub const Pattern = struct {
    bodies: []const FaceRef = &.{},
    step: ?u32 = null,
    round: bool = false,
    axis: Axis = .{ .d = .{ 1, 0, 0 } },
    count: u32 = 3,
    gap: f64 = 20,
    angle: f64 = 360,
    across: Axis = .{ .d = .{ 0, 1, 0 } },
    rows: u32 = 1,
    row_gap: f64 = 20,
    join: bool = true,
};
pub const Move = struct { bodies: []const FaceRef = &.{}, place: m.Place = .{}, copy: bool = false };
pub const Remove = struct { bodies: []const FaceRef = &.{} };
pub const Datum = struct {
    way: enum { offset, angle, middle } = .offset,
    a: ?Plane = null,
    b: ?Plane = null,
    axis: ?Axis = null,
    distance: f64 = 10,
    angle: f64 = 45,
    tilt: f64 = 0,
    shift: f64 = 0,
};
pub const Kind = union(enum) {
    import: Import,
    sketch: Sketch,
    extrude: Extrude,
    hole: Hole,
    revolve: Revolve,
    sweep: Sweep,
    loft: Loft,
    fillet: Fillet,
    tilt: Tilt,
    shell: Shell,
    push: Push,
    thread: Thread,
    text: Text,
    split: Split,
    combine: Combine,
    mirror: Mirror,
    pattern: Pattern,
    move: Move,
    remove: Remove,
    datum: Datum,

    pub fn title(q: Kind) []const u8 {
        return switch (q) {
            .import => "Import",
            .sketch => "Sketch",
            .extrude => "Extrude",
            .hole => "Hole",
            .revolve => "Revolve",
            .sweep => "Sweep",
            .loft => "Loft",
            .fillet => |x| if (x.chamfer) "Chamfer" else "Fillet",
            .tilt => "Tilt",
            .shell => "Shell",
            .push => "Push/pull",
            .thread => "Thread",
            .text => "Text",
            .split => "Split",
            .combine => "Combine",
            .mirror => "Mirror",
            .pattern => |x| if (x.round) "Circle" else "Row",
            .move => |x| if (x.copy) "Copy" else "Move",
            .remove => "Delete body",
            .datum => "Plane",
        };
    }
    pub fn uses(q: Kind, id: u32) bool {
        return switch (q) {
            .extrude => |x| x.sketch == id,
            .revolve => |x| x.sketch == id,
            .sweep => |x| x.sketch == id or x.path == id,
            .loft => |x| for (x.sections) |s| {
                if (s.sketch == id) break true;
            } else false,
            else => false,
        };
    }
};

pub const loose = "This part is only loose triangles, which can't be changed. Work in a part beside it";
pub const Link = struct { field: []const u8, text: []const u8 };
pub fn fieldOf(kind: Kind, id: u32) ?[]const u8 {
    return switch (kind) {
        .extrude => if (id == 100) "distance" else null,
        .hole => switch (id) {
            110 => "diameter",
            111 => "head",
            112 => "head_depth",
            113 => "sink",
            114 => "depth",
            else => null,
        },
        .revolve, .tilt => if (id == 1000) "angle" else null,
        .sweep => if (id == 1000) "round" else null,
        .fillet => if (id == 1000) "size" else null,
        .shell => if (id == 1000) "wall" else null,
        .push => if (id == 1000) "distance" else null,
        .thread => switch (id) {
            1000 => "pitch",
            1001 => "length",
            1002 => "loose",
            else => null,
        },
        .text => switch (id) {
            1001 => "size",
            1002 => "depth",
            1003 => "turn",
            else => null,
        },
        .pattern => |x| switch (id) {
            1000 => "count",
            1001 => if (x.round) "angle" else "gap",
            1002 => "rows",
            1003 => "row_gap",
            else => null,
        },
        .datum => |x| switch (id) {
            1000 => if (x.way == .angle) "angle" else "distance",
            1001 => if (x.way == .angle) "shift" else "tilt",
            else => null,
        },
        else => null,
    };
}
pub fn get(kind: Kind, field: []const u8) ?f64 {
    switch (kind) {
        inline else => |x| inline for (std.meta.fields(@TypeOf(x))) |f| if (f.type == f64 or f.type == u32) {
            if (std.mem.eql(u8, f.name, field)) return if (f.type == f64) @field(x, f.name) else @floatFromInt(@field(x, f.name));
        },
    }
    return null;
}
fn put(kind: *Kind, field: []const u8, v: f64) void {
    switch (kind.*) {
        inline else => |*x| inline for (std.meta.fields(@TypeOf(x.*))) |f| if (f.type == f64 or f.type == u32) {
            if (std.mem.eql(u8, f.name, field)) @field(x, f.name) = if (f.type == f64) v else @intFromFloat(std.math.clamp(@round(v), 1, 500));
        },
    }
}

pub const Feature = struct {
    id: u32,
    name: []const u8,
    off: bool = false,
    show: ?bool = null,
    kind: Kind,
    links: []const Link = &.{},
    solid: ?*k.Shape = null,
    regions: ?*k.Shape = null,
    frame: m.Frame = .{},
    problem: []const u8 = "",
    stuck: bool = false,
};

pub const Saved = struct { id: u32, name: []const u8, off: bool = false, show: ?bool = null, kind: Kind, links: []const Link = &.{} };

pub const Draft = struct {
    features: []Feature,
    index: usize,
    from: usize,
    alone: bool = false,
    at: std.atomic.Value(usize) = .init(0),

    fn heavy(f: Feature) bool {
        return !f.off and f.kind != .sketch and f.kind != .datum;
    }
    fn end(w: *const Draft) usize {
        return if (w.alone) w.from + 1 else w.features.len;
    }
    pub fn long(w: *const Draft) bool {
        return for (w.features[w.from..w.end()]) |f| {
            if (heavy(f)) break true;
        } else false;
    }
    pub fn progress(w: *const Draft) f32 {
        var all: f32 = 0;
        var past: f32 = 0;
        const now = w.at.load(.monotonic);
        for (w.features[w.from..w.end()], w.from..) |f, i| if (heavy(f)) {
            all += 1;
            if (i < now) past += 1;
        };
        return if (all == 0) 1 else @min(1, (past + k.progress().done) / all);
    }
};

pub const Log = struct {
    a: std.mem.Allocator,
    past: std.ArrayListUnmanaged(u32) = .empty,
    future: std.ArrayListUnmanaged(u32) = .empty,
    tag: u64 = 0,
    chain: bool = false,
    pub const with: u32 = 1 << 31;

    pub fn deinit(l: *Log) void {
        l.past.deinit(l.a);
        l.future.deinit(l.a);
    }
    pub fn same(l: *const Log, id: u32, tag: u64) bool {
        return tag != 0 and l.tag == tag and l.past.items.len > 0 and l.past.getLast() == id;
    }
    pub fn note(l: *Log, id: u32, tag: u64) !void {
        try l.past.append(l.a, if (l.chain) id | with else id);
        l.future.clearRetainingCapacity();
        l.tag = tag;
    }
    pub fn clear(l: *Log) void {
        l.past.clearRetainingCapacity();
        l.future.clearRetainingCapacity();
        l.tag = 0;
    }
};

pub const Doc = struct {
    a: std.mem.Allocator,
    log: ?*Log = null,
    id: u32 = 0,
    arena: *Arena,
    features: []Feature = &.{},
    undo: std.ArrayListUnmanaged([]Feature) = .empty,
    redo: std.ArrayListUnmanaged([]Feature) = .empty,
    next: u32 = 1,
    changes: u64 = 0,
    saved: u64 = 0,

    pub fn init(gpa: std.mem.Allocator) !Doc {
        const arena = try gpa.create(Arena);
        arena.* = .{ .inner = .init(gpa) };
        return .{ .a = arena.allocator(), .arena = arena };
    }
    pub fn deinit(d: *Doc) void {
        for (d.undo.items) |f| release(f);
        for (d.redo.items) |f| release(f);
        release(d.features);
        const gpa = d.arena.inner.child_allocator;
        d.arena.inner.deinit();
        gpa.destroy(d.arena);
    }
    fn release(all: []Feature) void {
        for (all) |f| {
            if (f.solid) |s| s.drop();
            if (f.regions) |s| s.drop();
        }
    }
    pub fn solid(d: *const Doc) ?*k.Shape {
        return d.before(d.features.len);
    }
    pub fn before(d: *const Doc, i: usize) ?*k.Shape {
        return solidBefore(d.features, i);
    }
    pub fn find(d: *const Doc, id: u32) ?usize {
        for (d.features, 0..) |f, i| if (f.id == id) return i;
        return null;
    }
    pub fn used(d: *const Doc, id: u32) bool {
        for (d.features) |f| if (!f.off and f.kind.uses(id)) return true;
        return false;
    }
    pub fn dirty(d: *const Doc) bool {
        return d.changes != d.saved;
    }

    fn draft(d: *Doc, room: usize) ![]Feature {
        const all = try d.a.alloc(Feature, d.features.len + room);
        @memcpy(all[0..d.features.len], d.features);
        for (d.features) |f| {
            if (f.solid) |s| _ = s.keep();
            if (f.regions) |s| _ = s.keep();
        }
        return all;
    }
    pub fn adding(d: *Doc, name: ?[]const u8, kind: Kind) !Draft {
        var n: usize = 1;
        for (d.features) |f| n += @intFromBool(std.mem.eql(u8, f.kind.title(), kind.title()));
        const label = kind.title();
        const f: Feature = .{ .id = d.next, .name = if (name) |s| try d.a.dupe(u8, s) else try std.fmt.allocPrint(d.a, "{s} {d}", .{ label, n }), .kind = try d.own(kind) };
        const all = try d.draft(1);
        d.next += 1;
        all[all.len - 1] = f;
        return .{ .features = all, .index = all.len - 1, .from = all.len - 1 };
    }
    pub fn alone(w: Draft) Draft {
        var q = w;
        q.alone = true;
        return q;
    }
    pub fn setting(d: *Doc, i: usize, kind: Kind) !Draft {
        const mine = try d.own(kind);
        const all = try d.draft(0);
        all[i].kind = mine;
        all[i].stuck = false;
        return .{ .features = all, .index = i, .from = i };
    }
    pub fn turning(d: *Doc, i: usize, off: bool) !Draft {
        const all = try d.draft(0);
        all[i].off = off;
        return .{ .features = all, .index = i, .from = i };
    }
    fn closeTo(a: f64, b: f64) bool {
        return @abs(a - b) <= 1e-7 * @max(1, @abs(b));
    }
    pub fn resizing(d: *Doc, old: []const m.Size, new: []const m.Size, changes: []const names.Change, lost: *usize) !?Draft {
        const gpa = d.arena.inner.child_allocator;
        const all = try d.draft(0);
        errdefer release(all);
        var touched = false;
        var from = all.len;
        for (all, 0..) |*f, i| {
            var moved = false;
            if (f.links.len > 0) {
                var links: std.ArrayListUnmanaged(Link) = .empty;
                for (f.links) |l| {
                    const had = get(f.kind, l.field) orelse continue;
                    const was = m.evaluate(l.text, old) orelse continue;
                    if (!closeTo(was.v, had)) continue;
                    const text = try names.renamed(gpa, l.text, changes);
                    const now_ = m.evaluate(text, new) orelse {
                        lost.* += 1;
                        continue;
                    };
                    try links.append(d.a, .{ .field = l.field, .text = text });
                    if (closeTo(now_.v, had)) continue;
                    put(&f.kind, l.field, now_.v);
                    moved = true;
                }
                f.links = links.items;
                touched = true;
            }
            if (f.kind == .sketch) {
                const named = for (f.kind.sketch.rules) |r| {
                    if (r.text.len > 0) break true;
                } else false;
                if (named) {
                    const x = &f.kind.sketch;
                    const rules = try d.a.dupe(solver.Rule, x.rules);
                    var sized = false;
                    for (rules) |*r| if (r.text.len > 0) {
                        const was = m.evaluate(r.text, old);
                        const text = try names.renamed(gpa, r.text, changes);
                        r.text = "";
                        if (was == null or !closeTo(was.?.v, @abs(r.v))) continue;
                        const now_ = m.evaluate(text, new) orelse {
                            lost.* += 1;
                            continue;
                        };
                        r.text = text;
                        if (closeTo(now_.v, @abs(r.v))) continue;
                        r.v = std.math.copysign(now_.v, r.v);
                        sized = true;
                    };
                    x.rules = rules;
                    touched = true;
                    if (sized) {
                        const e = try d.a.dupe(sketch.Entity, x.entities);
                        f.stuck = if (solver.solve(gpa, e, rules, null)) |_| false else |err| if (err == error.OutOfMemory) return err else true;
                        if (!f.stuck) x.entities = e;
                        moved = true;
                    }
                }
            }
            if (moved) from = @min(from, i);
        }
        if (!touched) {
            release(all);
            return null;
        }
        return .{ .features = all, .index = @min(from, all.len - 1), .from = from };
    }
    pub fn rename(d: *Doc, changes: []const names.Change) !void {
        const gpa = d.arena.inner.child_allocator;
        for (d.features) |*f| {
            const links = try d.a.dupe(Link, f.links);
            for (links) |*l| l.text = try names.renamed(gpa, l.text, changes);
            f.links = links;
            if (f.kind != .sketch) continue;
            const rules = try d.a.dupe(solver.Rule, f.kind.sketch.rules);
            for (rules) |*r| if (r.text.len > 0) {
                r.text = try names.renamed(gpa, r.text, changes);
            };
            f.kind.sketch.rules = rules;
        }
    }
    fn ownLinks(d: *Doc, links: []const Link) ![]const Link {
        const all = try d.a.dupe(Link, links);
        for (all) |*l| l.* = .{ .field = try names.keep(l.field), .text = try names.keep(l.text) };
        return all;
    }
    pub fn linking(d: *Doc, w: *Draft, links: []const Link) !void {
        w.features[w.index].links = try d.ownLinks(links);
    }
    pub fn call(d: *Doc, i: usize, name: []const u8, tag: u64) !void {
        const all = try d.draft(0);
        all[i].name = try d.a.dupe(u8, name);
        try d.take(all, tag);
    }
    pub fn reveal(d: *Doc, i: usize, show: bool) !void {
        const all = try d.draft(0);
        all[i].show = show;
        try d.accept(.{ .features = all, .index = i, .from = i });
    }
    pub fn bodyCount(d: *const Doc) usize {
        return ((d.solid() orelse return 0).mesh() catch return 0).part_count;
    }
    pub fn removing(d: *Doc, i: usize) !Draft {
        const all = try d.draft(0);
        release(all[i .. i + 1]);
        std.mem.copyForwards(Feature, all[i .. all.len - 1], all[i + 1 ..]);
        return .{ .features = all[0 .. all.len - 1], .index = i, .from = i };
    }
    pub fn work(d: *Doc, w: *Draft) void {
        d.rebuild(w);
    }
    pub fn accept(d: *Doc, w: Draft) !void {
        try d.take(w.features, 0);
    }
    fn take(d: *Doc, features: []Feature, tag: u64) !void {
        const same = if (d.log) |l| l.same(d.id, tag) else false;
        if (same) release(d.features) else {
            try d.undo.ensureUnusedCapacity(d.a, 1);
            if (d.log) |l| try l.note(d.id, tag);
            d.undo.appendAssumeCapacity(d.features);
        }
        for (d.redo.items) |f| release(f);
        d.redo.clearRetainingCapacity();
        d.changes += 1;
        d.features = features;
    }
    pub fn discard(_: *Doc, w: Draft) void {
        release(w.features);
    }

    fn now(d: *Doc, w: Draft) !usize {
        var q = w;
        d.work(&q);
        try d.accept(q);
        return w.index;
    }
    pub fn add(d: *Doc, name: ?[]const u8, kind: Kind) !usize {
        return d.now(try d.adding(name, kind));
    }
    pub fn set(d: *Doc, i: usize, kind: Kind) !void {
        _ = try d.now(try d.setting(i, kind));
    }
    pub fn forget(d: *Doc) void {
        for ([_]*std.ArrayListUnmanaged([]Feature){ &d.undo, &d.redo }) |l| {
            for (l.items) |f| release(f);
            l.clearRetainingCapacity();
        }
        d.saved = d.changes;
    }
    pub fn step(d: *Doc, back: bool) bool {
        const from = if (back) &d.undo else &d.redo;
        const to = if (back) &d.redo else &d.undo;
        const f = from.pop() orelse return false;
        to.append(d.a, d.features) catch {
            from.appendAssumeCapacity(f);
            return false;
        };
        d.features = f;
        d.changes += 1;
        return true;
    }

    fn own(d: *Doc, kind: Kind) !Kind {
        var q = kind;
        switch (q) {
            .import => |*x| {
                x.file = try d.a.dupe(u8, x.file);
                x.data = try library.keep(x.data);
            },
            .sketch => |*x| {
                x.entities = try d.a.dupe(sketch.Entity, x.entities);
                x.guides = try d.a.dupe(bool, x.guides);
                const rules = try d.a.dupe(solver.Rule, x.rules);
                for (rules) |*r| r.text = try names.keep(r.text);
                x.rules = rules;
            },
            inline else => |*x| inline for (std.meta.fields(@TypeOf(x.*))) |f| {
                const info = @typeInfo(f.type);
                if (info == .pointer) @field(x, f.name) = try d.a.dupe(info.pointer.child, @field(x, f.name));
            },
        }
        return q;
    }

    fn rebuild(d: *Doc, w: *Draft) void {
        const all = w.features;
        for (all[w.from..w.end()], w.from..) |*f, i| {
            w.at.store(i, .monotonic);
            if (f.solid) |s| s.drop();
            if (f.regions) |s| s.drop();
            f.solid = null;
            f.regions = null;
            f.problem = "";
            const was = solidBefore(all, i);
            if (!f.off) {
                f.solid = d.make(all, i) catch |e| blk: {
                    f.problem = if (e == error.Kernel) d.a.dupe(u8, k.problem()) catch "Out of memory" else said(e);
                    break :blk null;
                };
            }
            if (f.solid == null) f.solid = if (was) |s| s.keep() else null;
            if (f.solid) |s| _ = s.mesh() catch {};
            if (f.regions) |s| _ = s.mesh() catch {};
        }
    }
    fn said(e: anyerror) []const u8 {
        return switch (e) {
            error.Loose => loose,
            error.BadFile => "The file it came from is damaged",
            error.NoFace => "The face it is on is gone",
            error.NoFaces => "No faces are chosen",
            error.NoEdge => "An edge it uses is gone",
            error.NoEdges => "No edges are chosen",
            error.NoBody => "A body it uses is gone",
            error.NoBodies => "No bodies are chosen",
            error.NoPlane => "The plane it uses is gone",
            error.NoAxis => "The axis it turns around is gone",
            error.NoStep => "The step it repeats is gone",
            error.OddStep => "Only steps that add or remove a shape can be repeated",
            error.NoPath => "The path is gone",
            error.FewSections => "Choose two areas or more",
            error.SameBody => "The same body is in both lists",
            error.NoFile => "The file it came from is gone",
            error.NoGoal => "The face it goes to is gone",
            error.NoSketch => "Its sketch is gone",
            error.NoRegion => "The area it uses in the sketch is gone",
            error.NoSolid => "There is nothing yet to work on",
            error.Stuck => "The new sizes do not fit this sketch",
            error.NoWords => "There is no text yet",
            error.NoLetter => "The font does not have one of these letters",
            error.NoFont => "The font is missing",
            error.NoPoints => "No places are chosen",
            else => "Out of memory",
        };
    }

    fn make(d: *Doc, all: []Feature, i: usize) !?*k.Shape {
        const f = &all[i];
        const was = solidBefore(all, i);
        if (was != null and was.?.loose() != null) switch (f.kind) {
            .sketch, .datum => {},
            else => return error.Loose,
        };
        switch (f.kind) {
            .import => |x| {
                const t = try library.tree(x.data);
                const s = if (x.pick) |n| try t.part(n, f.id) else try t.whole(f.id);
                const w = was orelse return s;
                defer s.drop();
                if (s.loose() != null) return error.Loose;
                return try w.combine(s, .new);
            },
            .sketch => |x| {
                f.frame = try placeIn(all, i, x.plane);
                f.regions = d.regionsOf(x, f.frame, was) catch null;
                if (f.stuck) return error.Stuck;
                return null;
            },
            .extrude, .revolve, .sweep, .loft, .text => {
                const t = try d.toolIn(all, f.kind, i, f.id);
                defer t.drop();
                const op = opOf(f.kind);
                const w = was orelse return if (op == .join or op == .new) t.keep() else error.NoSolid;
                return try w.combine(t, op);
            },
            .hole => |x| {
                f.frame = try placeIn(all, i, x.plane);
                const w = was orelse return error.NoSolid;
                for (seams, 1..) |turn, n| {
                    const t = try d.drillsTurned(x, f.frame, w, f.id, turn);
                    defer t.drop();
                    return w.combine(t, .cut) catch |e| if (n < seams.len and !k.stopped()) continue else return e;
                }
                unreachable;
            },
            .datum => |x| {
                f.frame = try datumIn(all, i, x);
                return null;
            },
            else => return try d.modify(all, i, was orelse return error.NoSolid),
        }
    }

    fn opOf(q: Kind) k.Op {
        return switch (q) {
            .hole => .cut,
            inline .extrude, .revolve, .sweep, .loft, .text => |x| x.op,
            else => .new,
        };
    }
    fn modify(d: *Doc, all: []Feature, i: usize, was: *k.Shape) !*k.Shape {
        const gpa = d.arena.inner.child_allocator;
        const f = &all[i];
        const g = try was.mesh();
        var some: Numbers = .empty;
        defer some.deinit(gpa);
        switch (f.kind) {
            .fillet => |x| {
                for (x.edges) |e| try add_(gpa, &some, edgeOf(g, e) orelse return error.NoEdge);
                for (x.faces) |r| {
                    const n = nearest(g, r, false) orelse return error.NoFace;
                    for (g.edges[0..g.edge_count], 0..) |e, at| if (e.smooth == 0 and (e.faces[0] == n or e.faces[1] == n)) try add_(gpa, &some, at);
                }
                if (some.items.len == 0) return error.NoEdges;
                return was.fillet(some.items, x.size, x.chamfer, f.id);
            },
            .tilt => |x| {
                try facesIn(gpa, g, x.faces, &some);
                if (some.items.len == 0) return error.NoFaces;
                f.frame = if (x.plane) |p| try placeIn(all, i, p) else footOf(g, some.items) orelse return error.NoPlane;
                return was.draft(some.items, f.frame, std.math.degreesToRadians(x.angle), f.id);
            },
            .shell => |x| {
                try facesIn(gpa, g, x.faces, &some);
                const body = if (x.body) |b| k.partOf(g, nearest(g, b, false) orelse return error.NoBody) else null;
                if (some.items.len == 0 and body == null) return error.NoFaces;
                return was.shell(some.items, body, if (x.outside) -x.wall else x.wall, f.id);
            },
            .push => |x| {
                try facesIn(gpa, g, x.faces, &some);
                if (some.items.len == 0) return error.NoFaces;
                return was.push(some.items, x.distance, f.id);
            },
            .thread => |x| {
                try facesIn(gpa, g, x.faces, &some);
                if (some.items.len == 0) return error.NoFaces;
                var made = was.keep();
                errdefer made.drop();
                for (0..2) |pass| {
                    if (pass == 0 and x.loose <= 0) continue;
                    var cuts: std.ArrayListUnmanaged(*k.Shape) = .empty;
                    defer {
                        for (cuts.items) |c| c.drop();
                        cuts.deinit(gpa);
                    }
                    for (some.items, 0..) |n, at| {
                        const w = g.faces[@intCast(n)];
                        const again = for (some.items[0..at]) |o| {
                            if (sameRound(w, g.faces[@intCast(o)])) break true;
                        } else false;
                        if (again) continue;
                        const how: k.Thread = .{ .pitch = x.pitch, .depth = thread.depth(w.radius * 2, x.pitch, hollow(g, @intCast(n))), .length = x.length, .loose = @max(0, x.loose), .other_end = @intFromBool(x.other_end), .left = @intFromBool(x.left) };
                        try cuts.append(gpa, try was.thread(@intCast(n), how, if (pass == 0) .ring else .groove, f.id));
                    }
                    for (cuts.items) |c| {
                        const less = try made.combine(c, .cut);
                        made.drop();
                        made = less;
                    }
                }
                return made;
            },
            .split => |x| {
                try bodiesIn(gpa, g, x.bodies, &some);
                if (x.face) |r| return was.split(some.items, .{}, nearest(g, r, false) orelse return error.NoFace, @intFromEnum(x.keep), f.id);
                f.frame = try placeIn(all, i, x.plane orelse return error.NoPlane);
                return was.split(some.items, f.frame, null, @intFromEnum(x.keep), f.id);
            },
            .combine => |x| {
                try bodiesIn(gpa, g, x.bodies, &some);
                var tools: Numbers = .empty;
                defer tools.deinit(gpa);
                try bodiesIn(gpa, g, x.tools, &tools);
                if (some.items.len == 0 or tools.items.len == 0) return error.NoBodies;
                for (tools.items) |t| if (std.mem.indexOfScalar(i32, some.items, t) != null) return error.SameBody;
                const target = try was.take(some.items, false);
                defer target.drop();
                const tool = try was.take(tools.items, false);
                defer tool.drop();
                const made = try target.combine(tool, x.op);
                if (!x.keep) try some.appendSlice(gpa, tools.items);
                return withRest(gpa, was, g, some.items, made);
            },
            .remove => |x| {
                try bodiesIn(gpa, g, x.bodies, &some);
                if (some.items.len == 0) return error.NoBodies;
                return was.take(some.items, true);
            },
            .move => |x| {
                try bodiesIn(gpa, g, x.bodies, &some);
                if (some.items.len == 0) return error.NoBodies;
                const mine = try was.take(some.items, false);
                defer mine.drop();
                const made = try mine.placed(x.place, if (x.copy) f.id else 0);
                if (!x.copy) return inOrder(gpa, was, g, some.items, made);
                defer made.drop();
                return k.Shape.group(gpa, &.{ was, made });
            },
            .mirror => |x| {
                f.frame = try placeIn(all, i, x.plane orelse return error.NoPlane);
                const from = try d.source(all, i, x.bodies, x.step, was);
                defer from.shape.drop();
                const t = try from.shape.mirrored(f.frame, f.id);
                defer t.drop();
                return was.combine(t, if (x.step != null) from.op else if (x.join) .join else .new);
            },
            .pattern => |x| {
                const from = try d.source(all, i, x.bodies, x.step, was);
                defer from.shape.drop();
                var copies: std.ArrayListUnmanaged(*k.Shape) = .empty;
                defer {
                    for (copies.items) |c| c.drop();
                    copies.deinit(gpa);
                }
                const along = try axisIn(all, i, x.axis);
                const across = if (x.round or x.rows < 2) along else try axisIn(all, i, x.across);
                f.frame = .{ .o = along.o, .n = m.unit(along.n) };
                for (0..if (x.round) 1 else @max(1, x.rows)) |r| for (0..@max(1, x.count)) |c| {
                    if (r == 0 and c == 0) continue;
                    if (copies.items.len >= 2000) return error.OutOfMemory;
                    try copies.append(gpa, try from.shape.placed(step_(x, along, across, c, r), f.id));
                };
                if (copies.items.len == 0) return was.keep();
                const op = if (x.step != null) from.op else if (x.join) k.Op.join else .new;
                const tool = try k.Shape.group(gpa, copies.items);
                defer tool.drop();
                if (op != .new) k.patience(30);
                defer k.patience(0);
                return was.combine(tool, op) catch |e| {
                    if (copies.items.len == 1 or k.stopped() or k.late()) return e;
                    var sum = was.keep();
                    for (copies.items) |c| {
                        const next = sum.combine(c, op) catch |bad| {
                            sum.drop();
                            return bad;
                        };
                        sum.drop();
                        sum = next;
                    }
                    return sum;
                };
            },
            else => unreachable,
        }
    }
    fn inOrder(gpa: std.mem.Allocator, was: *k.Shape, g: *const k.Mesh, moved: []const i32, made: *k.Shape) !*k.Shape {
        defer made.drop();
        var all: std.ArrayListUnmanaged(*k.Shape) = .empty;
        defer {
            for (all.items) |s| s.drop();
            all.deinit(gpa);
        }
        try all.ensureTotalCapacity(gpa, g.part_count);
        var n: i32 = 0;
        for (0..g.part_count) |i| {
            const at: i32 = @intCast(i);
            const mine = std.mem.indexOfScalar(i32, moved, at) != null;
            all.appendAssumeCapacity(try if (mine) made.take(&.{n}, false) else was.take(&.{at}, false));
            n += @intFromBool(mine);
        }
        return k.Shape.group(gpa, all.items);
    }
    fn withRest(gpa: std.mem.Allocator, was: *k.Shape, g: *const k.Mesh, gone: []const i32, made: *k.Shape) !*k.Shape {
        if (gone.len >= g.part_count) return made;
        defer made.drop();
        const others = try was.take(gone, true);
        defer others.drop();
        return k.Shape.group(gpa, &.{ others, made });
    }
    const From = struct { shape: *k.Shape, op: k.Op };
    fn source(d: *Doc, all: []Feature, i: usize, bodies: []const FaceRef, step_id: ?u32, was: *k.Shape) !From {
        const gpa = d.arena.inner.child_allocator;
        if (step_id) |id| {
            const n = for (all[0..i], 0..) |f, n| {
                if (f.id == id) break n;
            } else return error.NoStep;
            const f = all[n];
            switch (f.kind) {
                .extrude, .revolve, .sweep, .loft, .text => return .{ .shape = try d.toolIn(all, f.kind, n, f.id), .op = opOf(f.kind) },
                .hole => |h| return .{ .shape = try d.drillsOf(h, f.frame, solidBefore(all, n) orelse return error.NoSolid, f.id), .op = .cut },
                else => return error.OddStep,
            }
        }
        const g = try was.mesh();
        var some: Numbers = .empty;
        defer some.deinit(gpa);
        try bodiesIn(gpa, g, bodies, &some);
        if (some.items.len == 0) return error.NoBodies;
        return .{ .shape = try was.take(some.items, false), .op = .join };
    }

    const seams = [_]f64{ 0, 0.71, 1.93, 3.7 };
    pub fn drillsOf(d: *Doc, x: Hole, f: m.Frame, was: *k.Shape, id: u32) !*k.Shape {
        return d.drillsTurned(x, f, was, id, 0);
    }
    fn drillsTurned(_: *Doc, x: Hole, f: m.Frame, was: *k.Shape, id: u32, turn: f64) !*k.Shape {
        if (x.points.len == 0) return error.NoPoints;
        const h: k.Hole = .{ .diameter = x.diameter, .depth = x.depth, .head = x.head, .head_depth = x.head_depth, .sink = x.sink, .turn = turn, .flat = @intFromBool(x.flat) };
        return k.Shape.drills(f, x.points, h, try reach(was, f.o, f.n), id);
    }
    pub fn regionsOf(d: *Doc, x: Sketch, f: m.Frame, was: ?*k.Shape) !*k.Shape {
        var c: std.ArrayListUnmanaged(k.Curve) = .empty;
        const gpa = d.arena.inner.child_allocator;
        defer c.deinit(gpa);
        for (x.entities, 0..) |e, i| if (!x.guide(i)) try e.curves(&c, gpa);
        if (x.outline) if (was) |s| {
            const o = try sketch.outline(try s.mesh(), f, gpa);
            defer gpa.free(o);
            try c.appendSlice(gpa, o);
        };
        return k.Shape.regions(f, c.items);
    }
    pub fn toolOf(d: *Doc, x: Extrude, i: usize, id: u32) !*k.Shape {
        return d.toolIn(d.features, .{ .extrude = x }, i, id);
    }
    const Profile = struct { from: *k.Shape, frame: m.Frame, faces: Numbers = .empty };
    fn profile(gpa: std.mem.Allocator, all: []const Feature, x: anytype, i: usize) !Profile {
        if (x.sketch) |s| {
            const f = for (all[0..i]) |f| {
                if (f.id == s) break f;
            } else return error.NoSketch;
            var p: Profile = .{ .from = f.regions orelse return error.NoRegion, .frame = f.frame };
            errdefer p.faces.deinit(gpa);
            for (x.picks) |q| try add_(gpa, &p.faces, p.from.regionAt(p.frame, q) orelse return error.NoRegion);
            return if (p.faces.items.len == 0) error.NoRegion else p;
        }
        const from = solidBefore(all, i) orelse return error.NoSolid;
        const g = try from.mesh();
        const n = faceOf(g, x.face orelse return error.NoFace) orelse return error.NoFace;
        var p: Profile = .{ .from = from, .frame = m.Frame.on(g.faces[n].point, g.faces[n].normal) };
        try add_(gpa, &p.faces, n);
        return p;
    }
    fn toolIn(d: *Doc, all: []const Feature, kind: Kind, i: usize, id: u32) !*k.Shape {
        const gpa = d.arena.inner.child_allocator;
        const was = solidBefore(all, i);
        switch (kind) {
            .extrude => |x| {
                var p = try profile(gpa, all, x, i);
                defer p.faces.deinit(gpa);
                if (x.to) |to| {
                    if (to.n) |n| return p.from.extrudeToPlane(p.faces.items, p.frame.n, to.point, n, id);
                    const body = was orelse return error.NoSolid;
                    const goal = nearest(try body.mesh(), to.face orelse return error.NoGoal, false) orelse return error.NoGoal;
                    return p.from.extrudeTo(p.faces.items, p.frame.n, body, goal, to.point, id);
                }
                const far = if (x.through) std.math.copysign(if (was) |s| try reach(s, p.frame.o, p.frame.n) else 100, x.distance) else x.distance;
                return p.from.extrude(p.faces.items, p.frame.n, if (x.both) -far else 0, far, id);
            },
            .text => |x| {
                if (x.words.len == 0) return error.NoWords;
                const f = try placeIn(all, i, x.plane orelse return error.NoPlane);
                var o = try letters.draw(gpa, x.words, x.size, std.math.degreesToRadians(x.turn), x.at, x.fixed, x.outlines);
                defer o.deinit(gpa);
                if (o.curves.items.len == 0) return error.NoWords;
                const areas = try k.Shape.regions(f, o.curves.items);
                defer areas.drop();
                var some: Numbers = .empty;
                defer some.deinit(gpa);
                try solidAreas(gpa, try areas.mesh(), f, &o, &some);
                return areas.extrude(some.items, f.n, 0, if (x.op == .cut) -x.depth else x.depth, id);
            },
            .revolve => |x| {
                var p = try profile(gpa, all, x, i);
                defer p.faces.deinit(gpa);
                const axis = try axisIn(all, i, x.axis);
                const end = std.math.degreesToRadians(x.angle);
                return p.from.revolve(p.faces.items, axis.o, axis.n, if (x.both) -end / 2 else 0, if (x.both) end / 2 else end, id);
            },
            .sweep => |x| {
                const path = try d.pathIn(all, x, i);
                defer path.drop();
                if (x.round > 0) return path.pipe(x.round, id);
                var p = try profile(gpa, all, x, i);
                defer p.faces.deinit(gpa);
                return p.from.sweep(p.faces.items, path, x.onto, id);
            },
            .loft => |x| {
                if (x.sections.len < 2) return error.FewSections;
                var from: std.ArrayListUnmanaged(*k.Shape) = .empty;
                defer from.deinit(gpa);
                var faces: Numbers = .empty;
                defer faces.deinit(gpa);
                for (x.sections) |s| {
                    var p = try profile(gpa, all, .{ .sketch = s.sketch, .picks = &[_][2]f64{s.at}, .face = s.face }, i);
                    defer p.faces.deinit(gpa);
                    try from.append(gpa, p.from);
                    try faces.append(gpa, p.faces.items[0]);
                }
                return k.Shape.loft(gpa, from.items, faces.items, x.ruled, id);
            },
            else => return error.OddStep,
        }
    }
    fn pathIn(d: *Doc, all: []const Feature, x: Sweep, i: usize) !*k.Shape {
        const gpa = d.arena.inner.child_allocator;
        if (x.path) |id| {
            const f = for (all[0..i]) |f| {
                if (f.id == id and f.kind == .sketch) break f;
            } else return error.NoPath;
            var c: std.ArrayListUnmanaged(k.Curve) = .empty;
            defer c.deinit(gpa);
            for (f.kind.sketch.entities, 0..) |e, n| if (!f.kind.sketch.guide(n)) try e.curves(&c, gpa);
            return k.Shape.path(f.frame, c.items);
        }
        const was = solidBefore(all, i) orelse return error.NoSolid;
        const g = try was.mesh();
        var some: Numbers = .empty;
        defer some.deinit(gpa);
        for (x.edges) |e| try add_(gpa, &some, edgeOf(g, e) orelse return error.NoEdge);
        if (some.items.len == 0) return error.NoPath;
        return was.pathOf(some.items);
    }
    pub fn axisAt(d: *const Doc, i: usize, x: Axis) ?m.Frame {
        return axisIn(d.features, i, x) catch null;
    }
    pub fn planeAt(d: *const Doc, i: usize, x: Plane) ?m.Frame {
        return placeIn(d.features, i, x) catch null;
    }
    pub fn datumAt(d: *const Doc, i: usize, x: Datum) !m.Frame {
        return datumIn(d.features, i, x);
    }

    pub fn clone(d: *const Doc, gpa: std.mem.Allocator) !Doc {
        var o = try init(gpa);
        errdefer o.deinit();
        const all = try o.a.alloc(Feature, d.features.len);
        for (all, d.features) |*to, f| {
            to.* = f;
            to.name = try o.a.dupe(u8, f.name);
            to.problem = try o.a.dupe(u8, f.problem);
            to.kind = try o.own(f.kind);
            to.links = try o.ownLinks(f.links);
        }
        for (all) |f| {
            if (f.solid) |s| _ = s.keep();
            if (f.regions) |s| _ = s.keep();
        }
        o.features = all;
        o.next = d.next;
        return o;
    }
    pub fn of(gpa: std.mem.Allocator, all: []const Saved) !Doc {
        var d = try init(gpa);
        errdefer d.deinit();
        const features = try d.a.alloc(Feature, all.len);
        for (all, features) |s, *o| {
            o.* = .{ .id = s.id, .name = try d.a.dupe(u8, s.name), .off = s.off, .show = s.show, .kind = try d.own(s.kind), .links = try d.ownLinks(s.links) };
            d.next = @max(d.next, s.id + 1);
        }
        d.features = features;
        var w: Draft = .{ .features = d.features, .index = 0, .from = 0 };
        d.rebuild(&w);
        return d;
    }
};

const Numbers = std.ArrayListUnmanaged(i32);
fn add_(gpa: std.mem.Allocator, to: *Numbers, n: usize) !void {
    if (std.mem.indexOfScalar(i32, to.items, @intCast(n)) == null) try to.append(gpa, @intCast(n));
}
fn facesIn(gpa: std.mem.Allocator, g: *const k.Mesh, some: []const FaceRef, to: *Numbers) !void {
    for (some) |r| try add_(gpa, to, nearest(g, r, false) orelse return error.NoFace);
}
fn bodiesIn(gpa: std.mem.Allocator, g: *const k.Mesh, some: []const FaceRef, to: *Numbers) !void {
    for (some) |r| try add_(gpa, to, k.partOf(g, nearest(g, r, false) orelse return error.NoBody));
}
pub fn step_(x: Pattern, along: m.Frame, across: m.Frame, c: usize, r: usize) m.Place {
    const n: f64 = @floatFromInt(c);
    if (x.round) {
        const whole = @abs(@abs(x.angle) - 360) < 1e-9;
        const parts: f64 = @floatFromInt(if (whole) x.count else @max(1, x.count - 1));
        return m.Place.turning(along.o, along.n, std.math.degreesToRadians(x.angle) * n / parts);
    }
    return m.Place.moving(m.scale(m.unit(along.n), x.gap * n) + m.scale(m.unit(across.n), x.row_gap * @as(f64, @floatFromInt(r))));
}
fn axisIn(all: []const Feature, i: usize, x: Axis) !m.Frame {
    if (x.line) |l| {
        const f = for (all[0..i]) |f| {
            if (f.id == l.sketch and f.kind == .sketch) break f;
        } else return error.NoAxis;
        var best: ?[2]m.V2 = null;
        var near: f64 = std.math.inf(f64);
        for (f.kind.sketch.entities) |e| {
            const s = e.straight(l.at) orelse continue;
            const off = m.dist2(m.scale2(s[0] + s[1], 0.5), l.at);
            if (off < near) {
                near = off;
                best = s;
            }
        }
        const s = best orelse return error.NoAxis;
        return .{ .o = f.frame.at(s[0]), .n = m.unit(f.frame.at(s[1]) - f.frame.at(s[0])) };
    }
    if (x.edge == null and x.face == null) return .{ .o = x.o, .n = m.unit(x.d) };
    const g = try (solidBefore(all, i) orelse return error.NoAxis).mesh();
    if (x.edge) |r| {
        const n = edgeOf(g, r) orelse return error.NoAxis;
        return axisOfEdge(g, n) orelse error.NoAxis;
    }
    const f = g.faces[nearest(g, x.face.?, false) orelse return error.NoAxis];
    return if (f.kind == k.c.CZ_PLANE or f.kind == k.c.CZ_CYLINDER) .{ .o = f.point, .n = f.normal } else error.NoAxis;
}
pub fn axisOfEdge(g: *const k.Mesh, i: usize) ?m.Frame {
    const e = g.edges[i];
    if (e.kind == k.c.CZ_CIRCLE) return .{ .o = e.center, .n = e.axis };
    if (e.kind != k.c.CZ_LINE) return null;
    const p = k.lineOf(g, e, 0);
    return .{ .o = p, .n = m.unit(k.lineOf(g, e, @intCast(e.count - 1)) - p) };
}
pub fn hollow(g: *const k.Mesh, face: usize) bool {
    const f = g.faces[face];
    var all = k.triangles(g);
    while (all.next()) |t| if (t.face == face) {
        const out = m.cross(t.p[1] - t.p[0], t.p[2] - t.p[0]);
        const p = t.p[0] - @as(V3, f.point);
        return m.dot(out, p - m.scale(f.normal, m.dot(p, f.normal))) < 0;
    };
    return false;
}
fn sameRound(a: k.Face, b: k.Face) bool {
    const by = @as(V3, b.point) - @as(V3, a.point);
    const along = m.dot(by, a.normal);
    return @abs(a.radius - b.radius) < 1e-6 and @abs(m.dot(a.normal, b.normal)) > 1 - 1e-9 and m.len(by - m.scale(a.normal, along)) < 1e-6 and @abs(m.dot(@as(V3, b.center) - @as(V3, a.center), a.normal)) < 1e-6;
}
pub fn solidAreas(a: std.mem.Allocator, g: *const k.Mesh, f: m.Frame, o: *const letters.Drawn, some: *Numbers) !void {
    const best = try a.alloc(struct { size: f64 = 0, p: m.V2 = .{ 0, 0 } }, g.face_count);
    defer a.free(best);
    @memset(best, .{});
    var all = k.triangles(g);
    while (all.next()) |t| {
        const size = m.len(m.cross(t.p[1] - t.p[0], t.p[2] - t.p[0]));
        if (size > best[t.face].size) best[t.face] = .{ .size = size, .p = f.of(m.scale(t.p[0] + t.p[1] + t.p[2], 1.0 / 3.0)) };
    }
    for (best, 0..) |b, i| if (b.size > 0 and o.inside(b.p)) try add_(a, some, i);
}
pub fn footOf(g: *const k.Mesh, faces: []const i32) ?m.Frame {
    var best: ?m.Frame = null;
    var least: f64 = 1e300;
    for (g.edges[0..g.edge_count]) |e| for ([2]usize{ 0, 1 }) |side| {
        if (e.faces[side] < 0 or e.faces[1 - side] < 0) continue;
        if (std.mem.indexOfScalar(i32, faces, e.faces[side]) == null or std.mem.indexOfScalar(i32, faces, e.faces[1 - side]) != null) continue;
        const f = g.faces[@intCast(e.faces[1 - side])];
        const own = g.faces[@intCast(e.faces[side])];
        if (f.kind != k.c.CZ_PLANE or (own.kind == k.c.CZ_PLANE and @abs(m.dot(f.normal, own.normal)) > 0.7)) continue;
        if (f.normal[2] < least - 1e-6) {
            least = f.normal[2];
            best = m.Frame.on(f.point, -@as(V3, f.normal));
        }
    };
    return best;
}
fn placeIn(all: []const Feature, i: usize, p: Plane) !m.Frame {
    const id = p.datum orelse return place(p, solidBefore(all, i));
    for (all[0..i]) |f| if (f.id == id and f.kind == .datum and !f.off and f.problem.len == 0) return p.frame().moved(f.frame.o, f.frame.n);
    return error.NoPlane;
}
fn datumIn(all: []const Feature, i: usize, x: Datum) !m.Frame {
    const a = try placeIn(all, i, x.a orelse return error.NoPlane);
    switch (x.way) {
        .offset, .angle => {
            const out = m.scale(a.n, if (x.way == .offset) x.distance else 0);
            const angle = if (x.way == .offset) x.tilt else x.angle;
            if (x.way == .offset and angle == 0) return .{ .o = a.o + out, .x = a.x, .n = a.n };
            const axis = if (x.axis) |q| try axisIn(all, i, q) else m.Frame{ .o = a.o, .n = a.x };
            const o = axis.o + out;
            const f = m.Place.turning(o, axis.n, std.math.degreesToRadians(angle)).frame(.{ .o = o, .x = a.x, .n = a.n });
            return .{ .o = if (x.way == .angle) f.o + m.scale(f.n, x.shift) else f.o, .x = f.x, .n = f.n };
        },
        .middle => {
            const b = try placeIn(all, i, x.b orelse return error.NoPlane);
            const side: f64 = if (m.dot(a.n, b.n) < 0) -1 else 1;
            const n = m.unit(a.n + m.scale(b.n, side));
            if (@abs(m.dot(a.n, b.n)) > 1 - 1e-9) return .{ .o = m.scale(a.o + a.o + m.scale(a.n, a.height(b.o)), 0.5), .x = a.x, .n = a.n };
            const line = m.unit(m.cross(a.n, b.n));
            const q = m.cross(line, a.n);
            const o = a.o + m.scale(q, -b.height(a.o) / m.dot(q, b.n));
            return .{ .o = o, .x = line, .n = n };
        },
    }
}

fn solidBefore(all: []const Feature, i: usize) ?*k.Shape {
    return if (i == 0) null else all[i - 1].solid;
}
pub fn reach(s: *k.Shape, from: V3, way: V3) !f64 {
    const g = try s.mesh();
    var far: f64 = 0;
    for (0..8) |i| {
        const p: V3 = .{ if (i & 1 == 0) g.lo[0] else g.hi[0], if (i & 2 == 0) g.lo[1] else g.hi[1], if (i & 4 == 0) g.lo[2] else g.hi[2] };
        far = @max(far, @abs(m.dot(p - from, way)));
    }
    return far + 1;
}

pub fn refOf(g: *const k.Mesh, i: usize) FaceRef {
    return .{ .name = g.faces[i].name, .at = g.faces[i].center };
}
pub fn edgeRef(g: *const k.Mesh, i: usize) EdgeRef {
    return .{ .faces = sides(g, i), .at = k.middleOf(g, i) };
}
fn sides(g: *const k.Mesh, i: usize) [2]u64 {
    const e = g.edges[i];
    const a = g.faces[@intCast(e.faces[0])].name;
    const b = if (e.faces[1] < 0) a else g.faces[@intCast(e.faces[1])].name;
    return .{ @min(a, b), @max(a, b) };
}
pub fn edgeOf(g: *const k.Mesh, r: EdgeRef) ?usize {
    var best: ?usize = null;
    var near: f64 = std.math.inf(f64);
    for (0..g.edge_count) |i| if (std.meta.eql(sides(g, i), r.faces)) {
        const l = m.len(k.middleOf(g, i) - @as(V3, r.at));
        if (l < near) {
            near = l;
            best = i;
        }
    };
    return best;
}
pub fn faceOf(g: *const k.Mesh, r: FaceRef) ?usize {
    return nearest(g, r, true);
}
pub fn nearest(g: *const k.Mesh, r: FaceRef, flat: bool) ?usize {
    var best: ?usize = null;
    var near: f64 = std.math.inf(f64);
    for (g.faces[0..g.face_count], 0..) |f, i| if (f.name == r.name and (!flat or f.kind == k.c.CZ_PLANE)) {
        const l = m.len(@as(V3, f.center) - @as(V3, r.at));
        if (l < near) {
            near = l;
            best = i;
        }
    };
    return best;
}
fn place(p: Plane, was: ?*k.Shape) !m.Frame {
    const r = p.face orelse return p.frame();
    const g = try (was orelse return error.NoFace).mesh();
    const f = g.faces[faceOf(g, r) orelse return error.NoFace];
    return p.frame().moved(f.point, f.normal);
}
