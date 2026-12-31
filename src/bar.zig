const std = @import("std");
const ui = @import("ui.zig");
const doc = @import("doc.zig");
const settings = @import("settings.zig");
const App = @import("app.zig").App;
const theme = ui.theme;
const Rect = ui.Rect;

pub const Cmd = enum {
    new,
    open,
    insert,
    save,
    save_as,
    @"export",
    sketch,
    plane_offset,
    plane_angle,
    plane_middle,
    extrude,
    revolve,
    hole,
    sweep,
    loft,
    fillet,
    chamfer,
    push,
    shell,
    tilt,
    split,
    combine,
    move,
    copy,
    remove,
    material,
    thread,
    text,
    sizes,
    mirror,
    row,
    round,
    add_file,
    new_part,
    link,
    clone,
    separate,
    spread,
    snap,
    joint,
    fix,
    whole,
    measure,
    section,
    overlap,
    wire,
    rename,
};
const Look = struct { name: []const u8, icon: ui.Icon, key: []const u8 = "" };
pub const Group = struct { name: []const u8, all: []const Cmd };
pub const groups = [_]Group{
    .{ .name = "File", .all = &.{ .open, .new, .add_file, .save, .save_as, .rename, .@"export" } },
    .{ .name = "Sketch", .all = &.{ .sketch, .plane_offset, .plane_angle, .plane_middle } },
    .{ .name = "Create", .all = &.{ .extrude, .revolve, .hole, .sweep, .loft, .text, .insert } },
    .{ .name = "Modify", .all = &.{ .fillet, .chamfer, .push, .shell, .tilt, .thread, .split, .combine, .move, .copy, .remove, .material, .sizes } },
    .{ .name = "Pattern", .all = &.{ .mirror, .row, .round } },
    .{ .name = "Assemble", .all = &.{ .add_file, .new_part, .link, .clone, .separate, .snap, .joint, .fix, .spread, .whole } },
    .{ .name = "Inspect", .all = &.{ .measure, .section, .overlap, .wire } },
};

pub fn look(c: Cmd) Look {
    return switch (c) {
        .new => .{ .name = "New", .icon = .new, .key = "Ctrl+N" },
        .open => .{ .name = "Open", .icon = .open, .key = "Ctrl+O" },
        .insert => .{ .name = "Bodies from a file", .icon = .file },
        .save => .{ .name = "Save", .icon = .save, .key = "Ctrl+S" },
        .rename => .{ .name = "Rename", .icon = .text, .key = "F2" },
        .save_as => .{ .name = "Save as", .icon = .save, .key = "Ctrl+Shift+S" },
        .@"export" => .{ .name = "Export", .icon = .share, .key = "Ctrl+E" },
        .sketch => .{ .name = "Sketch", .icon = .sketch, .key = "S" },
        .plane_offset => .{ .name = "Plane at a distance", .icon = .plane },
        .plane_angle => .{ .name = "Plane at an angle", .icon = .plane_angle },
        .plane_middle => .{ .name = "Plane midway", .icon = .plane_middle },
        .extrude => .{ .name = "Extrude", .icon = .extrude, .key = "E" },
        .revolve => .{ .name = "Revolve", .icon = .revolve },
        .hole => .{ .name = "Hole", .icon = .hole, .key = "H" },
        .sweep => .{ .name = "Sweep along a path", .icon = .sweep },
        .loft => .{ .name = "Loft between shapes", .icon = .loft },
        .fillet => .{ .name = "Fillet", .icon = .fillet },
        .chamfer => .{ .name = "Chamfer", .icon = .chamfer },
        .push => .{ .name = "Push or pull a face", .icon = .push },
        .shell => .{ .name = "Shell", .icon = .shell },
        .tilt => .{ .name = "Tilt a face", .icon = .tilt },
        .split => .{ .name = "Split a body", .icon = .split },
        .combine => .{ .name = "Combine bodies", .icon = .combine },
        .move => .{ .name = "Move or turn", .icon = .move, .key = "M" },
        .copy => .{ .name = "Copy a body", .icon = .copy },
        .remove => .{ .name = "Delete a body", .icon = .trash },
        .material => .{ .name = "Material", .icon = .material },
        .thread => .{ .name = "Thread", .icon = .thread },
        .text => .{ .name = "Text", .icon = .text },
        .sizes => .{ .name = "Named sizes", .icon = .sizes, .key = "P" },
        .mirror => .{ .name = "Mirror", .icon = .mirror },
        .row => .{ .name = "Repeat in rows", .icon = .row },
        .round => .{ .name = "Repeat in a circle", .icon = .round },
        .add_file => .{ .name = "Add a file as a new part", .icon = .insert, .key = "Ctrl+I" },
        .new_part => .{ .name = "New part", .icon = .cube },
        .link => .{ .name = "Duplicate, linked", .icon = .link, .key = "Ctrl+D" },
        .clone => .{ .name = "Duplicate, independent", .icon = .copy, .key = "Ctrl+Shift+D" },
        .separate => .{ .name = "Make independent", .icon = .unlink },
        .spread => .{ .name = "Bodies to parts", .icon = .split },
        .snap => .{ .name = "Snap faces or holes", .icon = .snap, .key = "J" },
        .joint => .{ .name = "Create a joint", .icon = .joint, .key = "K" },
        .fix => .{ .name = "Fix parts together", .icon = .fix },
        .whole => .{ .name = "Show the whole assembly", .icon = .home },
        .measure => .{ .name = "Measure", .icon = .ruler, .key = "I" },
        .section => .{ .name = "Section view", .icon = .section },
        .wire => .{ .name = "Wireframe", .icon = .wire, .key = "W" },
        .overlap => .{ .name = "Find overlaps", .icon = .overlap },
    };
}
fn enters(c: Cmd) bool {
    return switch (c) {
        .sketch, .extrude, .hole, .fillet, .chamfer, .push, .shell, .tilt, .thread, .text => true,
        else => false,
    };
}
pub fn renameChosen(app: *App) void {
    if (app.whole and app.items.chosenGroup(app) != null) return app.ui.focusOn(1201, app.items.name.get());
    if (app.whole and app.items.ids.items.len == 1) return app.ui.focusOn(1200, app.items.name.get());
    const i = app.feature orelse return hurry(app, .rename);
    app.items.step = app.doc.features[i].id;
    app.items.name.set(app.doc.features[i].name);
    app.ui.focusOn(1202, app.items.name.get());
}
pub fn usable(app: *const App, c: Cmd) bool {
    if (app.mode == .assembly and enters(c)) return app.items.ids.items.len == 1;
    const part = app.mode == .model;
    const rest = part or app.mode == .assembly;
    const solid = app.doc.solid() != null;
    const some = app.mode == .assembly and app.items.ids.items.len > 0;
    return switch (c) {
        .new, .open, .save, .save_as, .add_file, .new_part, .sizes => rest,
        .@"export" => rest and (app.shownMesh() != null or app.doc.features.len > 0),
        .insert, .sketch, .plane_offset, .plane_angle, .plane_middle, .extrude, .revolve, .sweep, .loft, .text => part,
        .fillet, .chamfer, .push, .shell, .tilt, .thread, .split, .combine, .copy, .remove, .mirror, .row, .round, .hole => part and solid,
        .move => part and solid or some,
        .material => part or some,
        .link, .clone => part and app.doc.features.len > 0 or some,
        .separate => rest and app.linkedItem() != null,
        .spread => rest and app.spreadable() != null,
        .fix => app.mode == .assembly and app.items.ids.items.len > 1,
        .snap, .joint => app.mode == .assembly and app.project.state.items.len > 1,
        .whole => rest and !app.whole,
        .measure, .section => rest and app.shownMesh() != null,
        .wire => rest,
        .rename => rest and @import("assembler.zig").Items.treeRect(app) != null,
        .overlap => rest and app.project.state.items.len > 1,
    };
}
fn why(app: *const App, c: Cmd) []const u8 {
    if (app.mode != .model and app.mode != .assembly) return "Finish this tool first";
    return switch (c) {
        .link, .clone => "Click a part first",
        .move => if (app.whole) "Click a part first" else "There is no body yet",
        .separate => "Click a linked copy first",
        .spread => "This needs a part with two bodies or more",
        .fix => "Choose two parts or more first",
        .snap, .joint, .overlap => "This needs two parts or more",
        .material => "Click a part first",
        .whole => "You see it already",
        .measure, .section, .@"export" => "There is nothing here yet",
        else => if (app.whole and enters(c)) "Click a face of a part first" else if (app.whole) "Double-click a part to work on its shape" else "There is no body yet",
    };
}

fn groupRect(app: *const App, i: usize) Rect {
    const s = app.ui.s;
    return .{ .x = (8 + 70 * @as(f32, @floatFromInt(i))) * s, .y = 3 * s, .w = 68 * s, .h = 52 * s };
}
fn nameRect(r: Rect, s: f32) Rect {
    return .{ .x = r.x, .y = r.y + 34 * s, .w = r.w, .h = 18 * s };
}
fn drawGroup(app: *App, i: usize, name: []const u8, icon: ui.Icon, usable_: bool) enum { no, run, menu } {
    const u = &app.ui;
    const s = u.s;
    const r = groupRect(app, i);
    const low = nameRect(r, s);
    const high: Rect = .{ .x = r.x, .y = r.y, .w = r.w, .h = 33 * s };
    const hot = u.over(high);
    if (hot and usable_) u.c.round(high, 6 * s, theme.raised, 1);
    if (u.over(low) or app.menu == i) u.c.round(low, 5 * s, if (app.menu == i) theme.accent else theme.raised, if (app.menu == i) 0.5 else 1);
    ui.icon(&u.c, icon, r.x + (r.w - 24 * s) / 2, r.y + 5 * s, 24 * s, if (usable_) theme.text else theme.line);
    const w = u.c.width(13 * s, name);
    const x = r.x + (r.w - w - 10 * s) / 2;
    u.c.text(x, low.y + 2 * s, 13 * s, name, theme.dim);
    const t: @import("math.zig").V2 = .{ x + w + 6 * s, low.y + 11 * s };
    u.c.triangle(.{ t + @as(@TypeOf(t), .{ -3.5 * s, -3.5 * s }), t + @as(@TypeOf(t), .{ 3.5 * s, -3.5 * s }), t + @as(@TypeOf(t), .{ 0, 1.5 * s }) }, theme.dim, 1);
    if (u.clicked(high)) return .run;
    if (u.clicked(low)) return .menu;
    return .no;
}

pub fn draw(app: *App) void {
    const u = &app.ui;
    const s = u.s;
    const h = app.barHeight();
    u.c.fill(.{ .x = 0, .y = 0, .w = app.wide(), .h = h }, theme.bar);
    u.c.fill(.{ .x = 0, .y = h - 1, .w = app.wide(), .h = 1 }, 0x15181C);
    var tip: ?struct { r: Rect, c: Look } = null;
    var x: f32 = undefined;
    if (app.mode == .sketch) {
        const all = @import("sketcher.zig").groups;
        const q = &app.mode.sketch;
        for (all, 0..) |g, i| {
            const c = g.all[app.last_sketch[i]];
            const l = q.look(c);
            switch (drawGroup(app, i, g.name, l.icon, true)) {
                .no => {},
                .run => return q.run(app, c),
                .menu => app.menu = i,
            }
            const r = groupRect(app, i);
            if (u.over(.{ .x = r.x, .y = r.y, .w = r.w, .h = 33 * s })) tip = .{ .r = r, .c = .{ .name = l.name, .icon = l.icon, .key = l.key } };
        }
        x = groupRect(app, all.len).x;
    } else {
        for (groups, 0..) |g, i| {
            const c = g.all[app.last_tool[i]];
            const l = look(c);
            switch (drawGroup(app, i, g.name, l.icon, usable(app, c))) {
                .no => {},
                .run => return tryRun(app, i, app.last_tool[i]),
                .menu => app.menu = i,
            }
            const r = groupRect(app, i);
            if (u.over(.{ .x = r.x, .y = r.y, .w = r.w, .h = 33 * s })) tip = .{ .r = r, .c = l };
        }
        x = groupRect(app, groups.len).x;
    }
    gap(app, &x);
    if (app.mode == .sketch) if (tool(app, &x, .done, "Finish", true)) return app.finish(.leave);
    if (tool(app, &x, .undo, "Undo", app.canUndo(true))) return app.undo(true);
    if (tool(app, &x, .redo, "Redo", app.canUndo(false))) return app.undo(false);
    if (tool(app, &x, .fit, "Fit", true)) return app.fitAll(false);
    const helped = app.sys.docs != null and x <= app.wide() - 194 * s;
    var end = app.wide() - if (helped) 194 * s else 132 * s;
    if (x > end) return;
    const right = end;
    if (tool(app, &end, .settings, "Settings", true)) app.modal = .{ .settings = .{ .color = settings.Hsv.of(app.prefs.backdrop) } };
    if (helped and tool(app, &end, .help, "Help", true)) app.showDocs();
    if (tool(app, &end, .about, "About", true)) app.modal = .about;
    const w = u.c.width(15 * s, app.name) + 34 * s;
    if (x + w < right) {
        u.c.textIn(.{ .x = right - w, .y = 0, .w = w - 14 * s, .h = h }, 15 * s, app.name, theme.dim);
        if (app.project.dirty()) u.c.dot(right - 14 * s, h / 2, 3.5 * s, theme.orange);
    }
    if (tip) |t| {
        var b: [80]u8 = undefined;
        app.label(t.r.x, h + 6 * s, if (t.c.key.len > 0) std.fmt.bufPrint(&b, "{s}  ({s})", .{ t.c.name, t.c.key }) catch t.c.name else t.c.name);
    }
}
fn tool(app: *App, at: *f32, i: ui.Icon, name: []const u8, on: bool) bool {
    const s = app.ui.s;
    const r: Rect = .{ .x = at.*, .y = 3 * s, .w = 60 * s, .h = 52 * s };
    at.* += 62 * s;
    return app.ui.tool(r, i, name, false, on);
}
fn gap(app: *App, at: *f32) void {
    const s = app.ui.s;
    app.ui.c.fill(.{ .x = at.* + 6 * s, .y = 10 * s, .w = 1, .h = 38 * s }, theme.line);
    at.* += 13 * s;
}

const Row = struct { name: []const u8, icon: ui.Icon, key: []const u8 = "", on: bool = true, gap: bool = false };
fn drawRows(app: *App, rows: []const Row, x: f32, y: f32, fresh: bool) struct { r: Rect, hit: ?usize } {
    const u = &app.ui;
    const s = u.s;
    var w: f32 = 150 * s;
    var h: f32 = 8 * s;
    for (rows) |r| {
        w = @max(w, @min(420 * s, u.c.width(15 * s, r.name) + u.c.width(13 * s, r.key) + 74 * s));
        h += (if (r.gap) @as(f32, 41) else 32) * s;
    }
    const r: Rect = .{ .x = @max(4 * s, @min(x, app.wide() - w - 4 * s)), .y = @max(4 * s, @min(y, app.high() - h - 4 * s)), .w = w, .h = h };
    u.c.round(r.inset(-1), 8 * s, 0x15181C, 0.7);
    u.c.round(r, 7 * s, theme.panel, 1);
    var at = r.y + 4 * s;
    var hit: ?usize = null;
    for (rows, 0..) |q, i| {
        if (q.gap) {
            u.c.fill(.{ .x = r.x + 10 * s, .y = at + 4 * s, .w = r.w - 20 * s, .h = @max(1, s) }, theme.line);
            at += 9 * s;
        }
        const z: Rect = .{ .x = r.x + 4 * s, .y = at, .w = r.w - 8 * s, .h = 32 * s };
        at += z.h;
        if (u.over(z)) u.c.round(z, 5 * s, theme.raised, if (q.on) 1 else 0.4);
        ui.icon(&u.c, q.icon, z.x + 8 * s, z.y + 6 * s, 20 * s, if (q.on) theme.text else theme.line);
        const key = u.c.width(13 * s, q.key);
        u.c.textIn(.{ .x = z.x + 38 * s, .y = z.y, .w = z.w - key - 50 * s, .h = z.h }, 15 * s, q.name, if (q.on) theme.text else 0x6A7280);
        u.c.textIn(.{ .x = z.x + z.w - key - 8 * s, .y = z.y, .w = z.w, .h = z.h }, 13 * s, q.key, theme.dim);
        if (!fresh and u.clicked(z)) hit = i;
    }
    return .{ .r = r, .hit = hit };
}
pub fn menu(app: *App) void {
    const i = app.menu orelse return;
    const u = &app.ui;
    const s = u.s;
    const opened = !u.blocked;
    u.blocked = false;
    var rows: [24]Row = undefined;
    var n: usize = 0;
    const sketching = app.mode == .sketch;
    const count = if (sketching) @import("sketcher.zig").groups.len else groups.len;
    if (i >= count) {
        app.menu = null;
        return;
    }
    if (sketching) {
        for (@import("sketcher.zig").groups[i].all) |c| {
            const l = app.mode.sketch.look(c);
            rows[n] = .{ .name = l.name, .icon = l.icon, .key = l.key, .on = true };
            n += 1;
        }
    } else for (groups[i].all) |c| {
        const l = look(c);
        rows[n] = .{ .name = l.name, .icon = l.icon, .key = l.key, .on = usable(app, c) };
        n += 1;
    }
    const own = n;
    if (!sketching and i == 0) for (app.recent.items, 0..) |f, at| {
        rows[n] = .{ .name = @import("files.zig").base(f), .icon = .clock, .gap = at == 0 };
        n += 1;
    };
    const at = groupRect(app, i);
    const drawn = drawRows(app, rows[0..n], at.x, app.barHeight() - 2 * s, opened);
    const r = drawn.r;
    if (drawn.hit) |h| {
        app.menu = null;
        if (h >= own) return app.openRecent(h - own);
        if (sketching) {
            app.last_sketch[i] = h;
            return app.mode.sketch.run(app, @import("sketcher.zig").groups[i].all[h]);
        }
        return tryRun(app, i, h);
    }
    if (u.in.key(ui.Key.esc)) app.menu = null;
    if (opened or !u.in.pressed or r.has(u.in.x, u.in.y)) return;
    app.menu = null;
    for (0..count) |j| if (j != i and nameRect(groupRect(app, j), s).has(u.in.x, u.in.y)) {
        app.menu = j;
    };
}
fn tryRun(app: *App, group: usize, at: usize) void {
    const c = groups[group].all[at];
    if (!usable(app, c)) return app.say("{s}", .{why(app, c)}, false);
    if (c != .rename) app.last_tool[group] = at;
    run(app, c);
}
pub fn hurry(app: *App, c: Cmd) void {
    for (groups, 0..) |g, i| if (std.mem.indexOfScalar(Cmd, g.all, c)) |at| return tryRun(app, i, at);
}

fn run(app: *App, c: Cmd) void {
    if (app.mode == .assembly and enters(c)) app.enterChosen();
    switch (c) {
        .new => app.ask(.new),
        .open => app.dialog(.open),
        .insert => app.dialog(.insert),
        .save => app.saveNow(),
        .rename => app.items.retitle(app),
        .save_as => app.dialog(.save),
        .@"export" => app.dialog(.@"export"),
        .sketch => app.startSketch(),
        .extrude => app.startExtrude(),
        .hole => app.startHole(),
        .plane_offset => app.startTool(.{ .datum = .{ .way = .offset } }),
        .plane_angle => app.startTool(.{ .datum = .{ .way = .angle } }),
        .plane_middle => app.startTool(.{ .datum = .{ .way = .middle } }),
        .revolve => app.startTool(.{ .revolve = .{} }),
        .sweep => app.startTool(.{ .sweep = .{ .onto = true } }),
        .loft => app.startTool(.{ .loft = .{} }),
        .fillet => app.startTool(.{ .fillet = .{} }),
        .chamfer => app.startTool(.{ .fillet = .{ .chamfer = true } }),
        .push => app.startTool(.{ .push = .{} }),
        .thread => app.startTool(.{ .thread = .{} }),
        .text => app.startTool(.{ .text = .{} }),
        .shell => app.startTool(.{ .shell = .{} }),
        .tilt => app.startTool(.{ .tilt = .{} }),
        .split => app.startTool(.{ .split = .{} }),
        .combine => app.startTool(.{ .combine = .{} }),
        .move => if (app.mode == .assembly) {
            app.ui.want = if (app.items.ids.items.len > 1) 1220 else 1210;
        } else app.startTool(.{ .move = .{} }),
        .copy => app.startTool(.{ .move = .{ .copy = true } }),
        .remove => app.startTool(.{ .remove = .{} }),
        .mirror => app.startTool(.{ .mirror = .{} }),
        .row => app.startTool(.{ .pattern = .{ .join = false } }),
        .round => app.startTool(.{ .pattern = .{ .round = true, .axis = .{}, .join = false } }),
        .material => app.startMaterial(),
        .add_file => app.dialog(.part),
        .new_part => app.newPart(),
        .link => app.duplicate(true),
        .clone => app.duplicate(false),
        .separate => app.separate(),
        .spread => app.spread(),
        .snap => app.startSnap(null),
        .sizes => app.startSizes(),
        .joint => app.startSnap(.hinge),
        .fix => {
            const new = app.project.fix(app.items.ids.items) catch return app.say("Out of memory", .{}, true);
            app.say("{s}", .{if (new) "These parts move together now" else "They are joined already"}, false);
        },
        .whole => app.showWhole(),
        .measure => app.startMeasure(),
        .section => app.startSection(),
        .overlap => app.startCheck(),
        .wire => app.toggleWire(),
    }
}

pub const recents = 8;
const Draw = @import("sketcher.zig").Cmd;
const Act = enum { edit, rename, off, delete, show, open, hide, show_all, group, ungroup, raise, body, box, fit, done, cancel, remove_shapes };
const Entry = union(enum) { gap, cmd: Cmd, draw: Draw, act: Act };
pub const Context = struct { x: f32, y: f32, n: usize = 0, all: [20]Entry = undefined, item: u32 = 0 };

fn rowOf(app: *App, c: *const Context, e: Entry) Row {
    switch (e) {
        .gap => unreachable,
        .cmd => |x| {
            const l = look(x);
            return .{ .name = l.name, .icon = l.icon, .key = l.key, .on = usable(app, x) };
        },
        .draw => |x| {
            const l = app.mode.sketch.look(x);
            return .{ .name = l.name, .icon = l.icon, .key = l.key };
        },
        .act => |x| {
            const f: ?doc.Feature = if (app.feature) |i| app.doc.features[i] else null;
            return switch (x) {
                .edit => .{ .name = "Edit", .icon = .sketch },
                .rename => .{ .name = "Rename", .icon = .ruler },
                .off => .{ .name = if (f != null and f.?.off) "Turn on" else "Turn off", .icon = .eye },
                .delete => .{ .name = "Delete", .icon = .trash, .key = "Del" },
                .show => .{ .name = if (f != null and f.?.kind == .datum) (if (f.?.show orelse true) "Hide the plane" else "Show the plane") else if (app.sketchShown(app.feature orelse 0)) "Hide the sketch" else "Show the sketch", .icon = .eye },
                .open => .{ .name = "Open the part", .icon = .cube },
                .hide => .{ .name = if (hidden(app, c)) "Show" else "Hide", .icon = .eye },
                .show_all => .{ .name = "Show the hidden parts", .icon = .eye },
                .group => .{ .name = "Group", .icon = .folder },
                .ungroup => .{ .name = "Ungroup", .icon = .folder },
                .raise => .{ .name = "Move out of its group", .icon = .up },
                .body => .{ .name = "Choose the whole body", .icon = .cube },
                .box => .{ .name = "Choose with a box", .icon = .box, .key = if (app.mode == .sketch) "" else "B" },
                .fit => .{ .name = "Fit the view", .icon = .fit, .key = "F" },
                .done => .{ .name = if (app.mode == .sketch) "Finish the sketch" else "OK", .icon = .done, .key = if (app.mode == .sketch) "" else "Enter" },
                .cancel => .{ .name = "Cancel", .icon = .undo, .key = "Esc" },
                .remove_shapes => .{ .name = "Delete", .icon = .trash, .key = "Del" },
            };
        },
    }
}
fn targets(app: *App, c: *const Context) []const u32 {
    return if (app.whole and app.items.ids.items.len > 0) app.items.ids.items else @as(*const [1]u32, &c.item);
}
fn hidden(app: *App, c: *const Context) bool {
    for (targets(app, c)) |id| if (app.project.item(id)) |n| if (!app.project.state.items[n].hidden) return false;
    return true;
}
pub fn context(app: *App) void {
    const c = if (app.context) |*x| x else return;
    const u = &app.ui;
    u.blocked = false;
    var rows: [20]Row = undefined;
    var from: [20]Entry = undefined;
    var n: usize = 0;
    var gap_ = false;
    for (c.all[0..c.n]) |e| {
        if (e == .gap) {
            gap_ = n > 0;
            continue;
        }
        rows[n] = rowOf(app, c, e);
        if (!rows[n].on) continue;
        rows[n].gap = gap_;
        from[n] = e;
        gap_ = false;
        n += 1;
    }
    if (n == 0) {
        app.context = null;
        return;
    }
    const drawn = drawRows(app, rows[0..n], c.x, c.y, false);
    if (drawn.hit) |h| {
        const was = c.*;
        app.context = null;
        return choose(app, &was, from[h]);
    }
    if (u.in.key(ui.Key.esc) or (u.in.pressed or u.in.right or u.in.middle or u.in.wheel != 0) and !drawn.r.has(u.in.x, u.in.y)) app.context = null;
}
fn choose(app: *App, c: *const Context, e: Entry) void {
    const p = &app.project;
    switch (e) {
        .gap => {},
        .cmd => |x| hurry(app, x),
        .draw => |x| app.mode.sketch.run(app, x),
        .act => |x| switch (x) {
            .edit => if (app.feature) |i| app.edit(i),
            .rename => renameChosen(app),
            .off => if (app.feature) |i| app.change(app.doc.turning(i, !app.doc.features[i].off), .turned, "Updating the part", .{}),
            .delete => if (app.whole) app.removeItems() else if (app.feature) |i| app.removeFeature(i),
            .show => if (app.feature) |i| app.doc.reveal(i, !(if (app.doc.features[i].kind == .datum) app.doc.features[i].show orelse true else app.sketchShown(i))) catch {},
            .open => app.openPart(c.item),
            .hide => p.hide(targets(app, c), !hidden(app, c)) catch {},
            .show_all => {
                const all = app.a.alloc(u32, p.state.items.len) catch return;
                defer app.a.free(all);
                for (all, p.state.items) |*o, i| o.* = i.id;
                p.hide(all, false) catch {};
            },
            .group => {
                const g = p.bind(app.items.ids.items) catch return app.say("Out of memory", .{}, true);
                app.items.open.put(app.a, g, {}) catch {};
                app.items.group = g;
            },
            .ungroup => if (app.items.chosenGroup(app)) |g| p.unbind(g) catch {},
            .raise => if (app.items.chosenGroup(app)) |g| {
                const above = (p.group(g) orelse return).parent orelse return;
                p.putInto(&.{}, &.{g}, p.group(above).?.parent) catch {};
            } else if (app.items.ids.items.len > 0) {
                const n = p.item(app.items.ids.items[0]) orelse return;
                const g = p.state.items[n].group orelse return;
                p.putInto(app.items.ids.items, &.{}, p.group(g).?.parent) catch {};
            },
            .body => app.bodies = true,
            .box => app.nav = .box,
            .fit => app.fitAll(false),
            .done => app.finish(.leave),
            .cancel => app.leave(),
            .remove_shapes => app.mode.sketch.removeChosen(app),
        },
    }
}

pub fn ask(app: *App) void {
    const Items = @import("assembler.zig").Items;
    const in = &app.ui.in;
    var c: Context = .{ .x = in.x + 2 * app.ui.s, .y = in.y + 2 * app.ui.s };
    const free = app.mode == .model or app.mode == .assembly;
    if (Items.treeRect(app)) |r| if (r.has(in.x, in.y)) {
        const row = app.items.pointed orelse return;
        if (!free) return;
        switch (row.kind) {
            .item, .group => {
                if (app.whole) {
                    if (row.kind == .group) app.items.chooseGroup(app, row.id, false) else if (!app.items.has(row.id)) app.items.choose(app, row.id, false);
                    app.items.spot = null;
                    ofItems(app, &c);
                } else if (row.kind == .item) {
                    c.item = row.id;
                    if (row.id != app.item) put(&c, &.{.{ .act = .open }});
                    put(&c, &.{ .{ .act = .hide }, .{ .cmd = .whole } });
                }
            },
            .folder => return,
            .sketch, .datum, .guide => {
                if (app.whole or app.item != row.item) app.openPart(row.item);
                app.findSketch(row.id);
                app.items.mark = if (row.kind == .guide) .{ .id = row.id, .e = row.e } else null;
                ofStep(app, &c);
            },
            .body => {
                if (app.whole or app.item != row.item) app.openPart(row.item);
                app.findBody(row.n, false);
                ofBody(&c);
            },
        }
        return show(app, c);
    };
    if (app.hot_chip) |i| {
        if (app.mode != .model) return;
        app.leave();
        app.feature = i;
        ofStep(app, &c);
        return show(app, c);
    }
    if (!app.onView()) return;
    switch (app.mode) {
        .model => ofModel(app, &c),
        .assembly => {
            if (app.items.hot) |id| {
                if (!app.items.has(id)) app.items.choose(app, id, false);
                if (app.items.ids.items.len == 1) if (app.faceUnder(@intFromFloat(in.x), @intFromFloat(in.y))) |f| if (app.scene.owner(.{ .i = f })) |o| {
                    app.items.spot = .{ .item = id, .face = o.spot.i };
                };
                ofItems(app, &c);
            } else {
                app.items.clear();
                put(&c, &.{ .{ .cmd = .add_file }, .{ .cmd = .new_part } });
                for (app.project.state.items) |i| if (i.hidden) {
                    put(&c, &.{.{ .act = .show_all }});
                    break;
                };
                put(&c, &.{ .gap, .{ .act = .box }, .{ .act = .fit }, .gap, .{ .cmd = .measure }, .{ .cmd = .section }, .{ .cmd = .overlap } });
            }
        },
        .sketch => |*q| {
            if (q.chosen.items.len > 0) put(&c, &.{ .{ .draw = .guide }, .{ .draw = .size }, .{ .draw = .loosen }, .{ .act = .remove_shapes }, .gap });
            put(&c, &.{ .{ .draw = .select }, .{ .act = .box }, .{ .draw = .line }, .{ .draw = .rect }, .{ .draw = .circle }, .gap, .{ .act = .fit }, .{ .act = .done } });
        },
        .plane, .material, .clash, .measure, .sizes => put(&c, &.{ .{ .act = .cancel }, .gap, .{ .act = .fit } }),
        else => put(&c, &.{ .{ .act = .done }, .{ .act = .cancel }, .gap, .{ .act = .box }, .{ .act = .fit } }),
    }
    show(app, c);
}
fn show(app: *App, c: Context) void {
    app.context = c;
}
fn put(c: *Context, some: []const Entry) void {
    for (some) |e| if (c.n < c.all.len) {
        c.all[c.n] = e;
        c.n += 1;
    };
}
fn ofStep(app: *App, c: *Context) void {
    const f = app.doc.features[app.feature orelse return];
    if (f.kind != .import) put(c, &.{.{ .act = .edit }});
    if (f.kind == .sketch) put(c, &.{ .{ .cmd = .extrude }, .{ .cmd = .revolve }, .{ .act = .show } });
    if (f.kind == .datum) put(c, &.{ .{ .cmd = .sketch }, .{ .cmd = .split }, .{ .cmd = .mirror }, .{ .act = .show } });
    put(c, &.{ .gap, .{ .act = .rename }, .{ .act = .off }, .{ .act = .delete } });
}
fn ofBody(c: *Context) void {
    put(c, &.{ .{ .cmd = .move }, .{ .cmd = .copy }, .{ .cmd = .mirror }, .{ .cmd = .row }, .{ .cmd = .split }, .{ .cmd = .combine }, .gap, .{ .cmd = .spread }, .{ .cmd = .material }, .{ .cmd = .remove } });
}
fn ofItems(app: *App, c: *Context) void {
    const n = app.items.ids.items.len;
    if (n == 0) return;
    if (n == 1) {
        c.item = app.items.ids.items[0];
        put(c, &.{.{ .act = .open }});
        if (app.items.flat(app)) put(c, &.{ .gap, .{ .cmd = .sketch }, .{ .cmd = .extrude }, .{ .cmd = .hole } });
    }
    put(c, &.{ .gap, .{ .cmd = .snap }, .{ .cmd = .joint }, .{ .cmd = .fix }, .{ .cmd = .link }, .{ .cmd = .clone }, .{ .cmd = .separate }, .{ .cmd = .spread }, .{ .cmd = .material }, .gap });
    if (app.items.chosenGroup(app) != null) put(c, &.{ .{ .act = .rename }, .{ .act = .ungroup } }) else if (n > 1) put(c, &.{.{ .act = .group }}) else put(c, &.{.{ .act = .rename }});
    const held = if (app.items.chosenGroup(app)) |g| app.project.group(g).?.parent != null else if (app.project.item(app.items.ids.items[0])) |i| app.project.state.items[i].group != null else false;
    if (held) put(c, &.{.{ .act = .raise }});
    put(c, &.{ .{ .act = .hide }, .{ .act = .delete } });
}
fn ofModel(app: *App, c: *Context) void {
    if (app.hot_region) |r| {
        const f = app.doc.features[r.feature];
        const had = f.id == app.picked and for (app.picks.items) |p| {
            if (f.regions.?.regionAt(f.frame, p) == r.face) break true;
        } else false;
        if (!had) app.clicked();
    } else {
        const had = if (app.hot_face) |i| std.mem.indexOfScalar(usize, app.faces.items, i) != null else if (app.hot_edge) |i| std.mem.indexOfScalar(usize, app.edges.items, i) != null else false;
        if (!had) app.clicked();
    }
    if (app.feature != null) return ofStep(app, c);
    if (app.picks.items.len > 0) return put(c, &.{ .{ .cmd = .extrude }, .{ .cmd = .revolve }, .{ .cmd = .sweep }, .{ .cmd = .loft } });
    const g = app.shownMesh();
    if (app.bodies) ofBody(c) else if (app.edges.items.len > 0 or app.faces.items.len > 1) {
        put(c, &.{ .{ .cmd = .fillet }, .{ .cmd = .chamfer } });
        if (app.faces.items.len > 0) put(c, &.{ .{ .cmd = .push }, .{ .cmd = .shell }, .{ .cmd = .tilt } });
        put(c, &.{ .gap, .{ .cmd = .measure } });
    } else if (app.faces.items.len == 1) {
        if (app.faces.items[0] < g.?.face_count and g.?.faces[app.faces.items[0]].kind == @import("kernel.zig").c.CZ_PLANE) put(c, &.{ .{ .cmd = .sketch }, .{ .cmd = .extrude }, .{ .cmd = .hole }, .{ .cmd = .text }, .gap }) else if (g.?.faces[app.faces.items[0]].kind == @import("kernel.zig").c.CZ_CYLINDER) put(c, &.{ .{ .cmd = .thread }, .gap });
        put(c, &.{ .{ .cmd = .push }, .{ .cmd = .tilt }, .{ .cmd = .shell }, .{ .cmd = .fillet }, .gap, .{ .act = .body }, .{ .cmd = .material }, .{ .cmd = .measure } });
    } else {
        if (app.nearItem()) |id| {
            c.item = id;
            put(c, &.{ .{ .act = .open }, .{ .act = .hide }, .gap });
        }
        put(c, &.{ .{ .cmd = .whole }, .{ .cmd = .add_file }, .{ .cmd = .sketch }, .gap, .{ .act = .box }, .{ .act = .fit }, .gap, .{ .cmd = .measure }, .{ .cmd = .section }, .{ .cmd = .material } });
    }
}
