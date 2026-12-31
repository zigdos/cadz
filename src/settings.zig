const std = @import("std");
const bz = @import("basicz");
const ui = @import("ui.zig");
const k = @import("kernel.zig");
const theme = ui.theme;
const Rect = ui.Rect;

pub const version = "1.0.0";
const folder = "Software\\CADZ";

pub const Settings = struct {
    backdrop: u32 = 0xEDF1F6,
    gradient: bool = true,
    grid: bool = true,
    sketch_grid: bool = true,
    numbers: bool = true,
    around: bool = true,
    around_wire: bool = false,
    wire: bool = false,
    format: u32 = 0,
    hidden: bool = false,
    detail: u32 = k.best,
    scale: u32 = 0,
    unit: u32 = 0,
    round: bool = true,
    download: bool = true,
    nudge: u32 = 1000,
    tangent: bool = true,
    attach: bool = true,

    pub fn load(sys: bz.system.System) Settings {
        var s: Settings = .{};
        const get = sys.reg_get orelse return s;
        inline for (std.meta.fields(Settings)) |f| if (get(sys.ctx, folder, f.name)) |v| {
            @field(s, f.name) = if (f.type == bool) v != 0 else @as(u32, @bitCast(v)) & 0xFFFFFF;
        };
        s.detail = @min(s.detail, k.details.len - 1);
        s.format = @min(s.format, 6);
        s.unit = @min(s.unit, @import("meshes.zig").units.len - 1);
        if (s.scale != 0) s.scale = std.math.clamp(s.scale, smallest, largest);
        return s;
    }
    pub fn save(s: Settings, sys: bz.system.System) void {
        const set = sys.reg_set orelse return;
        inline for (std.meta.fields(Settings)) |f| {
            const v = @field(s, f.name);
            _ = set(sys.ctx, folder, f.name, if (f.type == bool) @intFromBool(v) else @intCast(v));
        }
    }
    pub fn step(s: *Settings, now: f32, up: bool) void {
        const at = @round(now * 100 / 25);
        s.scale = @intFromFloat(std.math.clamp((if (up) at + 1 else at - 1) * 25, smallest, largest));
    }
    pub fn bottom(s: Settings) u32 {
        if (!s.gradient) return s.backdrop;
        const c = parts(s.backdrop);
        return whole(.{ c[0] * 0.78, c[1] * 0.81, c[2] * 0.84 });
    }
};

const smallest = 75;
const largest = 400;
pub fn dark(color: u32) bool {
    const c = parts(color);
    return 0.3 * c[0] + 0.6 * c[1] + 0.1 * c[2] < 0.43;
}
fn parts(c: u32) [3]f32 {
    var o: [3]f32 = undefined;
    for (&o, [3]u5{ 16, 8, 0 }) |*x, at| x.* = @as(f32, @floatFromInt(c >> at & 255)) / 255;
    return o;
}
fn whole(c: [3]f32) u32 {
    var o: u32 = 0;
    for (c) |x| o = o << 8 | @as(u32, @intFromFloat(@round(std.math.clamp(x, 0, 1) * 255)));
    return o;
}

pub const Hsv = struct {
    h: f32,
    s: f32,
    v: f32,

    pub fn of(color: u32) Hsv {
        const c = parts(color);
        const high = @max(c[0], c[1], c[2]);
        const d = high - @min(c[0], c[1], c[2]);
        var h: f32 = 0;
        if (d > 0) h = if (high == c[0]) @mod((c[1] - c[2]) / d, 6) else if (high == c[1]) (c[2] - c[0]) / d + 2 else (c[0] - c[1]) / d + 4;
        return .{ .h = h / 6, .s = if (high > 0) d / high else 0, .v = high };
    }
    pub fn rgb(c: Hsv) u32 {
        var o: [3]f32 = undefined;
        for (&o, [3]f32{ 5, 3, 1 }) |*x, n| {
            const q = @mod(n + c.h * 6, 6);
            x.* = c.v * (1 - c.s * std.math.clamp(@min(q, 4 - q), 0, 1));
        }
        return whole(o);
    }
};

const swatches = [_]u32{ 0xEDF1F6, 0xFFFFFF, 0xF4EEE3, 0xBFD4E8, 0x8E959E, 0x4A5460, 0x2A2F37, 0x000000 };

pub const Window = struct {
    color: Hsv,

    pub fn frame(w: *Window, u: *ui.Ui, s: *Settings, wide: f32, high: f32) bool {
        const full = u.s;
        u.s = @min(full, high / 660, wide / 380);
        defer u.s = full;
        const z = u.s;
        const r: Rect = .{ .x = (wide - 360 * z) / 2, .y = (high - 636 * z) / 2, .w = 360 * z, .h = 636 * z };
        const x = r.x + 20 * z;
        const room = r.w - 40 * z;
        var y = r.y + 18 * z;
        back(u, r);
        u.c.bold(x, y, 18 * z, "Settings", theme.text);

        y += 38 * z;
        u.c.text(x, y, 14 * z, "Backdrop", theme.dim);
        y += 24 * z;
        for (swatches, 0..) |c, i| {
            const q: Rect = .{ .x = x + @as(f32, @floatFromInt(i)) * 41.4 * z, .y = y, .w = 30 * z, .h = 30 * z };
            u.c.round(q.inset(-2 * z), 7 * z, if (s.backdrop == c) theme.accent else if (u.over(q)) theme.dim else theme.line, 1);
            u.c.round(q, 5 * z, c, 1);
            if (u.clicked(q)) {
                s.backdrop = c;
                w.color = Hsv.of(c);
            }
        }
        y += 44 * z;
        const c = w.color;
        var changed = false;
        inline for (.{ "h", "s", "v" }, .{ "Hue", "Strength", "Brightness" }, 1..) |field, name, id| {
            u.c.textIn(.{ .x = x, .y = y, .w = 84 * z, .h = 24 * z }, 14 * z, name, theme.text);
            var ends: [96]u32 = undefined;
            for (&ends, 0..) |*e, i| {
                var q = c;
                @field(q, field) = @as(f32, @floatFromInt(i)) / 95;
                if (id == 1) q = .{ .h = q.h, .s = 0.8, .v = 0.95 };
                e.* = q.rgb();
            }
            changed = u.slider(id, .{ .x = x + 88 * z, .y = y, .w = room - 88 * z, .h = 24 * z }, &@field(w.color, field), &ends) or changed;
            y += 30 * z;
        }
        if (changed) s.backdrop = w.color.rgb();
        y += 2 * z;
        _ = u.check(.{ .x = x, .y = y, .w = room, .h = 26 * z }, "Darker toward the bottom", &s.gradient);

        y += 42 * z;
        u.c.text(x, y, 14 * z, "Grid", theme.dim);
        y += 22 * z;
        _ = u.check(.{ .x = x, .y = y, .w = room, .h = 26 * z }, "In the 3D view (G)", &s.grid);
        y += 30 * z;
        _ = u.check(.{ .x = x, .y = y, .w = room, .h = 26 * z }, "While sketching (G)", &s.sketch_grid);
        y += 30 * z;
        _ = u.check(.{ .x = x, .y = y, .w = room, .h = 26 * z }, "Coordinates in mm", &s.numbers);

        y += 42 * z;
        u.c.text(x, y, 14 * z, "Parts", theme.dim);
        y += 22 * z;
        _ = u.check(.{ .x = x, .y = y, .w = room, .h = 26 * z }, "Show the other parts while changing one", &s.around);
        y += 32 * z;
        pair(u, .{ .x = x, .y = y, .w = room, .h = 28 * z }, "Other parts", "Faded", &s.around_wire);
        y += 34 * z;
        pair(u, .{ .x = x, .y = y, .w = room, .h = 28 * z }, "Everything (W)", "Shaded", &s.wire);

        y += 46 * z;
        u.c.textIn(.{ .x = x, .y = y, .w = 130 * z, .h = 28 * z }, 14 * z, "Interface size", theme.text);
        if (u.button(.{ .x = x + 130 * z, .y = y, .w = 30 * z, .h = 28 * z }, "-", .plain)) s.step(full, false);
        var b: [8]u8 = undefined;
        u.c.centered(.{ .x = x + 160 * z, .y = y, .w = 58 * z, .h = 28 * z }, 14 * z, std.fmt.bufPrint(&b, "{d}%", .{@as(u32, @intFromFloat(@round(full * 100)))}) catch "", theme.text);
        if (u.button(.{ .x = x + 218 * z, .y = y, .w = 30 * z, .h = 28 * z }, "+", .plain)) s.step(full, true);
        if (u.button(.{ .x = x + 256 * z, .y = y, .w = room - 256 * z, .h = 28 * z }, "Auto", if (s.scale == 0) .chosen else .plain)) s.scale = 0;

        y = r.y + r.h - 50 * z;
        if (u.button(.{ .x = x, .y = y, .w = 110 * z, .h = 32 * z }, "Defaults", .plain)) {
            s.* = .{ .format = s.format, .hidden = s.hidden, .detail = s.detail, .unit = s.unit, .round = s.round, .download = s.download, .tangent = s.tangent, .attach = s.attach };
            w.color = Hsv.of(s.backdrop);
        }
        return u.button(.{ .x = r.x + r.w - 130 * z, .y = y, .w = 110 * z, .h = 32 * z }, "Close", .main) or left(u);
    }
};

pub fn about(u: *ui.Ui, wide: f32, high: f32) bool {
    const z = u.s;
    const r: Rect = .{ .x = @round((wide - 380 * z) / 2), .y = @round((high - 318 * z) / 2), .w = 380 * z, .h = 318 * z };
    back(u, r);
    ui.appIcon(&u.c, r.x + (r.w - 88 * z) / 2, r.y + 16 * z, 88 * z);
    const line = struct {
        fn at(q: Rect, y: f32, h: f32) Rect {
            return .{ .x = q.x, .y = q.y + y, .w = q.w, .h = h };
        }
    }.at;
    u.c.centered(line(r, 108 * z, 34 * z), 28 * z, "CADZ", theme.text);
    u.c.centered(line(r, 146 * z, 22 * z), 15 * z, "Version " ++ version, theme.text);
    for ([_][]const u8{ "Parts and assemblies from sketches and STEP files", "Geometry: Open CASCADE Technology, LGPL 2.1", "Window, input, and fonts: Basicz" }, 0..) |t, i|
        u.c.centered(line(r, (178 + 22 * @as(f32, @floatFromInt(i))) * z, 20 * z), 14 * z, t, theme.dim);
    return u.button(.{ .x = r.x + (r.w - 110 * z) / 2, .y = r.y + r.h - 50 * z, .w = 110 * z, .h = 32 * z }, "Close", .main) or left(u);
}

fn pair(u: *ui.Ui, r: Rect, name: []const u8, plain: []const u8, wire: *bool) void {
    u.c.textIn(r, 14 * u.s, name, theme.text);
    var at: usize = @intFromBool(wire.*);
    if (u.choice(.{ .x = r.x + 130 * u.s, .y = r.y, .w = r.w - 130 * u.s, .h = r.h }, &.{ plain, "Wireframe" }, &at)) wire.* = at == 1;
}
fn back(u: *ui.Ui, r: Rect) void {
    u.c.round(r.inset(-1), 9 * u.s, 0x15181C, 0.6);
    u.c.round(r, 8 * u.s, theme.panel, 1);
}
fn left(u: *const ui.Ui) bool {
    return u.in.key(ui.Key.esc) or u.in.key(ui.Key.enter);
}

test "colors go to sliders and back" {
    for (swatches ++ [_]u32{ 0xFF0000, 0x00FF00, 0x0000FF, 0x123456, 0xC08040 }) |c| try std.testing.expectEqual(c, Hsv.of(c).rgb());
    try std.testing.expect(!dark((Settings{}).backdrop));
    try std.testing.expect(dark(0x2A2F37));
}
