const std = @import("std");
const bz = @import("basicz");
const ui = @import("ui.zig");
const Touchpad = @import("touchpad.zig").Touchpad;

pub const Pump = struct {
    raw: bz.system.Input = .{},
    in: ui.Input = .{},
    wheel: i32 = 0,
    touchpad: ?Touchpad = null,
    held: bool = false,
    taps: std.BoundedArray(bool, 16) = .{},
    pressed_at: u64 = 0,
    place: [2]f32 = .{ -99, -99 },
    presses: [64]bz.system.Press = undefined,
    typed: [64]u21 = undefined,

    pub fn poll(p: *Pump, sys: bz.system.System, now: u64) bool {
        const r = &p.raw;
        r.press_count = 0;
        r.typed_count = 0;
        r.went_down = 0;
        const was = p.in;
        sys.poll(sys.ctx, r);
        const in = &p.in;
        in.x = @floatFromInt(r.mouse_x);
        in.y = @floatFromInt(r.mouse_y);
        const down = r.buttons | r.went_down;
        p.follow(r.buttons & 1 != 0, r.went_down & 1 != 0);
        if (p.taps.len > 0) in.left = p.taps.orderedRemove(0);
        in.right = down & 2 != 0;
        in.middle = down & 4 != 0;
        in.pressed = in.left and !was.left;
        in.released = !in.left and was.left;
        if (in.pressed) {
            in.double = now -% p.pressed_at < 500 and @abs(in.x - p.place[0]) + @abs(in.y - p.place[1]) < 20;
            p.pressed_at = if (in.double) 0 else now;
            p.place = .{ in.x, in.y };
        }
        in.wheel = @as(f32, @floatFromInt(r.mouse_z - p.wheel)) / 120;
        p.wheel = r.mouse_z;
        if (p.touchpad) |*t| {
            const move = t.poll(now);
            in.pan = move.pan;
            in.pinch = move.pinch;
            if (t.active(now)) in.wheel = 0;
        }
        in.space = r.keys[57];
        in.shift = r.keys[42] or r.keys[54];
        in.ctrl = r.keys[29] or r.keys[157] or r.keys[219] or r.keys[220];
        @memcpy(p.presses[0..r.press_count], r.presses[0..r.press_count]);
        for (p.presses[0..r.press_count]) |*q| q.ctrl = q.ctrl or in.ctrl;
        @memcpy(p.typed[0..r.typed_count], r.typed[0..r.typed_count]);
        in.down = &r.keys;
        in.keys = p.presses[0..r.press_count];
        in.typed = p.typed[0..r.typed_count];
        for (in.keys) |q| if (q.ctrl and !q.alt) {
            in.typed = &.{};
        };
        return in.x != was.x or in.y != was.y or in.left != was.left or in.right != was.right or in.middle != was.middle or in.wheel != 0 or in.pan[0] != 0 or in.pan[1] != 0 or in.pinch != 1 or in.shift != was.shift or in.space != was.space or in.keys.len > 0 or in.typed.len > 0;
    }

    fn follow(p: *Pump, now: bool, went: bool) void {
        if (went) {
            if (p.held) p.taps.append(false) catch {};
            p.taps.append(true) catch {};
            if (!now) p.taps.append(false) catch {};
        } else if (p.held and !now) p.taps.append(false) catch {};
        p.held = now;
    }
    pub fn waiting(p: *const Pump) bool {
        return p.taps.len > 0;
    }
};

test "a second tap that comes with the first one's release" {
    var p: Pump = .{};
    p.follow(true, true);
    p.follow(true, true);
    p.follow(false, false);
    try std.testing.expectEqualSlices(bool, &.{ true, false, true, false }, p.taps.slice());
}
test "a tap shorter than a frame, twice" {
    var p: Pump = .{};
    p.follow(false, true);
    p.follow(false, true);
    try std.testing.expectEqualSlices(bool, &.{ true, false, true, false }, p.taps.slice());
}
