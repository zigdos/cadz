const std = @import("std");
const host = @import("host");
const m = @import("math.zig");
const k = @import("kernel.zig");
const Camera = @import("render.zig").Camera;

const Own = *const anyopaque;
const most = 600_000;

const Entry = struct { new: *k.Fine, old: ?*const k.Fine, got: enum { nothing, new, old } = .nothing };
const Job = struct {
    all: std.AutoArrayHashMapUnmanaged(Own, Entry) = .empty,
    within: f64,
    stopping: std.atomic.Value(bool) = .init(false),
    done: std.atomic.Value(bool) = .init(false),

    fn run(arg: *anyopaque) void {
        const j: *Job = @ptrCast(@alignCast(arg));
        var triangles: usize = 0;
        for (j.all.values()) |*e| {
            if (j.stopping.load(.monotonic) or triangles > most) break;
            e.got = switch (k.c.cz_fine_make(e.new, e.old, j.within)) {
                1 => .new,
                2 => .old,
                else => .nothing,
            };
            triangles += switch (e.got) {
                .new => k.fineTriangles(e.new),
                .old => k.fineTriangles(e.old.?),
                .nothing => 0,
            };
        }
        j.done.store(true, .release);
    }
};

pub const Refiner = struct {
    a: std.mem.Allocator,
    parts: std.AutoHashMapUnmanaged(Own, *k.Fine) = .empty,
    job: ?*Job = null,
    key: u64 = 0,
    version: u64 = 0,
    shown: [2]struct { parts: std.ArrayListUnmanaged(k.Part) = .empty, mesh: k.Mesh = undefined } = .{ .{}, .{} },

    pub fn deinit(q: *Refiner) void {
        q.clear();
        q.parts.deinit(q.a);
        for (&q.shown) |*s| s.parts.deinit(q.a);
    }
    pub fn clear(q: *Refiner) void {
        var it = q.parts.valueIterator();
        while (it.next()) |f| k.c.cz_fine_free(f.*);
        q.parts.clearRetainingCapacity();
        q.version += 1;
        q.key = 0;
    }

    pub fn of(q: *Refiner, g: *const k.Mesh, slot: u1) *const k.Mesh {
        if (q.parts.count() == 0) return g;
        const s = &q.shown[slot];
        s.parts.clearRetainingCapacity();
        s.parts.appendSlice(q.a, g.parts[0..g.part_count]) catch return g;
        var any = false;
        for (s.parts.items) |*p| if (p.own) |own| if (q.parts.get(own)) |f| {
            k.c.cz_fine_use(f, p);
            any = true;
        };
        if (!any) return g;
        s.mesh = g.*;
        s.mesh.parts = s.parts.items.ptr;
        return &s.mesh;
    }

    pub fn part(q: *const Refiner, p: k.Part) k.Part {
        var o = p;
        if (p.own) |own| if (q.parts.get(own)) |f| k.c.cz_fine_use(f, &o);
        return o;
    }
    pub fn start(q: *Refiner, all: []const ?*const k.Mesh, c: Camera, w: f64, h: f64, key: u64) void {
        if (q.job != null or q.key == key) return;
        q.key = key;
        const j = q.a.create(Job) catch return;
        j.* = .{ .within = std.math.clamp(@exp2(@round(@log2(0.25 / c.scale))), 2e-5, 1) };
        for (all) |g| if (g) |o| q.gather(j, o, c, w, h) catch break;
        q.job = j;
        k.c.cz_fine_stop(0);
        if (j.all.count() == 0) j.done.store(true, .release) else if (!host.spawn(Job.run, j)) Job.run(j);
    }
    fn gather(q: *Refiner, j: *Job, g: *const k.Mesh, c: Camera, w: f64, h: f64) !void {
        for (g.parts[0..g.part_count]) |*p| {
            const own = p.own orelse continue;
            const at: m.Place = if (p.placed != 0) .{ .m = p.at } else .{};
            const right = at.back(c.right());
            const up = at.back(c.up());
            const target = at.inverse().at(c.target) + m.scale(right, (w / 2 - c.cx) / c.scale) + m.scale(up, (c.cy - h / 2) / c.scale);
            const wide = 0.6 * w / c.scale;
            const high = 0.6 * h / c.scale;
            const mid = m.scale(@as(m.V3, p.lo) + @as(m.V3, p.hi), 0.5) - target;
            const half = m.scale(@as(m.V3, p.hi) - @as(m.V3, p.lo), 0.5);
            if (@abs(m.dot(mid, right)) > wide + @reduce(.Add, @abs(right) * half)) continue;
            if (@abs(m.dot(mid, up)) > high + @reduce(.Add, @abs(up) * half)) continue;
            const e = try j.all.getOrPut(q.a, own);
            if (!e.found_existing) e.value_ptr.* = .{ .new = k.c.cz_fine_of(own).?, .old = q.parts.get(own) };
            k.c.cz_fine_look(e.value_ptr.new, &.{ .right = right, .up = up, .at = target, .wide = wide, .high = high });
        }
    }
    pub fn stop(q: *Refiner) void {
        const j = q.job orelse return;
        if (j.stopping.swap(true, .monotonic)) return;
        k.c.cz_fine_stop(1);
    }
    pub fn halt(q: *Refiner, sys: anytype) void {
        q.stop();
        while (q.job != null) {
            q.collect();
            if (q.job != null) sys.sleep(sys.ctx, 1);
        }
    }
    pub fn collect(q: *Refiner) void {
        const j = q.job orelse return;
        if (!j.done.load(.acquire)) return;
        q.job = null;
        defer {
            j.all.deinit(q.a);
            q.a.destroy(j);
        }
        if (j.stopping.load(.monotonic)) {
            q.key = 0;
            for (j.all.values()) |e| k.c.cz_fine_free(e.new);
            return;
        }
        var changed = false;
        var it = q.parts.iterator();
        var gone: std.ArrayListUnmanaged(Own) = .empty;
        defer gone.deinit(q.a);
        while (it.next()) |old| {
            if (j.all.get(old.key_ptr.*)) |e| if (e.got == .old) continue;
            k.c.cz_fine_free(old.value_ptr.*);
            old.value_ptr.* = undefined;
            gone.append(q.a, old.key_ptr.*) catch @panic("Out of memory");
            changed = true;
        }
        for (gone.items) |x| _ = q.parts.remove(x);
        for (j.all.keys(), j.all.values()) |own, e| {
            if (e.got == .new) if (q.parts.put(q.a, own, e.new)) {
                changed = true;
                continue;
            } else |_| {};
            k.c.cz_fine_free(e.new);
        }
        if (changed) q.version += 1;
    }
};
