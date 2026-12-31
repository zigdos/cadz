const std = @import("std");
const bz = @import("basicz");
const ui = @import("ui.zig");
const m = @import("math.zig");
const App = @import("app.zig").App;
const k = @import("kernel.zig");

const Player = struct {
    a: std.mem.Allocator,
    app: *App,
    in: ui.Input = .{},
    now: u64 = 1000,
    w: usize = 1280,
    h: usize = 800,
    keys: [1]bz.system.Press = undefined,
    typed: [1]u21 = undefined,
    mark: f64 = 0,
    spot: m.V3 = .{ 0, 0, 0 },
    spot_at: m.V3 = .{ 0, 0, 0 },
    said: std.ArrayList(ui.Canvas.Said),

    fn frame(p: *Player) !void {
        _ = try p.app.frame(p.in, p.w, p.h, p.now);
        if (!p.app.panelFits()) return error.PanelCut;
        p.now += 20;
        p.in.pressed = false;
        p.in.released = false;
        p.in.double = false;
        p.in.wheel = 0;
        p.in.pan = .{ 0, 0 };
        p.in.pinch = 1;
        p.in.keys = &.{};
        p.in.typed = &.{};
    }
    fn settle(p: *Player) !void {
        for (0..400) |_| {
            try p.frame();
            while (p.app.work != null or p.app.peek != null or p.app.fine.job != null) {
                p.app.sys.sleep(p.app.sys.ctx, 1);
                try p.frame();
            }
            if (p.app.goal == null and p.app.view.finished() and p.app.steady()) return;
        }
    }
    fn quiet(p: *Player) !void {
        if (p.app.work != null) p.app.toast_bad = false;
        while (p.app.work != null) {
            p.app.sys.sleep(p.app.sys.ctx, 1);
            try p.frame();
        }
        if (!p.app.toast_bad) return p.settle();
        @import("main.zig").print("{s}\n", .{p.app.toast.get()});
        return error.Failed;
    }
    fn button(p: *Player, which: []const u8, on: bool) void {
        if (std.mem.eql(u8, which, "right")) {
            p.in.right = on;
        } else if (std.mem.eql(u8, which, "middle")) {
            p.in.middle = on;
        } else {
            p.in.left = on;
            if (on) p.in.pressed = true else p.in.released = true;
        }
    }
    fn click(p: *Player, double: bool) !void {
        try p.settle();
        for (0..@as(usize, if (double) 2 else 1)) |i| {
            p.button("left", true);
            p.in.double = i == 1;
            try p.frame();
            p.button("left", false);
            p.in.double = i == 1;
            try p.frame();
        }
        try p.settle();
    }
    fn find(p: *Player, name: []const u8, field: bool) !ui.Rect {
        try p.settle();
        var i = p.said.items.len;
        while (i > 0) {
            i -= 1;
            const q = &p.said.items[i];
            if (std.mem.eql(u8, q.b[0..q.n], name) and (!field or q.r.x < @as(f32, @floatFromInt(p.w)) - 200 * p.app.ui.s)) return q.r;
        }
        return error.NotOnScreen;
    }
    fn press(p: *Player, name: []const u8, off: f32) !void {
        const r = try p.find(name, off == 150);
        p.in.x = if (off == 0) r.x + r.w / 2 else r.x + off * p.app.ui.s;
        p.in.y = r.y + r.h / 2;
        try p.click(false);
    }
    fn says(p: *Player, words: []const u8) !bool {
        try p.settle();
        var all: std.ArrayListUnmanaged(u8) = .empty;
        defer all.deinit(p.a);
        for (p.said.items) |*q| {
            try all.appendSlice(p.a, q.b[0..q.n]);
            try all.append(p.a, ' ');
        }
        return std.mem.indexOf(u8, all.items, words) != null;
    }
    fn write(p: *Player, words: []const u8) !void {
        var u = (try std.unicode.Utf8View.init(words)).iterator();
        while (u.nextCodepoint()) |c| {
            p.typed[0] = c;
            p.in.typed = &p.typed;
            try p.frame();
        }
    }
    fn gizmo(p: *Player) ?*@import("gizmo.zig").Gizmo {
        return switch (p.app.mode) {
            .assembly => &p.app.items.gizmo,
            .tool => |*q| &q.gizmo,
            .model => &p.app.body,
            else => null,
        };
    }
    fn key(p: *Player, name: []const u8) !void {
        const codes = .{ .esc = 1, .back = 14, .tab = 15, .enter = 28, .delete = 211, .a = 30, .s = 31, .d = 32, .f = 33, .h = 35, .l = 38, .z = 44, .c = 46, .v = 47, .n = 49, .q = 16, .e = 18, .r = 19, .y = 21, .i = 23, .o = 24, .home = 199, .left = 203, .right = 205, .up = 200, .down = 208, .f1 = 59, .f2 = 60, .@"[" = 26, .@"]" = 27, .g = 34, .@"1" = 2, .@"2" = 3, .@"3" = 4, .@"4" = 5, .@"5" = 6, .@"6" = 7, .@"7" = 8, .m = 50, .j = 36, .t = 20, .x = 45, .p = 25, .b = 48, .u = 22, .k = 37, .w = 17, .space = 57, .plus = 13, .minus = 12, .zero = 11 };
        var rest = name;
        const ctrl = std.mem.startsWith(u8, rest, "ctrl+");
        if (ctrl) rest = rest[5..];
        const shift = std.mem.startsWith(u8, rest, "shift+");
        if (shift) rest = rest[6..];
        inline for (@typeInfo(@TypeOf(codes)).@"struct".fields) |f| if (std.mem.eql(u8, f.name, rest)) {
            p.keys[0] = .{ .code = @field(codes, f.name), .shift = shift, .ctrl = ctrl, .alt = false };
            p.in.keys = &p.keys;
            p.in.ctrl = ctrl;
            if (!ctrl and f.name.len == 1) {
                p.typed[0] = f.name[0];
                p.in.typed = &p.typed;
            }
            try p.frame();
            p.in.ctrl = false;
            return p.settle();
        };
        return error.UnknownKey;
    }
    fn shot(p: *Player, name: []const u8) !void {
        try p.settle();
        try p.picture(name);
    }
    fn picture(p: *Player, name: []const u8) !void {
        var out: std.ArrayListUnmanaged(u8) = .empty;
        defer out.deinit(p.a);
        try out.writer(p.a).print("P6 {d} {d} 255\n", .{ p.w, p.h });
        for (p.app.px) |c| try out.appendSlice(p.a, &.{ @truncate(c >> 16), @truncate(c >> 8), @truncate(c) });
        if (!p.app.sys.write(p.app.sys.ctx, name, out.items)) return error.CantWrite;
    }

    fn monkey(p: *Player, seed: u64, steps: usize) !void {
        const bar = @import("bar.zig");
        const print = @import("main.zig").print;
        var from = std.Random.DefaultPrng.init(seed);
        const r = from.random();
        for (0..steps) |n| {
            try p.settle();
            if (p.app.modal == .files or p.app.modal == .confirm) {
                try p.key("esc");
                continue;
            }
            switch (r.uintLessThan(u8, 12)) {
                0, 1 => {
                    const c = r.enumValue(bar.Cmd);
                    switch (c) {
                        .new, .open, .insert, .save, .save_as, .@"export", .add_file => continue,
                        else => {},
                    }
                    if (!bar.usable(p.app, c)) continue;
                    print("{d}: run {s}\n", .{ n, @tagName(c) });
                    bar.hurry(p.app, c);
                },
                2, 3, 4 => {
                    if (p.said.items.len == 0) continue;
                    const q = p.said.items[r.uintLessThan(usize, p.said.items.len)];
                    const t = q.b[0..q.n];
                    const never = [_][]const u8{ "File", "Rename", "New", "Open", "Save", "Save as", "Export", "Settings", "Bodies from a file", "Add a file as a new part", "Add a part" };
                    if (for (never) |x| {
                        if (std.mem.eql(u8, x, t)) break true;
                    } else false) continue;
                    print("{d}: press {s}\n", .{ n, t });
                    p.in.x = q.r.x + q.r.w / 2 + (if (r.boolean()) 0 else 120 * p.app.ui.s);
                    p.in.y = q.r.y + q.r.h / 2;
                    try p.click(r.uintLessThan(u8, 6) == 0);
                },
                5, 6, 7 => {
                    const g = p.app.shownMesh() orelse {
                        p.in.x = 300 + r.float(f32) * 600;
                        p.in.y = 120 + r.float(f32) * 500;
                        print("{d}: click {d} {d}\n", .{ n, p.in.x, p.in.y });
                        try p.click(false);
                        continue;
                    };
                    if (g.face_count == 0) continue;
                    const q = p.app.cam.project(g.faces[r.uintLessThan(usize, g.face_count)].center);
                    p.in.x = @floatCast(std.math.clamp(q[0], 0, 1279));
                    p.in.y = @floatCast(std.math.clamp(q[1], 0, 799));
                    p.in.ctrl = r.boolean();
                    print("{d}: at {d} {d} {}\n", .{ n, p.in.x, p.in.y, p.in.ctrl });
                    if (r.uintLessThan(u8, 5) == 0) p.button("right", true) else try p.click(r.uintLessThan(u8, 8) == 0);
                    try p.frame();
                    p.button("right", false);
                    p.in.ctrl = false;
                },
                8 => {
                    const all = [_][]const u8{ "3", "-2", "0", "12", "0.5", "1000", "wall*2", "-", "10/3" };
                    const t = all[r.uintLessThan(usize, all.len)];
                    print("{d}: type {s}\n", .{ n, t });
                    try p.write(t);
                },
                9 => {
                    p.in.x = 300 + r.float(f32) * 600;
                    p.in.y = 120 + r.float(f32) * 500;
                    print("{d}: drag from {d} {d}\n", .{ n, p.in.x, p.in.y });
                    p.button("left", true);
                    try p.frame();
                    for (0..5) |_| {
                        p.in.x += r.float(f32) * 60 - 30;
                        p.in.y += r.float(f32) * 60 - 30;
                        try p.frame();
                    }
                    p.button("left", false);
                },
                else => {
                    const all = [_][]const u8{ "enter", "enter", "enter", "esc", "ctrl+z", "ctrl+z", "ctrl+y", "delete", "tab", "s", "e", "h", "m", "j", "k", "p", "w", "home", "ctrl+d", "l", "r", "c", "a", "o", "x", "d", "t", "b", "v" };
                    const t = all[r.uintLessThan(usize, all.len)];
                    print("{d}: key {s}\n", .{ n, t });
                    try p.key(t);
                },
            }
            try p.settle();
            for (p.app.project.state.parts) |x| if (p.app.project.of(x.id).solid()) |s| {
                const q = try s.measure();
                if (q.valid == 0 or !std.math.isFinite(q.volume)) return error.NotValid;
            };
        }
        for (0..400) |_| {
            if (p.app.modal != .none or p.app.mode != .model and p.app.mode != .assembly) try p.key("esc");
            try p.key("ctrl+z");
        }
        for (0..400) |_| try p.key("ctrl+y");
    }

    fn do(p: *Player, line: []const u8) !void {
        var it = std.mem.tokenizeScalar(u8, line, ' ');
        const what = it.next() orelse return;
        if (what[0] == '#') return;
        const rest = std.mem.trim(u8, line[what.len..], " ");
        const is = struct {
            fn is(x: []const u8, y: []const u8) bool {
                return std.mem.eql(u8, x, y);
            }
        }.is;
        if (is(what, "size")) {
            p.w = @intFromFloat(try num(&it));
            p.h = @intFromFloat(try num(&it));
            if (it.next()) |s| p.app.screen = try std.fmt.parseFloat(f32, s);
        } else if (is(what, "open")) {
            p.app.open(rest);
            try p.quiet();
            try p.quiet();
        } else if (is(what, "move") or is(what, "click") or is(what, "double")) {
            p.in.x = @floatCast(try num(&it));
            p.in.y = @floatCast(try num(&it));
            if (is(what, "move")) try p.settle() else try p.click(is(what, "double"));
        } else if (is(what, "chip") or is(what, "chip2")) {
            try p.settle();
            p.in.x = p.app.chips[0] + p.app.chips[1] * @as(f32, @floatCast(try num(&it)));
            p.in.y = @as(f32, @floatFromInt(p.h)) - 21 * p.app.ui.s;
            try p.click(is(what, "chip2"));
        } else if (is(what, "at") or is(what, "hover")) {
            try p.settle();
            const q = p.app.cam.project(.{ try num(&it), try num(&it), try num(&it) });
            p.in.x = @floatCast(q[0]);
            p.in.y = @floatCast(q[1]);
            if (is(what, "hover")) return p.settle();
            p.in.ctrl = std.mem.eql(u8, it.next() orelse "", "add");
            try p.click(false);
            p.in.ctrl = false;
        } else if (is(what, "drag")) {
            const which = it.next() orelse return error.BadLine;
            const dx: f32 = @floatCast(try num(&it));
            const dy: f32 = @floatCast(try num(&it));
            try p.settle();
            const zoom = it.next() != null;
            const off = if (p.gizmo()) |g| g.off else null;
            p.button(which, true);
            try p.frame();
            for (0..8) |i| {
                if (zoom and i == 4) p.in.wheel = 3;
                p.in.x += dx / 8;
                p.in.y += dy / 8;
                try p.frame();
                if (off) |o| if (p.gizmo()) |g| if (!std.meta.eql(o, g.off)) return error.Slid;
            }
            p.button(which, false);
            try p.settle();
        } else if (is(what, "shown") or is(what, "blank")) {
            try p.settle();
            const on = for (p.app.view.ids) |i| {
                if (i != 0) break true;
            } else false;
            if (on != is(what, "shown")) return error.Different;
        } else if (is(what, "spot")) {
            try p.settle();
            p.spot = .{ try num(&it), try num(&it), try num(&it) };
            p.spot_at = p.app.cam.project(p.spot);
        } else if (is(what, "arrows")) {
            try p.settle();
            const g = p.gizmo() orelse return error.Different;
            if (g.away() != std.mem.eql(u8, rest, "aside")) return error.Different;
        } else if (is(what, "stays")) {
            try p.settle();
            const q = p.app.cam.project(p.spot);
            try p.same("across", q[0], p.spot_at[0], 1);
            try p.same("down", q[1], p.spot_at[1], 1);
        } else if (is(what, "wheel")) {
            p.in.wheel = @floatCast(try num(&it));
            try p.settle();
        } else if (is(what, "pan") or is(what, "turn")) {
            p.in.pan = .{ @floatCast(try num(&it)), @floatCast(try num(&it)) };
            p.in.shift = is(what, "turn");
            try p.frame();
            p.in.shift = false;
            try p.settle();
        } else if (is(what, "pinch")) {
            p.in.pinch = @floatCast(try num(&it));
            try p.settle();
        } else if (is(what, "type")) {
            try p.write(rest);
        } else if (is(what, "press")) {
            try p.press(rest, 0);
        } else if (is(what, "trash")) {
            try p.press(rest, 220);
        } else if (is(what, "put")) {
            const at = std.mem.indexOf(u8, rest, " = ") orelse return error.BadLine;
            try p.press(rest[0..at], 150);
            p.app.ui.all = true;
            try p.write(rest[at + 3 ..]);
        } else if (is(what, "says")) {
            if (!try p.says(rest)) return error.NotSaid;
        } else if (is(what, "silent")) {
            if (try p.says(rest)) return error.Said;
        } else if (is(what, "monkey")) {
            const seed: u64 = @intFromFloat(try num(&it));
            try p.monkey(seed, @intFromFloat(try num(&it)));
        } else if (is(what, "key")) {
            try p.key(rest);
        } else if (is(what, "shot")) {
            try p.shot(rest);
        } else if (is(what, "save")) {
            p.app.save(rest);
            try p.quiet();
        } else if (is(what, "export")) {
            try p.settle();
            p.app.exportTo(rest);
            try p.quiet();
        } else if (is(what, "start")) {
            p.app.open(rest);
            try p.quiet();
        } else if (is(what, "snap")) {
            for (0..@intFromFloat(try num(&it))) |_| {
                p.app.sys.sleep(p.app.sys.ctx, 20);
                try p.frame();
            }
            try p.picture(it.next() orelse return error.BadLine);
        } else if (is(what, "speed")) {
            const sys = p.app.sys;
            const from = sys.millis(sys.ctx);
            for (0..20) |_| {
                p.app.cam.yaw += 0.05;
                try p.frame();
            }
            @import("main.zig").print("{d} ms a frame\n", .{(sys.millis(sys.ctx) - from) / 20});
        } else if (is(what, "run")) {
            try p.settle();
            const c = std.meta.stringToEnum(@import("bar.zig").Cmd, rest) orelse return error.UnknownCommand;
            if (!@import("bar.zig").usable(p.app, c)) return error.NotUsable;
            @import("bar.zig").hurry(p.app, c);
            try p.settle();
        } else if (is(what, "sketch")) {
            if (p.app.mode != .sketch) return error.Different;
            const c = std.meta.stringToEnum(@import("sketcher.zig").Cmd, rest) orelse return error.UnknownCommand;
            p.app.mode.sketch.run(p.app, c);
            try p.settle();
        } else if (is(what, "shapes") or is(what, "ties") or is(what, "free")) {
            if (p.app.mode != .sketch) return error.Different;
            const q = &p.app.mode.sketch;
            const n = if (is(what, "shapes")) q.set.entities.items.len else if (is(what, "ties")) q.set.rules.items.len else q.free;
            try p.same(what, @floatFromInt(n), try num(&it), 0);
        } else if (is(what, "ask")) {
            try p.settle();
            p.button("right", true);
            try p.frame();
            p.button("right", false);
            try p.settle();
        } else if (is(what, "menu")) {
            const c = p.app.context orelse return error.Different;
            try p.same("menu", @floatFromInt(c.n), try num(&it), 0);
        } else if (is(what, "recent")) {
            try p.same("recent", @floatFromInt(p.app.recent.items.len), try num(&it), 0);
        } else if (is(what, "joints")) {
            try p.same("joints", @floatFromInt(p.app.project.state.joints.len), try num(&it), 0);
        } else if (is(what, "bend")) {
            try p.same("bend", p.app.project.state.joints[0].v, try num(&it), 1e-9);
        } else if (is(what, "keep")) {
            if (p.app.keeper) |*q| q.deinit();
            p.app.keeper = try @import("keeper.zig").Keeper.init(p.a, p.app.sys, rest);
            p.app.asked = false;
            _ = p.app.tend(p.now);
            try p.settle();
        } else if (is(what, "tend")) {
            p.now += @intFromFloat(try num(&it));
            _ = p.app.tend(p.now);
            p.now += @import("keeper.zig").pause;
            _ = p.app.tend(p.now);
            p.app.keeper.?.wait();
            try p.frame();
        } else if (is(what, "unsaved")) {
            try p.same("unsaved", @floatFromInt(@intFromBool(p.app.project.dirty())), try num(&it), 0);
        } else if (is(what, "add")) {
            p.app.addFile(rest);
            try p.quiet();
        } else if (is(what, "groups")) {
            try p.same("groups", @floatFromInt(p.app.project.state.groups.len), try num(&it), 0);
        } else if (is(what, "row") or is(what, "row2") or is(what, "eye") or is(what, "fold")) {
            try p.settle();
            const r = @import("assembler.zig").Items.treeRect(p.app) orelse return error.Different;
            const s = p.app.ui.s;
            const n = try num(&it);
            const rows = p.app.items.rows.items;
            if (n >= @as(f64, @floatFromInt(rows.len))) return error.Different;
            const depth: f32 = @floatFromInt(rows[@intFromFloat(n)].depth);
            p.in.x = r.x + @as(f32, if (is(what, "eye")) 18 else if (is(what, "fold")) 42 + 14 * depth else 140) * s;
            p.in.y = r.y + (49 + 26 * @as(f32, @floatCast(n))) * s;
            p.in.ctrl = is(it.next() orelse "", "add");
            try p.click(is(what, "row2"));
            p.in.ctrl = false;
        } else if (is(what, "feature")) {
            const i = p.app.feature orelse return error.Different;
            if (!is(p.app.doc.features[i].name, rest)) return error.Different;
        } else if (is(what, "rows")) {
            try p.frame();
            try p.same("rows", @floatFromInt(p.app.items.rows.items.len), try num(&it), 0);
        } else if (is(what, "field")) {
            if (!is(p.app.ui.edit.get(), rest) or p.app.ui.focus == 0) {
                @import("main.zig").print("the field has \"{s}\", focus {d}\n", .{ p.app.ui.edit.get(), p.app.ui.focus });
                return error.Different;
            }
        } else if (is(what, "outlines")) {
            p.app.prefs.around_wire = is(rest, "on");
        } else if (is(what, "separately")) {
            p.app.separately = is(rest, "on");
        } else if (is(what, "only")) {
            p.app.only = is(rest, "on");
        } else if (is(what, "drawing")) {
            p.app.readDrawing(rest);
            try p.quiet();
        } else if (is(what, "items") or is(what, "parts") or is(what, "chosen") or is(what, "clashes")) {
            const n = if (is(what, "items")) p.app.project.state.items.len else if (is(what, "parts")) p.app.project.state.parts.len else if (is(what, "clashes")) p.app.clashes.items.len else if (p.app.whole) p.app.items.ids.items.len else p.app.faces.items.len + p.app.edges.items.len;
            try p.same(what, @floatFromInt(n), try num(&it), 0);
        } else if (is(what, "total")) {
            const s = try p.app.project.flat(p.a, null);
            defer s.drop();
            const v = try num(&it);
            const q = try s.measure();
            try p.same("total volume", q.volume, v, @max(1e-6, v * 1e-4));
        } else if (is(what, "corner")) {
            const s = try p.app.project.flat(p.a, null);
            defer s.drop();
            const q = try s.measure();
            for ([_]f64{ q.hi[0], q.hi[1], q.hi[2] }) |v| try p.same("corner", v, try num(&it), 1e-3);
        } else if (is(what, "scrolled")) {
            try p.frame();
            const top: f32 = if (p.app.modal == .files) @floatFromInt(p.app.modal.files.top) else p.app.items.top;
            try p.same("scrolled", @floatFromInt(@intFromBool(top > 0)), try num(&it), 0);
        } else if (is(what, "called")) {
            try p.settle();
            if (!is(p.app.name, rest)) {
                @import("main.zig").print("called {s}, not {s}\n", .{ p.app.name, rest });
                return error.Different;
            }
        } else if (is(what, "middle")) {
            const b = @import("assembler.zig").Items.box(p.app, p.app.items.ids.items) orelse return error.Different;
            const o = (b[0] + b[1]) * @as(@TypeOf(b[0]), @splat(0.5));
            for (0..3) |i| p.same("middle", o[i], try num(&it), 1e-3) catch |e| {
                @import("main.zig").print("middle {d:.4} {d:.4} {d:.4}\n", .{ o[0], o[1], o[2] });
                return e;
            };
        } else if (is(what, "finer")) {
            try p.settle();
            try p.same("finer", @floatFromInt(@intFromBool(p.app.fine.parts.count() > 0)), try num(&it), 0);
        } else if (is(what, "covered") or is(what, "faces")) {
            try p.settle();
            const g = p.app.shownMesh() orelse return error.NoSolid;
            const s = p.app.shownSolid() orelse return error.NoSolid;
            const areas = try p.a.alloc(f64, g.face_count);
            defer p.a.free(areas);
            @memset(areas, 0);
            var t: k.Triangles = .{ .g = p.app.finely(g) };
            while (t.next()) |q| areas[q.face] += m.len(m.cross(q.p[1] - q.p[0], q.p[2] - q.p[0])) / 2;
            var bad = false;
            for (areas, 0..) |v, i| {
                const f = g.faces[i];
                const true_ = s.area(i);
                const off = @abs(v - true_) > 0.02 + 0.04 * true_;
                bad = bad or off;
                if (off or is(what, "faces")) @import("main.zig").print("face {d} name {d} body {d} kind {d} at {d:.3} {d:.3} {d:.3} normal {d:.2} {d:.2} {d:.2} area {d:.3}, drawn {d:.3}\n", .{ i, f.name, k.partOf(g, i), f.kind, f.center[0], f.center[1], f.center[2], f.normal[0], f.normal[1], f.normal[2], true_, v });
            }
            if (bad and is(what, "covered")) return error.Different;
        } else if (is(what, "zoom")) {
            try p.settle();
            p.app.cam.target = .{ try num(&it), try num(&it), try num(&it) };
            p.app.cam.scale = try num(&it);
            try p.settle();
        } else if (is(what, "features")) {
            try p.same("features", @floatFromInt(p.app.doc.features.len), try num(&it), 0);
        } else if (is(what, "volume")) {
            const s = p.app.doc.solid() orelse return error.NoSolid;
            const q = try s.measure();
            if (q.valid == 0) return error.NotValid;
            const v = try num(&it);
            try p.same("volume", q.volume, v, @max(1e-6, v * 1e-4));
        } else if (is(what, "mark")) {
            p.mark = (try (p.app.doc.solid() orelse return error.NoSolid).measure()).volume;
        } else if (is(what, "gained")) {
            const by = (try (p.app.doc.solid() orelse return error.NoSolid).measure()).volume - p.mark;
            const lo = try num(&it);
            const hi = try num(&it);
            if (by >= lo and by <= hi) return;
            @import("main.zig").print("gained {d}\n", .{by});
            return error.Different;
        } else if (is(what, "bodies")) {
            try p.same("bodies", @floatFromInt(p.app.doc.bodyCount()), try num(&it), 0);
        } else if (is(what, "mode")) {
            if (!is(@tagName(p.app.mode), rest)) {
                @import("main.zig").print("mode is {s}, not {s}\n", .{ @tagName(p.app.mode), rest });
                return error.Different;
            }
        } else if (is(what, "sound")) {
            for (p.app.doc.features) |f| if (f.problem.len > 0) {
                @import("main.zig").print("{s}: {s}\n", .{ f.name, f.problem });
                return error.FeatureProblem;
            };
        } else return error.UnknownCommand;
    }
    fn same(_: *Player, name: []const u8, is: f64, should: f64, off: f64) !void {
        if (@abs(is - should) <= off) return;
        @import("main.zig").print("{s} is {d}, not {d}\n", .{ name, is, should });
        return error.Different;
    }
};
fn num(it: *std.mem.TokenIterator(u8, .scalar)) !f64 {
    return m.number(it.next() orelse return error.BadLine) orelse error.BadLine;
}

fn noDocs(_: *anyopaque, _: []const u8, _: []const u8) bool {
    return false;
}
pub fn run(a: std.mem.Allocator, given: bz.system.System, name: []const u8) !u8 {
    var sys = given;
    sys.docs = noDocs;
    const text = sys.read(sys.ctx, a, name) orelse return error.CantRead;
    defer a.free(text);
    const app = try App.init(a, sys);
    defer app.deinit();
    var p: Player = .{ .a = a, .app = app, .said = .init(a) };
    defer p.said.deinit();
    app.ui.c.log = &p.said;
    defer app.ui.c.log = null;
    defer {
        if (app.work) |w| w.stop();
        while (app.work != null) {
            sys.sleep(sys.ctx, 1);
            p.frame() catch {};
        }
    }
    for ([_][]const u8{ "build", "build/plays" }) |f| _ = sys.change(sys.ctx, .make_folder, f, "");
    var lines = std.mem.splitScalar(u8, text, '\n');
    var n: usize = 0;
    while (lines.next()) |l| {
        n += 1;
        p.do(std.mem.trim(u8, l, " \r")) catch |e| {
            @import("main.zig").print("{s}:{d}: {s}: {s}\n", .{ name, n, l, @errorName(e) });
            p.shot("failed.ppm") catch {};
            return 1;
        };
    }
    return 0;
}
