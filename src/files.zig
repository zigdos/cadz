const std = @import("std");
const bz = @import("basicz");
const ui = @import("ui.zig");
const host = @import("host");
const k = @import("kernel.zig");
const meshes = @import("meshes.zig");
const App = @import("app.zig").App;
const Key = ui.Key;
const theme = ui.theme;
const Entry = bz.system.Entry;

pub const Purpose = enum { open, insert, save, @"export", part, drawing };
const formats = [_][]const u8{ "STEP", "STL", "GLB", "OBJ", "X", "DXF", "SVG" };
const endings = [_][]const u8{ ".step", ".stl", ".glb", ".obj", ".x", ".dxf", ".svg" };

pub const Dialog = struct {
    what: Purpose,
    arena: std.heap.ArenaAllocator,
    entries: []Entry = &.{},
    chosen: ?usize = null,
    top: usize = 0,
    roll: f32 = 0,
    name: ui.Text = .{},
    format: usize = 0,
    folder: ui.Text = .{},
    problem: []const u8 = "",
    replacing: bool = false,
    deleting: bool = false,

    pub const Done = union(enum) { no, cancel, file: []const u8 };

    pub fn init(app: *App, what: Purpose, name: []const u8) Dialog {
        var d: Dialog = .{ .what = what, .arena = .init(app.a) };
        d.name.set(name);
        if (what == .@"export") d.format = app.prefs.format;
        d.read(app);
        if (what == .save or what == .@"export") app.ui.focusOn(800, name);
        return d;
    }
    pub fn deinit(d: *Dialog) void {
        d.arena.deinit();
    }
    fn read(d: *Dialog, app: *App) void {
        _ = d.arena.reset(.retain_capacity);
        d.chosen = null;
        d.top = 0;
        var b: [512]u8 = undefined;
        d.folder.set(if (host.alone) (if (d.what == .@"export") "It goes to your downloads" else "Projects kept in this browser") else app.sys.folder(app.sys.ctx, &b));
        const al = d.arena.allocator();
        var out: std.ArrayListUnmanaged(Entry) = .empty;
        for (app.sys.list(app.sys.ctx, al)) |e| {
            if (e.name.len == 0 or (e.name[0] == '.' and !std.mem.eql(u8, e.name, ".."))) continue;
            if (host.alone and (e.folder or d.what == .@"export")) continue;
            if (e.folder or d.shows(e.name)) out.append(al, e) catch break;
        }
        std.sort.block(Entry, out.items, {}, struct {
            fn less(_: void, x: Entry, y: Entry) bool {
                if (x.folder != y.folder) return x.folder;
                return std.ascii.lessThanIgnoreCase(x.name, y.name);
            }
        }.less);
        d.entries = out.items;
    }
    fn shows(d: *const Dialog, name: []const u8) bool {
        if (d.what == .@"export") return if (d.format == 0) isStep(name) else has(name, endings[d.format]);
        return opens(d.what, name) or (d.what != .save and d.what != .drawing and foreign(name));
    }
    fn mesh(d: *const Dialog) bool {
        return d.what == .@"export" and d.format >= 1 and d.format <= 4;
    }
    fn measured(d: *const Dialog) bool {
        return d.what == .@"export" and (d.format == 3 or d.format == 4);
    }
    fn flat(d: *const Dialog) bool {
        return d.what == .@"export" and d.format > 4;
    }
    fn enter(d: *Dialog, app: *App, folder: []const u8) void {
        if (app.sys.change(app.sys.ctx, .set_folder, folder, "")) {
            d.read(app);
            app.rememberFolder();
            d.problem = "";
        } else d.problem = "This folder can't be opened";
    }
    fn accept(d: *Dialog, app: *App) Done {
        const typed = std.mem.trim(u8, d.name.get(), " ");
        if (typed.len == 0) return .no;
        if (app.sys.kind(app.sys.ctx, typed) == .folder) {
            const al = d.arena.allocator();
            const to = al.dupe(u8, typed) catch return .no;
            d.name.set("");
            d.enter(app, to);
            return .no;
        }
        const al = d.arena.allocator();
        const ending: []const u8 = switch (d.what) {
            .open, .insert, .part, .drawing => "",
            .save => ".cadz",
            .@"export" => endings[d.format],
        };
        if (ending.len == 0 and foreign(typed)) {
            d.problem = closed;
            return .no;
        }
        if (ending.len == 0) return .{ .file = typed };
        const typed_full = if (has(typed, ending) or (d.what == .@"export" and d.format == 0 and isStep(typed))) typed else std.mem.concat(al, u8, &.{ typed, ending }) catch return .no;
        const full = if (host.alone and d.what == .@"export") std.mem.concat(al, u8, &.{ host.outgoing ++ "/", typed_full }) catch return .no else typed_full;
        if (host.alone and d.what == .@"export") {
            _ = app.sys.change(app.sys.ctx, .make_folder, host.outgoing, "");
            return .{ .file = full };
        }
        if (!d.replacing and d.what == .@"export" and app.eachAlone(full)) {
            const n = app.countTaken(full);
            if (n == 0) return .{ .file = full };
            d.replacing = true;
            d.problem = std.fmt.allocPrint(al, "{d} of these files {s}. Press again to replace.", .{ n, if (n == 1) "exists" else "exist" }) catch "Some files exist. Press again to replace them.";
            return .no;
        }
        if (!d.replacing and app.sys.kind(app.sys.ctx, full) == .file) {
            d.replacing = true;
            d.problem = "This file exists. Press again to replace it.";
            return .no;
        }
        return .{ .file = full };
    }

    fn kept(d: *Dialog, app: *App, x: f32, y: f32) void {
        const u = &app.ui;
        const s = u.s;
        if (d.what == .save) {
            if (u.check(.{ .x = x, .y = y, .w = 300 * s, .h = 34 * s }, "Also download it", &app.prefs.download)) app.savePrefs();
            return;
        }
        const i = d.chosen orelse return;
        if (d.what != .open) return;
        const name = d.entries[i].name;
        if (u.button(.{ .x = x, .y = y, .w = 104 * s, .h = 34 * s }, "Download", .plain)) app.download(name);
        if (!u.button(.{ .x = x + 114 * s, .y = y, .w = 120 * s, .h = 34 * s }, if (d.deleting) "Really delete" else "Delete", if (d.deleting) .danger else .plain)) return;
        if (!d.deleting) {
            d.deleting = true;
            return;
        }
        _ = app.sys.change(app.sys.ctx, .delete, name, "");
        d.deleting = false;
        d.name.set("");
        d.read(app);
    }
    pub fn frame(d: *Dialog, app: *App) Done {
        const u = &app.ui;
        const s = u.s;
        const w = @min(640 * s, app.wide() - 40 * s);
        const listed = !(host.alone and d.what == .@"export");
        const whole = d.what == .@"export" and !d.flat() and app.whole;
        const extra = (if (d.mesh() or d.flat()) 42 * s else 0) + (if (d.measured()) 42 * s else 0) + (if (whole) 42 * s else 0) + (if (d.what == .@"export") 42 * s else 0);
        const h = if (listed) @min(520 * s, app.high() - 40 * s) else 168 * s + extra;
        const r: ui.Rect = .{ .x = (app.wide() - w) / 2, .y = (app.high() - h) / 2, .w = w, .h = h };
        u.c.round(.{ .x = r.x - 1, .y = r.y - 1, .w = w + 2, .h = h + 2 }, 9 * s, theme.line, 1);
        u.c.round(r, 8 * s, theme.panel, 1);
        const x = r.x + 18 * s;
        const inner = w - 36 * s;
        u.c.bold(x, r.y + 14 * s, 18 * s, switch (d.what) {
            .open => "Open",
            .insert => "Insert a file into this part",
            .save => "Save",
            .@"export" => "Export",
            .part => "Add a file as a new part",
            .drawing => "Add a DXF drawing to this sketch",
        }, theme.text);
        const folder = d.folder.get();
        var from: usize = 0;
        while (from < folder.len and u.c.width(13 * s, folder[from..]) > inner) from += 1;
        while (from < folder.len and folder[from] & 0xC0 == 0x80) from += 1;
        u.c.text(x, r.y + 42 * s, 13 * s, folder[from..], theme.dim);

        if (host.alone and d.what != .save and d.what != .@"export" and u.button(.{ .x = r.x + w - 218 * s, .y = r.y + 14 * s, .w = 200 * s, .h = 34 * s }, "From this computer...", .plain)) {
            app.bring();
            return .no;
        }
        const list: ui.Rect = .{ .x = x, .y = r.y + 64 * s, .w = inner, .h = h - 168 * s - extra };
        if (listed) u.c.round(list, 5 * s, theme.field, 1);
        const row = 28 * s;
        const fits: usize = @intFromFloat(@max(1, @floor((list.h - 8 * s) / row)));
        const most = d.entries.len -| fits;
        if (u.over(list)) {
            d.roll = if (u.in.wheel == 0 and u.in.pan[1] == 0) d.roll else d.roll - u.in.wheel * 3 - u.in.pan[1] / row;
            const by = @trunc(d.roll);
            d.roll -= by;
            d.top = @intFromFloat(std.math.clamp(@as(f32, @floatFromInt(d.top)) + by, 0, @as(f32, @floatFromInt(most))));
        }
        d.top = @min(d.top, most);
        const long = d.entries.len > fits;
        if (long) {
            var at: f32 = @floatFromInt(d.top);
            _ = u.scrollbar(801, .{ .x = list.x + list.w - 14 * s, .y = list.y + 2 * s, .w = 14 * s, .h = list.h - 4 * s }, &at, @floatFromInt(d.entries.len), @floatFromInt(fits));
            if (u.grip == 801) d.top = @min(most, @as(usize, @intFromFloat(@round(at))));
        }
        var go: ?usize = null;
        for (d.entries[d.top..@min(d.entries.len, d.top + fits)], d.top..) |e, i| {
            const q: ui.Rect = .{ .x = list.x + 4 * s, .y = list.y + 4 * s + row * @as(f32, @floatFromInt(i - d.top)), .w = list.w - (if (long) @as(f32, 20) else 8) * s, .h = row };
            if (d.chosen == i) u.c.round(q, 4 * s, theme.accent, 0.5) else if (u.over(q)) u.c.round(q, 4 * s, theme.raised, 1);
            const up = std.mem.eql(u8, e.name, "..");
            ui.icon(&u.c, if (up) .up else if (e.folder) .folder else .file, q.x + 6 * s, q.y + 5 * s, 18 * s, if (e.folder) theme.orange else theme.dim);
            u.c.textIn(.{ .x = q.x + 32 * s, .y = q.y, .w = q.w - 130 * s, .h = q.h }, 15 * s, if (up) "Up one folder" else e.name, theme.text);
            if (!e.folder) {
                var b: [32]u8 = undefined;
                const t = std.fmt.bufPrint(&b, "{d} KB", .{(e.size + 1023) / 1024}) catch "";
                u.c.textIn(.{ .x = q.x + q.w - u.c.width(13 * s, t) - 8 * s, .y = q.y, .w = 100 * s, .h = q.h }, 13 * s, t, theme.dim);
            }
            if (u.clicked(q)) {
                if (d.chosen == i and u.in.double or e.folder and u.in.double) go = i;
                d.chosen = i;
                d.replacing = false;
                d.deleting = false;
                if (!e.folder) d.name.set(e.name);
            }
        }
        if (listed and (d.entries.len == 0 or (d.entries.len == 1 and d.entries[0].folder))) u.c.centered(list, 15 * s, if (host.alone) "Nothing saved here yet" else "Nothing here that CADZ opens", theme.dim);

        const under = r.y + h - 94 * s;
        const y = if (d.what == .@"export") under - 42 * s else under;
        if (d.measured()) {
            const at = y - 84 * s;
            var names: [meshes.units.len][]const u8 = undefined;
            for (&names, meshes.units) |*n, q| n.* = q.name;
            var unit: usize = app.prefs.unit;
            u.c.textIn(.{ .x = x, .y = at, .w = 50 * s, .h = 32 * s }, 14 * s, "Units", theme.text);
            if (u.choice(.{ .x = x + 54 * s, .y = at, .w = 270 * s, .h = 32 * s }, &names, &unit)) {
                app.prefs.unit = @intCast(unit);
                app.savePrefs();
            }
            u.c.textIn(.{ .x = x + 334 * s, .y = at, .w = inner - 334 * s, .h = 32 * s }, 13 * s, "One unit in the file. The format itself doesn't say.", theme.dim);
        }
        if (d.mesh()) {
            var at: usize = app.prefs.detail;
            var names: [k.details.len][]const u8 = undefined;
            for (&names, k.details) |*n, q| n.* = q.name;
            u.c.textIn(.{ .x = x, .y = y - 42 * s, .w = 50 * s, .h = 32 * s }, 14 * s, "Detail", theme.text);
            if (u.choice(.{ .x = x + 54 * s, .y = y - 42 * s, .w = 270 * s, .h = 32 * s }, &names, &at)) {
                app.prefs.detail = @intCast(at);
                app.savePrefs();
            }
            u.c.textIn(.{ .x = x + 334 * s, .y = y - 42 * s, .w = inner - 334 * s, .h = 32 * s }, 13 * s, k.details[at].about, theme.dim);
        }
        if (d.flat()) {
            const source = app.drawingSource();
            const row_: ui.Rect = .{ .x = x, .y = y - 42 * s, .w = inner, .h = 32 * s };
            u.c.textIn(row_, 14 * s, switch (source) {
                .sketch => "The chosen sketch, in mm, 1:1",
                .face => "The outline of the chosen face, in mm, 1:1",
                .view => "The view as you see it, in mm, 1:1",
            }, theme.text);
            if (source == .view and u.check(.{ .x = x + inner - 190 * s, .y = row_.y, .w = 190 * s, .h = row_.h }, "Hidden lines, dashed", &app.prefs.hidden)) app.savePrefs();
        }
        if (whole) {
            const at = under - extra;
            const some = app.items.ids.items.len;
            const had = [2]bool{ app.separately, app.only };
            var b: [60]u8 = undefined;
            if (some > 0) _ = u.check(.{ .x = x, .y = at, .w = inner / 2, .h = 32 * s }, std.fmt.bufPrint(&b, "Only the chosen parts ({d})", .{some}) catch "", &app.only) else u.c.textIn(.{ .x = x, .y = at, .w = inner / 2, .h = 32 * s }, 14 * s, "The whole assembly", theme.text);
            _ = u.check(.{ .x = x + inner / 2, .y = at, .w = inner / 2, .h = 32 * s }, "Each part in its own file", &app.separately);
            if (app.separately != had[0] or app.only != had[1]) {
                d.replacing = false;
                d.problem = "";
            }
        }
        if (u.textField(800, .{ .x = x, .y = under, .w = inner, .h = 32 * s }, &d.name)) {
            d.replacing = false;
            d.problem = "";
        }
        if (d.what == .@"export" and u.choice(.{ .x = x, .y = y, .w = inner, .h = 32 * s }, &formats, &d.format)) {
            app.prefs.format = @intCast(d.format);
            app.savePrefs();
            const named = stem(d.name.get());
            d.name.n = named.len;
            d.replacing = false;
            d.problem = "";
            d.read(app);
        }
        u.c.textIn(.{ .x = x, .y = under + 44 * s, .w = inner - 230 * s, .h = 34 * s }, 13 * s, d.problem, theme.orange);
        if (host.alone and d.problem.len == 0) d.kept(app, x, under + 44 * s);
        const label: []const u8 = if (d.replacing) "Replace" else switch (d.what) {
            .open => "Open",
            .insert => "Insert",
            .save => "Save",
            .@"export" => "Export",
            .part, .drawing => "Add",
        };
        if (u.button(.{ .x = x + inner - 220 * s, .y = under + 44 * s, .w = 104 * s, .h = 34 * s }, "Cancel", .plain) or u.in.key(Key.esc)) return .cancel;
        const ok = u.button(.{ .x = x + inner - 106 * s, .y = under + 44 * s, .w = 106 * s, .h = 34 * s }, label, .main) or u.in.key(Key.enter) or u.in.key(Key.pad_enter);
        if (go orelse (if (ok and u.focus != 800) d.chosen else null)) |i| if (d.entries[i].folder) {
            d.enter(app, d.arena.allocator().dupe(u8, d.entries[i].name) catch return .no);
            return .no;
        };
        if (go != null or ok) return d.accept(app);
        return .no;
    }
};

pub fn opens(what: Purpose, name: []const u8) bool {
    return switch (what) {
        .open, .part => isStep(name) or has(name, ".cadz") or meshes.is(name),
        .insert => isStep(name) or meshes.is(name),
        .save => has(name, ".cadz"),
        .@"export" => false,
        .drawing => has(name, ".dxf"),
    };
}
pub fn isGiven(name: []const u8) bool {
    return host.alone and std.mem.startsWith(u8, name, host.given ++ "/");
}
pub fn within(app: *App, a: std.mem.Allocator, folder: []const u8) []Entry {
    var b: [512]u8 = undefined;
    const was = a.dupe(u8, app.sys.folder(app.sys.ctx, &b)) catch return &.{};
    if (!app.sys.change(app.sys.ctx, .set_folder, folder, "")) return &.{};
    defer _ = app.sys.change(app.sys.ctx, .set_folder, was, "");
    var all: std.ArrayListUnmanaged(Entry) = .empty;
    for (app.sys.list(app.sys.ctx, a)) |e| if (e.name[0] != '.') all.append(a, e) catch break;
    return all.items;
}
pub fn anyKept(app: *App, what: Purpose) bool {
    var arena: std.heap.ArenaAllocator = .init(app.a);
    defer arena.deinit();
    for (within(app, arena.allocator(), host.projects)) |e| if (!e.folder and opens(what, e.name)) return true;
    return false;
}
pub fn empty(app: *App, folder: []const u8) void {
    var arena: std.heap.ArenaAllocator = .init(app.a);
    defer arena.deinit();
    const a = arena.allocator();
    for (within(app, a, folder)) |e| {
        const full = std.fmt.allocPrint(a, "{s}/{s}", .{ folder, e.name }) catch return;
        if (e.folder) empty(app, full);
        _ = app.sys.change(app.sys.ctx, if (e.folder) .delete_folder else .delete, full, "");
    }
}
pub fn isOwn(app: *const App, name: []const u8) bool {
    return if (app.keeper) |q| std.mem.startsWith(u8, name, q.folder) or std.mem.indexOfAny(u8, name, "/\\.") == null else false;
}
pub fn base(name: []const u8) []const u8 {
    return if (std.mem.lastIndexOfAny(u8, name, "/\\:")) |i| name[i + 1 ..] else name;
}
pub fn stem(name: []const u8) []const u8 {
    const b = base(name);
    return if (std.mem.lastIndexOfScalar(u8, b, '.')) |i| (if (i > 0) b[0..i] else b) else b;
}
pub fn has(name: []const u8, ending: []const u8) bool {
    return std.ascii.endsWithIgnoreCase(name, ending);
}
pub fn isStep(name: []const u8) bool {
    return has(name, ".step") or has(name, ".stp") or has(name, ".p21");
}
pub const closed = "CADZ can't read SolidWorks files. Save it as STEP first.";
pub fn foreign(name: []const u8) bool {
    return has(name, ".sldprt") or has(name, ".sldasm");
}
