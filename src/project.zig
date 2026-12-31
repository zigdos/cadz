const std = @import("std");
const m = @import("math.zig");
const k = @import("kernel.zig");
const doc = @import("doc.zig");
const library = @import("library.zig");
const names = @import("names.zig");
const joints = @import("joints.zig");
const Joint = joints.Joint;
const Doc = doc.Doc;

pub const Material = struct { name: []const u8, color: u32, look: i32 = k.c.CZ_SATIN, density: f64 };
pub const materials = [_]Material{
    .{ .name = "Steel", .color = 0x9AA0A6, .look = k.c.CZ_SATIN | k.c.CZ_METAL, .density = 7.85 },
    .{ .name = "Stainless steel", .color = 0xC4C8CC, .look = k.c.CZ_GLOSSY | k.c.CZ_METAL, .density = 8.0 },
    .{ .name = "Aluminum", .color = 0xD3D7DB, .look = k.c.CZ_SATIN | k.c.CZ_METAL, .density = 2.7 },
    .{ .name = "Brass", .color = 0xD2AE55, .look = k.c.CZ_GLOSSY | k.c.CZ_METAL, .density = 8.5 },
    .{ .name = "Copper", .color = 0xC47A53, .look = k.c.CZ_GLOSSY | k.c.CZ_METAL, .density = 8.96 },
    .{ .name = "Titanium", .color = 0x8E8C8A, .look = k.c.CZ_SATIN | k.c.CZ_METAL, .density = 4.43 },
    .{ .name = "PLA", .color = 0xF0F0EC, .look = k.c.CZ_SATIN, .density = 1.24 },
    .{ .name = "PETG", .color = 0x4C7FB8, .look = k.c.CZ_GLOSSY, .density = 1.27 },
    .{ .name = "ABS", .color = 0x34383D, .look = k.c.CZ_SATIN, .density = 1.04 },
    .{ .name = "Nylon", .color = 0xE8E2D2, .look = k.c.CZ_MATTE, .density = 1.15 },
    .{ .name = "Rubber", .color = 0x2A2B2D, .look = k.c.CZ_MATTE, .density = 1.2 },
    .{ .name = "Acrylic", .color = 0xBFE0EC, .look = k.c.CZ_GLOSSY, .density = 1.18 },
    .{ .name = "Wood", .color = 0xC29A66, .look = k.c.CZ_MATTE, .density = 0.7 },
};

pub const Part = struct { id: u32, name: []const u8, material: ?Material = null };
pub const Item = struct { id: u32, part: u32, name: []const u8, at: m.Place = .{}, hidden: bool = false, group: ?u32 = null };
pub const Group = struct { id: u32, name: []const u8, parent: ?u32 = null };
pub const State = struct { parts: []const Part, items: []const Item, groups: []const Group, joints: []const Joint = &.{}, sizes: []const m.Size = &.{} };

const SavedPart = struct { id: u32, name: []const u8, material: ?Material = null, features: []const doc.Saved };
const Stored = struct { name: []const u8, data: []const u8 };
const File = struct { cadz: u32, features: []const doc.Saved = &.{}, files: []const Stored = &.{}, parts: []const SavedPart = &.{}, items: []const Item = &.{}, groups: []const Group = &.{}, joints: []const Joint = &.{}, sizes: []const m.Size = &.{} };

pub const Snapshot = struct {
    state: State,
    features: []const []const doc.Feature,

    pub fn save(q: Snapshot, a: std.mem.Allocator) ![]u8 {
        var arena: std.heap.ArenaAllocator = .init(a);
        defer arena.deinit();
        const s = arena.allocator();
        var files: std.ArrayListUnmanaged(Stored) = .empty;
        const parts = try s.alloc(SavedPart, q.state.parts.len);
        for (parts, q.state.parts, q.features) |*to, x, all| {
            const features = try s.alloc(doc.Saved, all.len);
            for (features, all) |*o, f| {
                o.* = .{ .id = f.id, .name = f.name, .off = f.off, .show = f.show, .kind = f.kind, .links = f.links };
                if (f.kind != .import) continue;
                const i = &o.kind.import;
                i.from = for (files.items, 0..) |known, n| {
                    if (known.data.ptr == i.data.ptr) break @intCast(n);
                } else blk: {
                    try files.append(s, .{ .name = i.file, .data = i.data });
                    break :blk @intCast(files.items.len - 1);
                };
                i.data = "";
            }
            to.* = .{ .id = x.id, .name = x.name, .material = x.material, .features = features };
        }
        return std.json.stringifyAlloc(a, File{ .cadz = 2, .files = files.items, .parts = parts, .items = q.state.items, .groups = q.state.groups, .joints = q.state.joints, .sizes = q.state.sizes }, .{ .whitespace = .indent_1 });
    }
};

pub const Stepped = struct { part: ?u32 };
pub const Project = struct {
    gpa: std.mem.Allocator,
    arena: *std.heap.ArenaAllocator,
    log: *doc.Log,
    docs: std.AutoArrayHashMapUnmanaged(u32, *Doc) = .empty,
    state: State = .{ .parts = &.{}, .items = &.{}, .groups = &.{} },
    undo: std.ArrayListUnmanaged(State) = .empty,
    redo: std.ArrayListUnmanaged(State) = .empty,
    next: u32 = 1,
    changes: u64 = 0,
    saved: u64 = 0,

    fn bare(gpa: std.mem.Allocator) !Project {
        const arena = try gpa.create(std.heap.ArenaAllocator);
        arena.* = .init(gpa);
        errdefer gpa.destroy(arena);
        const log = try gpa.create(doc.Log);
        log.* = .{ .a = gpa };
        return .{ .gpa = gpa, .arena = arena, .log = log };
    }
    pub fn init(gpa: std.mem.Allocator) !Project {
        var p = try bare(gpa);
        errdefer p.deinit();
        _ = try p.addPart("Part 1", try Doc.init(gpa), .{}, null);
        p.forget();
        return p;
    }
    pub fn deinit(p: *Project) void {
        for (p.docs.values()) |d| {
            d.deinit();
            p.gpa.destroy(d);
        }
        p.docs.deinit(p.gpa);
        p.undo.deinit(p.gpa);
        p.redo.deinit(p.gpa);
        p.log.deinit();
        p.gpa.destroy(p.log);
        p.arena.deinit();
        p.gpa.destroy(p.arena);
    }
    fn al(p: *Project) std.mem.Allocator {
        return p.arena.allocator();
    }
    pub fn of(p: *const Project, id: u32) *Doc {
        return p.docs.get(id).?;
    }
    pub fn part(p: *const Project, id: u32) *const Part {
        for (p.state.parts) |*q| if (q.id == id) return q;
        unreachable;
    }
    pub fn item(p: *const Project, id: u32) ?usize {
        for (p.state.items, 0..) |i, n| if (i.id == id) return n;
        return null;
    }
    pub fn copies(p: *const Project, id: u32) usize {
        var n: usize = 0;
        for (p.state.items) |i| n += @intFromBool(i.part == id);
        return n;
    }
    pub fn total(p: *const Project) u64 {
        var n = p.changes;
        for (p.docs.values()) |d| n += d.changes;
        return n;
    }
    pub fn dirty(p: *const Project) bool {
        return p.total() != p.saved;
    }
    pub fn forget(p: *Project) void {
        p.undo.clearRetainingCapacity();
        p.redo.clearRetainingCapacity();
        for (p.docs.values()) |d| d.forget();
        p.log.clear();
        p.saved = p.total();
    }

    pub fn set(p: *Project, s: State) !void {
        try p.setAs(s, 0);
    }
    fn setAs(p: *Project, s: State, tag: u64) !void {
        if (!p.log.same(0, tag)) {
            try p.undo.ensureUnusedCapacity(p.gpa, 1);
            try p.log.note(0, tag);
            p.undo.appendAssumeCapacity(p.state);
        }
        p.redo.clearRetainingCapacity();
        p.state = s;
        p.changes += 1;
    }
    pub fn merge(p: *Project, count: usize) void {
        for (0..count) |_| {
            _ = p.undo.pop();
            _ = p.log.past.pop();
        }
    }
    pub fn canStep(p: *const Project, back: bool) bool {
        return (if (back) p.log.past else p.log.future).items.len > 0;
    }
    pub fn step(p: *Project, back: bool) ?Stepped {
        const from = if (back) &p.log.past else &p.log.future;
        const to = if (back) &p.log.future else &p.log.past;
        var part_: ?u32 = null;
        var first = true;
        while (from.getLastOrNull()) |x| {
            const on = x & doc.Log.with != 0;
            if (!back and !first and !on) break;
            const id = x & ~doc.Log.with;
            to.ensureUnusedCapacity(p.gpa, 1) catch return null;
            if (!(if (id == 0) p.shift(back) else p.of(id).step(back))) return null;
            to.appendAssumeCapacity(from.pop().?);
            part_ = if (first and !on and id != 0) id else null;
            first = false;
            if (back and !on) break;
        }
        if (first) return null;
        p.log.tag = 0;
        return .{ .part = part_ };
    }
    fn shift(p: *Project, back: bool) bool {
        const from = if (back) &p.undo else &p.redo;
        const to = if (back) &p.redo else &p.undo;
        const s = from.pop() orelse return false;
        to.append(p.gpa, p.state) catch {
            from.appendAssumeCapacity(s);
            return false;
        };
        p.state = s;
        p.changes += 1;
        return true;
    }

    fn free(p: *Project, base: []const u8) ![]const u8 {
        const taken = struct {
            fn taken(s: State, name: []const u8) bool {
                for (s.items) |i| if (std.mem.eql(u8, i.name, name)) return true;
                for (s.parts) |i| if (std.mem.eql(u8, i.name, name)) return true;
                return false;
            }
        }.taken;
        if (!taken(p.state, base)) return p.al().dupe(u8, base);
        var stem = base;
        if (std.mem.lastIndexOfScalar(u8, base, ' ')) |i| if (std.fmt.parseInt(u32, base[i + 1 ..], 10)) |_| {
            stem = base[0..i];
        } else |_| {};
        var n: u32 = 2;
        while (true) : (n += 1) {
            const name = try std.fmt.allocPrint(p.al(), "{s} {d}", .{ stem, n });
            if (!taken(p.state, name)) return name;
        }
    }
    fn added(comptime T: type, a: std.mem.Allocator, all: []const T, one: T) ![]T {
        const r = try a.alloc(T, all.len + 1);
        @memcpy(r[0..all.len], all);
        r[all.len] = one;
        return r;
    }
    fn number(p: *Project) u32 {
        defer p.next += 1;
        return p.next;
    }
    fn adopt(p: *Project, id: u32, d: *Doc) !void {
        try p.docs.put(p.gpa, id, d);
        d.log = p.log;
        d.id = id;
    }
    fn keepDoc(p: *Project, d: Doc) !u32 {
        const mine = try p.gpa.create(Doc);
        errdefer p.gpa.destroy(mine);
        mine.* = d;
        const id = p.number();
        try p.adopt(id, mine);
        return id;
    }
    pub fn addPart(p: *Project, name: []const u8, d: Doc, at: m.Place, material: ?Material) !u32 {
        const id = try p.keepDoc(d);
        const own = try p.free(name);
        const it = p.number();
        try p.set(.{ .parts = try added(Part, p.al(), p.state.parts, .{ .id = id, .name = own, .material = material }), .items = try added(Item, p.al(), p.state.items, .{ .id = it, .part = id, .name = own, .at = at }), .groups = p.state.groups, .joints = p.state.joints, .sizes = p.state.sizes });
        return it;
    }
    pub fn duplicate(p: *Project, n: usize, linked: bool, at: m.Place) !u32 {
        const i = p.state.items[n];
        if (!linked) {
            const new = try p.addPart(p.part(i.part).name, try p.of(i.part).clone(p.gpa), at, p.part(i.part).material);
            const items = try p.al().dupe(Item, p.state.items);
            items[items.len - 1].group = i.group;
            p.state.items = items;
            return new;
        }
        const it = p.number();
        try p.set(.{ .parts = p.state.parts, .items = try added(Item, p.al(), p.state.items, .{ .id = it, .part = i.part, .name = try p.free(i.name), .at = at, .group = i.group }), .groups = p.state.groups, .joints = p.state.joints, .sizes = p.state.sizes });
        return it;
    }
    pub fn separate(p: *Project, n: usize) !void {
        const i = p.state.items[n];
        const id = try p.keepDoc(try p.of(i.part).clone(p.gpa));
        const items = try p.al().dupe(Item, p.state.items);
        items[n].part = id;
        try p.set(.{ .parts = try added(Part, p.al(), p.state.parts, .{ .id = id, .name = try p.free(p.part(i.part).name), .material = p.part(i.part).material }), .items = items, .groups = p.state.groups, .joints = p.state.joints, .sizes = p.state.sizes });
    }
    pub fn remove(p: *Project, ids: []const u32) !void {
        var items: std.ArrayListUnmanaged(Item) = .empty;
        for (p.state.items) |i| if (std.mem.indexOfScalar(u32, ids, i.id) == null) try items.append(p.al(), i);
        var parts: std.ArrayListUnmanaged(Part) = .empty;
        for (p.state.parts) |q| for (items.items) |i| if (i.part == q.id) {
            try parts.append(p.al(), q);
            break;
        };
        try p.set(.{ .parts = parts.items, .items = items.items, .groups = try p.filled(items.items, p.state.groups), .joints = try p.jointed(items.items), .sizes = p.state.sizes });
    }
    pub fn setItem(p: *Project, n: usize, i: Item, tag: u64) !void {
        const items = try p.al().dupe(Item, p.state.items);
        items[n] = i;
        items[n].name = try p.al().dupe(u8, i.name);
        try p.setAs(.{ .parts = p.state.parts, .items = items, .groups = p.state.groups, .joints = p.state.joints, .sizes = p.state.sizes }, tag);
    }
    pub fn setPlaces(p: *Project, ids: []const u32, by: m.Place, tag: u64) !void {
        try p.shiftAll(ids, by, tag);
    }
    pub fn setPlace(p: *Project, n: usize, at: m.Place, tag: u64) !void {
        const i = p.state.items[n];
        if (p.state.joints.len > 0) return p.shiftAll(&.{i.id}, i.at.inverse().then(at), tag);
        var o = i;
        o.at = at;
        try p.setItem(n, o, tag);
    }
    pub fn joined(p: *const Project, a: std.mem.Allocator, ids: []const u32) ![]u32 {
        var all: std.ArrayListUnmanaged(u32) = .empty;
        errdefer all.deinit(a);
        try all.appendSlice(a, ids);
        try joints.spread(a, p.state.joints, &all, false);
        return all.toOwnedSlice(a);
    }
    pub fn carried(p: *const Project, a: std.mem.Allocator, id: u32) ![]u32 {
        var all: std.ArrayListUnmanaged(u32) = .empty;
        errdefer all.deinit(a);
        try all.append(a, id);
        try joints.spread(a, p.state.joints, &all, true);
        return all.toOwnedSlice(a);
    }
    pub fn mover(p: *const Project, ids: []const u32) ?Joint {
        return p.state.joints[joints.mover(p.state.joints, ids) orelse return null];
    }
    pub fn holder(p: *const Project, id: u32) ?Joint {
        return p.state.joints[joints.holder(p.state.joints, id) orelse return null];
    }
    fn jointed(p: *Project, items: []const Item) ![]const Joint {
        var all: std.ArrayListUnmanaged(Joint) = .empty;
        for (p.state.joints) |j| {
            var ends: usize = 0;
            for (items) |i| ends += @intFromBool(i.id == j.a or i.id == j.b);
            if (ends == 2) try all.append(p.al(), j);
        }
        return all.items;
    }
    fn settle(items: []Item, all: []const Joint) void {
        const at = struct {
            fn at(some: []Item, id: u32) *m.Place {
                for (some) |*i| if (i.id == id) return &i.at;
                unreachable;
            }
            fn follow(some: []Item, js: []const Joint, id: u32) void {
                for (js) |j| if (j.b == id) {
                    at(some, j.a).* = j.at(at(some, id).*);
                    follow(some, js, j.a);
                };
            }
        };
        for (items) |i| if (joints.holder(all, i.id) == null) at.follow(items, all, i.id);
    }
    pub const Hold = struct { kind: joints.Kind, o: m.V3 = .{ 0, 0, 0 }, d: m.V3 = .{ 0, 0, 1 }, v: f64 = 0, lo: ?f64 = null, hi: ?f64 = null };
    pub fn join(p: *Project, with: []const u32, a: u32, b: u32, by: m.Place, h: Hold) !void {
        const al_ = p.al();
        const s = p.state;
        var all: std.ArrayListUnmanaged(Joint) = .empty;
        try all.appendSlice(al_, s.joints);
        for (with) |id| try p.tie(&all, s.items, id, a, b, .{ .kind = .fixed });
        const items = try al_.dupe(Item, s.items);
        var ids: std.ArrayListUnmanaged(u32) = .empty;
        try ids.append(al_, a);
        try joints.spread(al_, all.items, &ids, false);
        if (std.mem.indexOfScalar(u32, ids.items, b) != null) return error.Joined;
        for (items) |*i| if (std.mem.indexOfScalar(u32, ids.items, i.id) != null) {
            i.at = i.at.then(by);
        };
        try p.tie(&all, items, a, b, null, h);
        settle(items, all.items);
        try p.set(.{ .parts = s.parts, .items = items, .groups = s.groups, .joints = all.items, .sizes = p.state.sizes });
    }
    fn tie(p: *Project, all: *std.ArrayListUnmanaged(Joint), items: []const Item, a: u32, b: u32, not: ?u32, h: Hold) !void {
        if (a == b) return;
        var ids: std.ArrayListUnmanaged(u32) = .empty;
        try ids.append(p.al(), a);
        try joints.spread(p.al(), all.items, &ids, false);
        if (std.mem.indexOfScalar(u32, ids.items, b) != null) return;
        if (not) |x| if (std.mem.indexOfScalar(u32, ids.items, x) != null) return;
        joints.lead(all.items, a);
        const base = items[p.item(b).?].at;
        var j: Joint = .{ .id = p.number(), .kind = h.kind, .a = a, .b = b, .o = base.inverse().at(h.o), .d = base.back(h.d), .seat = items[p.item(a).?].at.then(base.inverse()), .lo = h.lo, .hi = h.hi };
        j.v = j.within(h.v);
        try all.append(p.al(), j);
    }
    pub fn fix(p: *Project, ids: []const u32) !bool {
        const s = p.state;
        var all: std.ArrayListUnmanaged(Joint) = .empty;
        try all.appendSlice(p.al(), s.joints);
        for (ids[1..]) |id| try p.tie(&all, s.items, id, ids[0], null, .{ .kind = .fixed });
        if (all.items.len == s.joints.len) return false;
        try p.set(.{ .parts = s.parts, .items = s.items, .groups = s.groups, .joints = all.items, .sizes = p.state.sizes });
        return true;
    }
    pub fn setJoint(p: *Project, j: Joint, tag: u64) !void {
        const all = try p.al().dupe(Joint, p.state.joints);
        for (all) |*o| if (o.id == j.id) {
            o.* = j;
            o.v = j.within(j.v);
        };
        const items = try p.al().dupe(Item, p.state.items);
        settle(items, all);
        try p.setAs(.{ .parts = p.state.parts, .items = items, .groups = p.state.groups, .joints = all, .sizes = p.state.sizes }, tag);
    }
    pub fn unjoin(p: *Project, id: u32) !void {
        var all: std.ArrayListUnmanaged(Joint) = .empty;
        for (p.state.joints) |j| if (j.id != id) try all.append(p.al(), j);
        try p.set(.{ .parts = p.state.parts, .items = p.state.items, .groups = p.state.groups, .joints = all.items, .sizes = p.state.sizes });
    }
    pub fn copyJoints(p: *Project, from: []const u32, to: []const u32) !void {
        for (p.state.joints) |j| {
            const x = std.mem.indexOfScalar(u32, from, j.a) orelse continue;
            const y = std.mem.indexOfScalar(u32, from, j.b) orelse continue;
            var o = j;
            o.id = p.number();
            o.a = to[x];
            o.b = to[y];
            p.state.joints = try added(Joint, p.al(), p.state.joints, o);
        }
    }
    fn shiftAll(p: *Project, some: []const u32, by: m.Place, tag: u64) !void {
        const ids = try p.joined(p.gpa, some);
        defer p.gpa.free(ids);
        const items = try p.al().dupe(Item, p.state.items);
        for (items) |*i| if (std.mem.indexOfScalar(u32, ids, i.id) != null) {
            i.at = i.at.then(by);
        };
        try p.setAs(.{ .parts = p.state.parts, .items = items, .groups = p.state.groups, .joints = p.state.joints, .sizes = p.state.sizes }, tag);
    }
    pub fn setMaterial(p: *Project, id: u32, x: ?Material, tag: u64) !void {
        const parts = try p.al().dupe(Part, p.state.parts);
        for (parts) |*q| if (q.id == id) {
            q.material = x;
            if (x) |v| q.material.?.name = try p.al().dupe(u8, v.name);
        };
        try p.setAs(.{ .parts = parts, .items = p.state.items, .groups = p.state.groups, .joints = p.state.joints, .sizes = p.state.sizes }, tag);
    }
    pub fn group(p: *const Project, id: u32) ?*const Group {
        for (p.state.groups) |*g| if (g.id == id) return g;
        return null;
    }
    pub fn inside(p: *const Project, from: ?u32, g: u32) bool {
        return under(p.state.groups, from, g);
    }
    fn under(all: []const Group, from: ?u32, g: u32) bool {
        var now = from;
        for (0..all.len + 1) |_| {
            const id = now orelse return false;
            if (id == g) return true;
            now = for (all) |x| {
                if (x.id == id) break x.parent;
            } else null;
        }
        return false;
    }
    fn filled(p: *Project, items: []const Item, all: []const Group) ![]const Group {
        var kept: std.ArrayListUnmanaged(Group) = .empty;
        for (all) |g| for (items) |i| if (under(all, i.group, g.id)) {
            try kept.append(p.al(), g);
            break;
        };
        return kept.items;
    }
    pub fn members(p: *const Project, a: std.mem.Allocator, g: u32) ![]u32 {
        var ids: std.ArrayListUnmanaged(u32) = .empty;
        errdefer ids.deinit(a);
        for (p.state.items) |i| if (p.inside(i.group, g)) try ids.append(a, i.id);
        return ids.toOwnedSlice(a);
    }
    fn freeGroup(p: *Project, base: []const u8) ![]const u8 {
        var name = try p.al().dupe(u8, base);
        var n: u32 = 2;
        while (for (p.state.groups) |g| {
            if (std.mem.eql(u8, g.name, name)) break true;
        } else false) : (n += 1) name = try std.fmt.allocPrint(p.al(), "{s} {d}", .{ base, n });
        return name;
    }
    pub fn bind(p: *Project, ids: []const u32) !u32 {
        const s = p.state;
        const id = p.number();
        const name = try p.freeGroup("Group");
        const groups = try added(Group, p.al(), s.groups, .{ .id = id, .name = name });
        const items = try p.al().dupe(Item, s.items);
        const Whole = struct {
            fn whole(st: State, some: []const u32, g: u32) bool {
                for (st.items) |i| if (under(st.groups, i.group, g) and std.mem.indexOfScalar(u32, some, i.id) == null) return false;
                return true;
            }
        };
        var above: ?u32 = null;
        var first = true;
        var mixed = false;
        for (groups[0..s.groups.len]) |*g| {
            if (!Whole.whole(s, ids, g.id)) continue;
            if (g.parent) |q| if (Whole.whole(s, ids, q)) continue;
            if (!first and above != g.parent) mixed = true;
            if (first) above = g.parent;
            first = false;
            g.parent = id;
        }
        for (items) |*i| if (std.mem.indexOfScalar(u32, ids, i.id) != null) {
            if (i.group) |q| if (Whole.whole(s, ids, q)) continue;
            if (!first and above != i.group) mixed = true;
            if (first) above = i.group;
            first = false;
            i.group = id;
        };
        groups[groups.len - 1].parent = if (mixed) null else above;
        try p.set(.{ .parts = s.parts, .items = items, .groups = groups, .joints = p.state.joints, .sizes = p.state.sizes });
        return id;
    }
    pub fn canPut(p: *const Project, groups: []const u32, to: ?u32) bool {
        for (groups) |g| if (p.inside(to, g)) return false;
        return true;
    }
    pub fn putInto(p: *Project, ids: []const u32, groups: []const u32, to: ?u32) !void {
        if (!p.canPut(groups, to)) return;
        const items = try p.al().dupe(Item, p.state.items);
        const all = try p.al().dupe(Group, p.state.groups);
        for (items) |*i| if (std.mem.indexOfScalar(u32, ids, i.id) != null) {
            i.group = to;
        };
        for (all) |*g| if (std.mem.indexOfScalar(u32, groups, g.id) != null) {
            g.parent = to;
        };
        try p.set(.{ .parts = p.state.parts, .items = items, .groups = try p.filled(items, all), .joints = p.state.joints, .sizes = p.state.sizes });
    }
    pub fn putOnto(p: *Project, ids: []const u32, groups: []const u32, target: u32) !u32 {
        const n = p.item(target) orelse return error.NoItem;
        const over = p.state.items[n].group;
        const id = p.number();
        const name = try p.freeGroup(p.state.items[n].name);
        const items = try p.al().dupe(Item, p.state.items);
        const all = try added(Group, p.al(), p.state.groups, .{ .id = id, .name = name, .parent = over });
        for (items) |*i| if (i.id == target or std.mem.indexOfScalar(u32, ids, i.id) != null) {
            i.group = id;
        };
        for (all) |*g| if (std.mem.indexOfScalar(u32, groups, g.id) != null) {
            g.parent = id;
        };
        try p.set(.{ .parts = p.state.parts, .items = items, .groups = try p.filled(items, all), .joints = p.state.joints, .sizes = p.state.sizes });
        return id;
    }
    pub fn unbind(p: *Project, id: u32) !void {
        const to = (p.group(id) orelse return).parent;
        const items = try p.al().dupe(Item, p.state.items);
        for (items) |*i| if (i.group == id) {
            i.group = to;
        };
        var groups: std.ArrayListUnmanaged(Group) = .empty;
        for (p.state.groups) |g| if (g.id != id) {
            var o = g;
            if (o.parent == id) o.parent = to;
            try groups.append(p.al(), o);
        };
        try p.set(.{ .parts = p.state.parts, .items = items, .groups = groups.items, .joints = p.state.joints, .sizes = p.state.sizes });
    }
    pub fn call(p: *Project, id: u32, name: []const u8, tag: u64) !void {
        const groups = try p.al().dupe(Group, p.state.groups);
        for (groups) |*g| if (g.id == id) {
            g.name = try p.al().dupe(u8, name);
        };
        try p.setAs(.{ .parts = p.state.parts, .items = p.state.items, .groups = groups, .joints = p.state.joints, .sizes = p.state.sizes }, tag);
    }
    pub fn hide(p: *Project, ids: []const u32, hidden: bool) !void {
        const items = try p.al().dupe(Item, p.state.items);
        for (items) |*i| if (std.mem.indexOfScalar(u32, ids, i.id) != null) {
            i.hidden = hidden;
        };
        try p.set(.{ .parts = p.state.parts, .items = items, .groups = p.state.groups, .joints = p.state.joints, .sizes = p.state.sizes });
    }
    fn unnumbered(name: []const u8) []const u8 {
        const cut = std.mem.trimRight(u8, name, "0123456789");
        return if (cut.len < name.len and cut.len > 1 and cut[cut.len - 1] == ' ') cut[0 .. cut.len - 1] else name;
    }
    pub fn copyGroup(p: *Project, g: u32, linked: bool, by: m.Place) !u32 {
        const s = p.state;
        errdefer p.state = s;
        var groups: std.AutoHashMapUnmanaged(u32, u32) = .empty;
        defer groups.deinit(p.gpa);
        var parts: std.AutoHashMapUnmanaged(u32, u32) = .empty;
        defer parts.deinit(p.gpa);
        for (s.groups) |q| if (p.inside(q.id, g)) try groups.put(p.gpa, q.id, p.number());
        for (s.groups) |q| if (groups.get(q.id)) |id| {
            const parent = if (q.id == g) q.parent else groups.get(q.parent.?).?;
            p.state.groups = try added(Group, p.al(), p.state.groups, .{ .id = id, .name = try p.freeGroup(unnumbered(q.name)), .parent = parent });
        };
        var from: std.ArrayListUnmanaged(u32) = .empty;
        var made: std.ArrayListUnmanaged(u32) = .empty;
        for (s.items) |i| if (i.group) |q| if (groups.get(q)) |to| {
            var id = i.part;
            if (!linked) if (parts.get(i.part)) |known| {
                id = known;
            } else {
                id = try p.keepDoc(try p.of(i.part).clone(p.gpa));
                try parts.put(p.gpa, i.part, id);
                p.state.parts = try added(Part, p.al(), p.state.parts, .{ .id = id, .name = try p.free(p.part(i.part).name), .material = p.part(i.part).material });
            };
            p.state.items = try added(Item, p.al(), p.state.items, .{ .id = p.number(), .part = id, .name = try p.free(i.name), .at = i.at.then(by), .hidden = i.hidden, .group = to });
            try from.append(p.al(), i.id);
            try made.append(p.al(), p.next - 1);
        };
        try p.copyJoints(from.items, made.items);
        const now = p.state;
        p.state = s;
        try p.set(now);
        return groups.get(g).?;
    }
    pub fn spread(p: *Project, n: usize) !?u32 {
        const s = p.state;
        errdefer p.state = s;
        const from = s.items[n].part;
        const old = p.part(from).*;
        const g = (p.of(from).solid() orelse return null).mesh() catch return null;
        const count = g.part_count;
        if (count < 2) return null;
        const refs = try p.gpa.alloc(doc.FaceRef, count);
        defer p.gpa.free(refs);
        for (refs, 0..) |*r, i| r.* = doc.refOf(g, g.parts[i].first_face);
        const ids = try p.gpa.alloc(u32, count);
        defer p.gpa.free(ids);
        for (ids, 0..) |*id, i| {
            var d = try p.of(from).clone(p.gpa);
            errdefer d.deinit();
            std.mem.swap(doc.FaceRef, &refs[0], &refs[i]);
            defer std.mem.swap(doc.FaceRef, &refs[0], &refs[i]);
            const at = try d.add(null, .{ .remove = .{ .bodies = refs[1..] } });
            if (d.features[at].problem.len > 0 or d.bodyCount() != 1) return error.NoBody;
            d.forget();
            id.* = try p.keepDoc(d);
        }
        var parts: std.ArrayListUnmanaged(Part) = .empty;
        for (s.parts) |q| if (q.id != from) try parts.append(p.al(), q);
        for (ids, 1..) |id, i| try parts.append(p.al(), .{ .id = id, .name = try std.fmt.allocPrint(p.al(), "{s} body {d}", .{ old.name, i }), .material = old.material });
        var items: std.ArrayListUnmanaged(Item) = .empty;
        var made: u32 = 0;
        for (s.items, 0..) |i, at| {
            if (i.part != from) {
                try items.append(p.al(), i);
                continue;
            }
            const set_ = p.number();
            if (at == n) made = set_;
            p.state.groups = try added(Group, p.al(), p.state.groups, .{ .id = set_, .name = try p.freeGroup(i.name), .parent = i.group });
            const first = p.next;
            for (ids, 1..) |id, b| try items.append(p.al(), .{ .id = p.number(), .part = id, .name = try std.fmt.allocPrint(p.al(), "{s} body {d}", .{ i.name, b }), .at = i.at, .hidden = i.hidden, .group = set_ });
            const held = for (p.state.joints) |x| {
                if (x.a == i.id or x.b == i.id) break true;
            } else false;
            if (!held) continue;
            const all = try p.al().dupe(Joint, p.state.joints);
            for (all) |*x| {
                if (x.a == i.id) x.a = first;
                if (x.b == i.id) x.b = first;
            }
            p.state.joints = all;
            for (1..count) |x| p.state.joints = try added(Joint, p.al(), p.state.joints, .{ .id = p.number(), .kind = .fixed, .a = first + @as(u32, @intCast(x)), .b = first });
        }
        const now: State = .{ .parts = parts.items, .items = items.items, .groups = p.state.groups, .joints = p.state.joints, .sizes = p.state.sizes };
        p.state = s;
        try p.set(now);
        return made;
    }
    pub fn append(p: *Project, o: *Project, title: ?[]const u8) ![]u32 {
        var ids: std.ArrayListUnmanaged(u32) = .empty;
        errdefer ids.deinit(p.gpa);
        var map: std.AutoHashMapUnmanaged(u32, u32) = .empty;
        defer map.deinit(p.gpa);
        const was = p.state;
        errdefer p.state = was;
        var changes: std.ArrayListUnmanaged(names.Change) = .empty;
        const mine = p.state.sizes.len;
        for (o.state.sizes) |x| {
            const known = for (p.state.sizes[0..mine]) |y| {
                if (std.mem.eql(u8, x.name, y.name)) break y;
            } else null;
            var name = x.name;
            if (known) |y| {
                if (std.mem.eql(u8, x.text, y.text)) continue;
                var n: u32 = 2;
                while (names.check(name, p.state.sizes) == .twice or names.check(name, o.state.sizes) == .twice) : (n += 1) name = try names.keep(try std.fmt.allocPrint(p.al(), "{s}_{d}", .{ x.name, n }));
                try changes.append(p.al(), .{ .from = x.name, .to = name });
            }
            p.state.sizes = try added(m.Size, p.al(), p.state.sizes, .{ .name = name, .text = x.text });
        }
        if (changes.items.len > 0) {
            const all = try p.al().dupe(m.Size, p.state.sizes);
            for (all[mine..]) |*x| x.text = try names.renamed(p.al(), x.text, changes.items);
            p.state.sizes = all;
            for (o.docs.values()) |d| try d.rename(changes.items);
        }
        for (o.state.parts) |q| {
            const d = o.docs.fetchSwapRemove(q.id).?.value;
            const id = p.number();
            d.forget();
            try p.adopt(id, d);
            try map.put(p.gpa, q.id, id);
            var x = q.material;
            if (x) |*v| v.name = try p.al().dupe(u8, v.name);
            p.state.parts = try added(Part, p.al(), p.state.parts, .{ .id = id, .name = try p.free(q.name), .material = x });
        }
        var sets: std.AutoHashMapUnmanaged(u32, u32) = .empty;
        defer sets.deinit(p.gpa);
        const top: ?u32 = if (title != null and o.state.items.len > 1) p.number() else null;
        if (top) |id| p.state.groups = try added(Group, p.al(), p.state.groups, .{ .id = id, .name = try p.freeGroup(title.?) });
        for (o.state.groups) |g| try sets.put(p.gpa, g.id, p.number());
        for (o.state.groups) |g| p.state.groups = try added(Group, p.al(), p.state.groups, .{ .id = sets.get(g.id).?, .name = try p.freeGroup(g.name), .parent = if (g.parent) |q| sets.get(q).? else top });
        for (o.state.items) |i| {
            const id = p.number();
            const only = o.copies(i.part) == 1;
            const name = if (only) p.part(map.get(i.part).?).name else try p.free(i.name);
            p.state.items = try added(Item, p.al(), p.state.items, .{ .id = id, .part = map.get(i.part).?, .name = name, .at = i.at, .hidden = i.hidden, .group = if (i.group) |q| sets.get(q).? else top });
            try ids.append(p.gpa, id);
        }
        for (o.state.joints) |j| {
            var x = j;
            x.id = p.number();
            for (o.state.items, ids.items) |i, id| {
                if (i.id == j.a) x.a = id;
                if (i.id == j.b) x.b = id;
            }
            p.state.joints = try added(Joint, p.al(), p.state.joints, x);
        }
        const now = p.state;
        p.state = was;
        try p.set(now);
        return ids.toOwnedSlice(p.gpa);
    }

    pub const Resizing = struct {
        sizes: []const m.Size,
        docs: []*Doc,
        drafts: []doc.Draft,
        lost: usize = 0,

        pub fn deinit(r: *Resizing, a: std.mem.Allocator) void {
            a.free(r.docs);
            a.free(r.drafts);
        }
        pub fn discard(r: *Resizing) void {
            for (r.docs, r.drafts) |d, w| d.discard(w);
        }
    };
    pub fn resizing(p: *Project, to: []const m.Size, changes: []const names.Change) !Resizing {
        const sizes = try p.al().dupe(m.Size, to);
        for (sizes) |*x| x.* = .{ .name = try names.keep(x.name), .text = try names.keep(x.text) };
        var docs: std.ArrayListUnmanaged(*Doc) = .empty;
        defer docs.deinit(p.gpa);
        var drafts: std.ArrayListUnmanaged(doc.Draft) = .empty;
        defer drafts.deinit(p.gpa);
        errdefer for (docs.items, drafts.items) |d, w| d.discard(w);
        var lost: usize = 0;
        for (p.state.parts) |q| {
            const d = p.of(q.id);
            try docs.ensureUnusedCapacity(p.gpa, 1);
            try drafts.ensureUnusedCapacity(p.gpa, 1);
            const w = try d.resizing(p.state.sizes, sizes, changes, &lost) orelse continue;
            docs.appendAssumeCapacity(d);
            drafts.appendAssumeCapacity(w);
        }
        const own = try docs.toOwnedSlice(p.gpa);
        errdefer p.gpa.free(own);
        return .{ .sizes = sizes, .docs = own, .drafts = try drafts.toOwnedSlice(p.gpa), .lost = lost };
    }
    pub fn resize(p: *Project, r: *const Resizing) !void {
        try p.set(.{ .parts = p.state.parts, .items = p.state.items, .groups = p.state.groups, .joints = p.state.joints, .sizes = r.sizes });
        p.log.chain = true;
        defer p.log.chain = false;
        for (r.docs, r.drafts) |d, w| try d.accept(w);
    }
    pub fn live(p: *const Project, a: std.mem.Allocator) ![][]const u8 {
        var all: std.ArrayListUnmanaged([]const u8) = .empty;
        for (p.docs.values()) |d| for (d.features) |f| if (f.kind == .import) try all.append(a, f.kind.import.data);
        return all.toOwnedSlice(a);
    }

    pub fn snapshot(p: *const Project, a: std.mem.Allocator) !Snapshot {
        const all = try a.alloc([]const doc.Feature, p.state.parts.len);
        for (all, p.state.parts) |*to, q| to.* = p.of(q.id).features;
        return .{ .state = p.state, .features = all };
    }
    pub fn save(p: *const Project, a: std.mem.Allocator) ![]u8 {
        var arena: std.heap.ArenaAllocator = .init(a);
        defer arena.deinit();
        return (try p.snapshot(arena.allocator())).save(a);
    }
    pub fn load(gpa: std.mem.Allocator, text: []const u8) !Project {
        var arena: std.heap.ArenaAllocator = .init(gpa);
        defer arena.deinit();
        const f = std.json.parseFromSliceLeaky(File, arena.allocator(), text, .{ .ignore_unknown_fields = true, .allocate = .alloc_always, .max_value_len = 1 << 30 }) catch return error.BadFile;
        if (f.cadz > 2) return error.Newer;
        var p = try bare(gpa);
        errdefer p.deinit();
        if (f.cadz < 2) {
            if (std.mem.indexOf(u8, text, "\"features\"") == null) return error.BadFile;
            _ = try p.addPart("Part 1", try Doc.of(gpa, f.features), .{}, null);
            p.forget();
            return p;
        }
        if (f.parts.len == 0) return error.BadFile;
        const parts = try p.al().alloc(Part, f.parts.len);
        for (parts, f.parts) |*to, q| {
            const features = try arena.allocator().dupe(doc.Saved, q.features);
            for (features) |*s| if (s.kind == .import) if (s.kind.import.from) |n| {
                if (n >= f.files.len) return error.BadFile;
                s.kind.import.data = f.files[n].data;
            };
            const d = try gpa.create(Doc);
            errdefer gpa.destroy(d);
            d.* = try Doc.of(gpa, features);
            errdefer d.deinit();
            if (p.docs.contains(q.id)) return error.BadFile;
            try p.adopt(q.id, d);
            to.* = .{ .id = q.id, .name = try p.al().dupe(u8, q.name), .material = q.material };
            if (to.material) |*x| x.name = try p.al().dupe(u8, x.name);
            p.next = @max(p.next, q.id + 1);
        }
        const items = try p.al().dupe(Item, f.items);
        for (items) |*i| {
            if (!p.docs.contains(i.part)) return error.BadFile;
            i.name = try p.al().dupe(u8, i.name);
            p.next = @max(p.next, i.id + 1);
        }
        const groups = try p.al().dupe(Group, f.groups);
        for (groups, 0..) |*g, n| {
            g.name = try p.al().dupe(u8, g.name);
            p.next = @max(p.next, g.id + 1);
            for (groups[0..n]) |x| if (x.id == g.id) return error.BadFile;
        }
        const known = struct {
            fn known(all: []const Group, id: ?u32) bool {
                var now = id;
                for (0..all.len + 1) |_| {
                    const q = now orelse return true;
                    now = for (all) |g| {
                        if (g.id == q) break g.parent;
                    } else return false;
                }
                return false;
            }
        }.known;
        for (groups) |g| if (!known(groups, g.id)) return error.BadFile;
        for (items) |i| if (!known(groups, i.group)) return error.BadFile;
        const sizes = try p.al().dupe(m.Size, f.sizes);
        for (sizes) |*x| x.* = .{ .name = try names.keep(x.name), .text = try names.keep(x.text) };
        const held = try p.al().dupe(Joint, f.joints);
        for (held) |j| {
            p.next = @max(p.next, j.id + 1);
            var ends: usize = 0;
            for (items) |i| ends += @intFromBool(i.id == j.a or i.id == j.b);
            if (ends != 2 or j.a == j.b) return error.BadFile;
        }
        if (!joints.sound(held)) return error.BadFile;
        p.state = .{ .parts = parts, .items = items, .groups = groups, .joints = held, .sizes = sizes };
        p.forget();
        return p;
    }
    pub fn step_file(gpa: std.mem.Allocator, name: []const u8, data: []const u8) !Project {
        const kept = try library.keep(data);
        const t = try library.tree(kept);
        var p = try bare(gpa);
        errdefer p.deinit();
        const stem = if (std.mem.lastIndexOfScalar(u8, name, '.')) |i| name[0..i] else name;
        if (t.items() < 2) {
            var d = try Doc.init(gpa);
            errdefer d.deinit();
            _ = try d.add(name, .{ .import = .{ .file = name, .data = kept } });
            if (d.features[0].problem.len > 0) return error.Kernel;
            _ = try p.addPart(stem, d, .{}, null);
            p.forget();
            return p;
        }
        const ids = try gpa.alloc(u32, t.parts());
        defer gpa.free(ids);
        for (ids, 0..) |*id, n| {
            var d = try Doc.init(gpa);
            errdefer d.deinit();
            _ = try d.add(name, .{ .import = .{ .file = name, .data = kept, .pick = @intCast(n) } });
            id.* = try p.keepDoc(d);
            const own = clean(try p.al().dupe(u8, t.name(n)));
            p.state.parts = try added(Part, p.al(), p.state.parts, .{ .id = id.*, .name = try p.free(if (own.len > 0) own else stem) });
        }
        const sets = try gpa.alloc(u32, t.groups());
        defer gpa.free(sets);
        for (sets, 0..) |*id, n| {
            const g = t.group(n);
            id.* = p.number();
            const own = clean(try p.al().dupe(u8, g.name));
            p.state.groups = try added(Group, p.al(), p.state.groups, .{ .id = id.*, .name = try p.freeGroup(if (own.len > 0) own else "Group"), .parent = if (g.parent) |q| sets[q] else null });
        }
        const items = try p.al().alloc(Item, t.items());
        for (items, 0..) |*o, n| {
            const i = t.item(n);
            const q = p.part(ids[i.part]);
            const seen = for (items[0..n]) |x| {
                if (x.part == q.id) break true;
            } else false;
            o.* = .{ .id = p.number(), .part = q.id, .name = if (seen) try p.free(q.name) else q.name, .at = i.at, .group = if (i.group) |g| sets[g] else null };
            p.state.items = items[0 .. n + 1];
        }
        p.state.groups = try p.filled(p.state.items, p.state.groups);
        var tops: usize = 0;
        var top: u32 = 0;
        for (p.state.groups) |g| if (g.parent == null) {
            tops += 1;
            top = g.id;
        };
        const loose = for (items) |i| {
            if (i.group == null) break true;
        } else false;
        if (tops == 1 and !loose) try p.unbind(top);
        p.forget();
        return p;
    }

    pub fn toStep(p: *const Project, a: std.mem.Allocator, title: [:0]const u8, only: ?[]const u32, left: *usize) ![]u8 {
        var arena: std.heap.ArenaAllocator = .init(a);
        defer arena.deinit();
        const s = arena.allocator();
        var shapes: std.ArrayListUnmanaged(*k.Shape) = .empty;
        defer for (shapes.items) |x| x.drop();
        var titles: std.ArrayListUnmanaged([*:0]const u8) = .empty;
        var known: std.AutoHashMapUnmanaged(u32, i32) = .empty;
        var items: std.ArrayListUnmanaged(k.Item) = .empty;
        var sets: std.ArrayListUnmanaged(k.Set) = .empty;
        var set_ids: std.ArrayListUnmanaged(u32) = .empty;
        const used = struct {
            fn used(q: *const Project, al_: std.mem.Allocator, out: *std.ArrayListUnmanaged(k.Set), ids: *std.ArrayListUnmanaged(u32), g: ?u32) !i32 {
                const id = g orelse return -1;
                if (std.mem.indexOfScalar(u32, ids.items, id)) |n| return @intCast(n);
                const one = q.group(id).?;
                const parent = try used(q, al_, out, ids, one.parent);
                try ids.append(al_, id);
                try out.append(al_, .{ .parent = parent, .pad = 0, .name = (try al_.dupeZ(u8, one.name)).ptr });
                return @intCast(out.items.len - 1);
            }
        }.used;
        for (p.state.items) |i| {
            if (if (only) |o| std.mem.indexOfScalar(u32, o, i.id) == null else i.hidden) continue;
            const solid = p.of(i.part).solid() orelse continue;
            if (solid.loose() != null) {
                left.* += 1;
                continue;
            }
            const at = try known.getOrPut(s, i.part);
            if (!at.found_existing) {
                at.value_ptr.* = @intCast(shapes.items.len);
                try shapes.append(s, try painted(s, solid, p.part(i.part).material));
                try titles.append(s, try s.dupeZ(u8, p.part(i.part).name));
            }
            try items.append(s, .{ .group = try used(p, s, &sets, &set_ids, i.group), .part = at.value_ptr.*, .m = i.at.m, .name = try s.dupeZ(u8, i.name) });
        }
        if (items.items.len == 0) return if (left.* > 0) error.Loose else error.Nothing;
        if (items.items.len == 1 and i_still(items.items[0])) return shapes.items[0].toStep(a, title);
        return k.Tree.write(a, shapes.items, titles.items, items.items, sets.items, title);
    }
    fn i_still(i: k.Item) bool {
        return (m.Place{ .m = i.m }).still();
    }
    pub fn flat(p: *const Project, a: std.mem.Allocator, only: ?[]const u32) !*k.Shape {
        var shapes: std.ArrayListUnmanaged(*k.Shape) = .empty;
        defer shapes.deinit(a);
        defer for (shapes.items) |x| x.drop();
        for (p.state.items) |i| {
            if (if (only) |o| std.mem.indexOfScalar(u32, o, i.id) == null else i.hidden) continue;
            const solid = p.of(i.part).solid() orelse continue;
            const own = try painted(a, solid, p.part(i.part).material);
            defer own.drop();
            const at = try own.placed(i.at, 0);
            shapes.append(a, at) catch |e| {
                at.drop();
                return e;
            };
        }
        if (shapes.items.len == 0) return error.Nothing;
        return k.Shape.group(a, shapes.items);
    }
};
pub fn painted(a: std.mem.Allocator, s: *k.Shape, x: ?Material) !*k.Shape {
    const q = x orelse return s.keep();
    const name = try a.dupeZ(u8, q.name);
    defer a.free(name);
    return s.painted(q.color, q.look, name);
}
fn clean(s: []u8) []const u8 {
    if (!std.unicode.utf8ValidateSlice(s)) for (s) |*c| {
        if (c.* >= 0x80) c.* = '?';
    };
    for (s) |*c| if (c.* < 32) {
        c.* = ' ';
    };
    return std.mem.trim(u8, s[0..@min(s.len, 120)], " ");
}

pub const Seat = struct { skip: u32, into: m.Place };
pub const Scene = struct {
    a: std.mem.Allocator,
    parts: std.ArrayListUnmanaged(k.Part) = .empty,
    faces: std.ArrayListUnmanaged(k.Face) = .empty,
    edges: std.ArrayListUnmanaged(k.Edge) = .empty,
    first: std.ArrayListUnmanaged(struct { item: usize, face: usize, edge: usize }) = .empty,
    mesh: k.Mesh = undefined,
    stamp: u64 = 0,
    version: u64 = 0,

    pub fn deinit(s: *Scene) void {
        inline for (.{ &s.parts, &s.faces, &s.edges, &s.first }) |l| l.deinit(s.a);
    }
    pub fn refresh(s: *Scene, p: *const Project, held: []const u32, by: m.Place, seat: ?Seat) !?*const k.Mesh {
        var h = std.hash.Wyhash.init(1);
        if (seat) |q| {
            h.update(std.mem.asBytes(&q.skip));
            h.update(std.mem.asBytes(&q.into));
        }
        for (p.state.items) |i| {
            if (i.hidden) continue;
            const solid = p.of(i.part).solid();
            h.update(std.mem.asBytes(&i.id));
            h.update(std.mem.asBytes(&solid));
            h.update(std.mem.asBytes(&i.at));
            if (std.mem.indexOfScalar(u32, held, i.id) != null) h.update(std.mem.asBytes(&by));
            if (p.part(i.part).material) |x| {
                h.update(std.mem.asBytes(&x.color));
                h.update(std.mem.asBytes(&x.look));
            }
        }
        const stamp = h.final();
        if (stamp != s.stamp) {
            s.stamp = 0;
            try s.build(p, held, by, seat);
            s.stamp = stamp;
            s.version += 1;
        }
        return if (s.mesh.triangles == 0) null else &s.mesh;
    }
    fn build(s: *Scene, p: *const Project, held: []const u32, by: m.Place, seat: ?Seat) !void {
        inline for (.{ &s.parts, &s.faces, &s.edges, &s.first }) |l| l.clearRetainingCapacity();
        var all: k.Mesh = std.mem.zeroes(k.Mesh);
        all.lo = @splat(1e300);
        all.hi = @splat(-1e300);
        for (p.state.items, 0..) |i, n| {
            if (i.hidden or seat != null and seat.?.skip == i.id) continue;
            const g = (p.of(i.part).solid() orelse continue).mesh() catch continue;
            const own = if (std.mem.indexOfScalar(u32, held, i.id) != null) i.at.then(by) else i.at;
            const at = if (seat) |q| own.then(q.into) else own;
            const material = p.part(i.part).material;
            const face0 = s.faces.items.len;
            const edge0 = s.edges.items.len;
            const part0 = s.parts.items.len;
            try s.first.append(s.a, .{ .item = n, .face = face0, .edge = edge0 });
            for (g.parts[0..g.part_count]) |q| {
                var o = q;
                o.first_face += face0;
                o.first_edge += edge0;
                o.placed = 1;
                o.at = at.m;
                try s.parts.append(s.a, o);
                for (0..8) |c| {
                    const v = at.at(.{ if (c & 1 == 0) q.lo[0] else q.hi[0], if (c & 2 == 0) q.lo[1] else q.hi[1], if (c & 4 == 0) q.lo[2] else q.hi[2] });
                    for (0..3) |x| {
                        all.lo[x] = @min(all.lo[x], v[x]);
                        all.hi[x] = @max(all.hi[x], v[x]);
                    }
                }
            }
            for (g.faces[0..g.face_count]) |f| {
                var o = f;
                o.point = at.at(f.point);
                o.normal = at.turn(f.normal);
                o.center = at.at(f.center);
                if (material) |x| {
                    o.color = x.color;
                    o.look = x.look | k.c.CZ_COLORED;
                }
                try s.faces.append(s.a, o);
            }
            for (g.edges[0..g.edge_count]) |e| {
                var o = e;
                o.part += @intCast(part0);
                for (&o.faces) |*f| if (f.* >= 0) {
                    f.* += @intCast(face0);
                };
                o.center = at.at(e.center);
                o.axis = at.turn(e.axis);
                try s.edges.append(s.a, o);
            }
            all.triangles += g.triangles;
        }
        all.parts = s.parts.items.ptr;
        all.faces = s.faces.items.ptr;
        all.edges = s.edges.items.ptr;
        all.part_count = s.parts.items.len;
        all.face_count = s.faces.items.len;
        all.edge_count = s.edges.items.len;
        s.mesh = all;
    }
    pub const Own = struct { item: usize, spot: k.Spot };
    pub fn owner(s: *const Scene, q: k.Spot) ?Own {
        var i = s.first.items.len;
        while (i > 0) {
            i -= 1;
            const f = s.first.items[i];
            const from = if (q.edge) f.edge else f.face;
            if (q.i >= from) return .{ .item = f.item, .spot = .{ .edge = q.edge, .i = q.i - from } };
        }
        return null;
    }
};
