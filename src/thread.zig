const std = @import("std");
const m = @import("math.zig");

pub const Size = struct { d: f64, pitch: f64, drill: f64 };
pub const sizes = blk: {
    const raw = [_][3]f64{
        .{ 1.6, 0.35, 1.25 }, .{ 2, 0.4, 1.6 },    .{ 2.5, 0.45, 2.05 }, .{ 3, 0.5, 2.5 },   .{ 4, 0.7, 3.3 },
        .{ 5, 0.8, 4.2 },     .{ 6, 1, 5 },        .{ 8, 1.25, 6.8 },    .{ 10, 1.5, 8.5 },  .{ 12, 1.75, 10.2 },
        .{ 14, 2, 12 },       .{ 16, 2, 14 },      .{ 18, 2.5, 15.5 },   .{ 20, 2.5, 17.5 }, .{ 22, 2.5, 19.5 },
        .{ 24, 3, 21 },       .{ 27, 3, 24 },      .{ 30, 3.5, 26.5 },   .{ 33, 3.5, 29.5 }, .{ 36, 4, 32 },
        .{ 42, 4.5, 37.5 },   .{ 48, 5, 43 },      .{ 56, 5.5, 50.5 },   .{ 64, 6, 58 },
    };
    var all: [raw.len]Size = undefined;
    for (&all, raw) |*s, r| s.* = .{ .d = r[0], .pitch = r[1], .drill = r[2] };
    break :blk all;
};
pub fn width(s: Size, inside: bool) f64 {
    return if (inside) s.drill else s.d;
}
pub fn nearest(d: f64, inside: bool) Size {
    var best = sizes[0];
    for (sizes) |s| if (@abs(width(s, inside) - d) < @abs(width(best, inside) - d)) {
        best = s;
    };
    return best;
}
pub fn fits(s: Size, d: f64, pitch: f64, inside: bool) bool {
    const off = d - width(s, inside);
    return @abs(s.pitch - pitch) < 1e-6 and off > -0.12 * pitch and off < 0.08 * pitch;
}
pub fn depth(d: f64, pitch: f64, inside: bool) f64 {
    if (!inside) return 0.6134 * pitch;
    const s = nearest(d, true);
    return if (fits(s, d, pitch, true)) (s.d - d) / 2 else 0.5413 * pitch;
}

test "thread sizes" {
    const t = std.testing;
    try t.expectEqual(6, nearest(5, true).d);
    try t.expectEqual(6, nearest(6, false).d);
    try t.expect(fits(nearest(6, false), 6, 1, false));
    try t.expect(!fits(nearest(6, true), 6, 1.25, true));
    try t.expectApproxEqAbs(0.6, depth(6.8, 1.25, true), 1e-9);
}
