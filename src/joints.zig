const std = @import("std");
const m = @import("math.zig");
const Place = m.Place;

pub fn clamp(v: f64, lo: ?f64, hi: ?f64) f64 {
    const w = if (hi) |x| @min(v, x) else v;
    return if (lo) |x| @max(w, x) else w;
}
pub const Kind = enum { hinge, slider, fixed };
pub const Joint = struct {
    id: u32,
    kind: Kind = .hinge,
    a: u32,
    b: u32,
    o: [3]f64 = .{ 0, 0, 0 },
    d: [3]f64 = .{ 0, 0, 1 },
    seat: Place = .{},
    v: f64 = 0,
    lo: ?f64 = null,
    hi: ?f64 = null,

    pub fn motion(kind: Kind, o: m.V3, d: m.V3, v: f64) Place {
        return switch (kind) {
            .hinge => Place.turning(o, d, std.math.degreesToRadians(v)),
            .slider => Place.moving(m.scale(m.unit(d), v)),
            .fixed => .{},
        };
    }
    pub fn at(j: Joint, base: Place) Place {
        return j.seat.then(motion(j.kind, j.o, j.d, j.v)).then(base);
    }
    pub fn within(j: Joint, v: f64) f64 {
        return clamp(v, j.lo, j.hi);
    }
    fn turned(j: Joint) Joint {
        const s = j.seat.inverse();
        var o = j;
        o.a = j.b;
        o.b = j.a;
        o.o = s.at(j.o);
        o.d = -s.turn(j.d);
        o.seat = s;
        return o;
    }
};

pub fn holder(all: []const Joint, item: u32) ?usize {
    for (all, 0..) |j, i| if (j.a == item) return i;
    return null;
}
pub fn lead(all: []Joint, item: u32) void {
    const i = holder(all, item) orelse return;
    lead(all, all[i].b);
    all[i] = all[i].turned();
}
const Ids = std.ArrayListUnmanaged(u32);
fn has(l: *const Ids, id: u32) bool {
    return std.mem.indexOfScalar(u32, l.items, id) != null;
}
pub fn spread(a: std.mem.Allocator, all: []const Joint, ids: *Ids, down: bool) !void {
    var more = true;
    while (more) {
        more = false;
        for (all) |j| {
            const x = has(ids, j.a);
            const y = has(ids, j.b);
            if (x == y or x and down) continue;
            try ids.append(a, if (x) j.b else j.a);
            more = true;
        }
    }
}
pub fn mover(all: []const Joint, ids: []const u32) ?usize {
    var found: ?usize = null;
    for (ids) |id| {
        var now = id;
        const i = while (true) {
            const i = holder(all, now) orelse return null;
            now = all[i].b;
            if (all[i].kind != .fixed and std.mem.indexOfScalar(u32, ids, now) == null) break i;
        };
        if (found) |f| if (f != i) return null;
        found = i;
    }
    return found;
}
pub fn sound(all: []const Joint) bool {
    for (all, 0..) |j, i| {
        for (all[0..i]) |x| if (x.a == j.a or x.id == j.id) return false;
        var now = j.b;
        for (0..all.len) |_| now = all[holder(all, now) orelse break].b else return false;
    }
    return true;
}
