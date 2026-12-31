const std = @import("std");
const bz = @import("basicz");
const m = @import("math.zig");
const k = @import("kernel.zig");
const sk = @import("sketch.zig");
const doc = @import("doc.zig");
const render = @import("render.zig");
const ui = @import("ui.zig");
const host = @import("host");
const files = @import("files.zig");
const work = @import("work.zig");
const Work = work.Work;
const Refiner = @import("fine.zig").Refiner;
const Gizmo = @import("gizmo.zig").Gizmo;
const settings = @import("settings.zig");
const Sketcher = @import("sketcher.zig").Sketcher;
const nice = @import("sketcher.zig").nice;
const project_ = @import("project.zig");
const Project = project_.Project;
const library = @import("library.zig");
const pick_ = @import("pick.zig");
const bar = @import("bar.zig");
const Tooler = @import("tooler.zig").Tooler;
const names = @import("names.zig");
const Sizes = @import("sizes.zig").Sizes;
const inspect = @import("inspect.zig");
const assembler = @import("assembler.zig");
const Keeper = @import("keeper.zig").Keeper;
const V2 = m.V2;
const V3 = m.V3;
const Rect = ui.Rect;
const Key = ui.Key;
const theme = ui.theme;

const moving_hint = "Arrow keys: move, with Shift 10 times, with Ctrl a tenth   [ and ]: turn 15°, with Shift 90°, with Ctrl 1°";
const Picks = std.ArrayListUnmanaged([2]f64);

const Extruder = struct {
    index: ?usize,
    x: doc.Extrude,
    picks: Picks = .empty,
    auto: bool = true,
    preview: ?*k.Shape = null,
    problem: ui.Text = .{},
    stale: bool = true,
    knob: bool = false,
    from: f64 = 0,
    aim: bool = false,
};
const Screw = struct { name: []const u8, hole: f64, head: f64, head_depth: f64, sink: f64 };
const screws = [_]Screw{
    .{ .name = "M2", .hole = 2.4, .head = 4.4, .head_depth = 2.2, .sink = 4.6 },
    .{ .name = "M2.5", .hole = 2.9, .head = 5.5, .head_depth = 2.7, .sink = 5.6 },
    .{ .name = "M3", .hole = 3.4, .head = 6.5, .head_depth = 3.3, .sink = 6.6 },
    .{ .name = "M4", .hole = 4.5, .head = 8, .head_depth = 4.4, .sink = 9 },
    .{ .name = "M5", .hole = 5.5, .head = 10, .head_depth = 5.4, .sink = 11 },
    .{ .name = "M6", .hole = 6.6, .head = 11, .head_depth = 6.5, .sink = 13 },
};
const Driller = struct {
    index: ?usize,
    h: doc.Hole,
    frame: ?m.Frame = null,
    points: Picks = .empty,
    chosen: usize = 0,
    dragging: bool = false,
    style: usize = 0,
    through: bool = false,
    depth: f64 = 10,
    head: f64 = 6.5,
    head_depth: f64 = 3.3,
    sink: f64 = 6.6,
    preview: ?*k.Shape = null,
    problem: []const u8 = "",
    stale: bool = true,
};
const Mode = union(enum) { model, assembly, plane, sketch: Sketcher, extrude: Extruder, hole: Driller, tool: Tooler, measure: inspect.Measurer, section, snap: assembler.Snap, material, clash, sizes: Sizes };
const Next = union(enum) { quit, new, open: []const u8 };
const meshes = @import("meshes.zig");
const loosely = "Loose triangles: place it and work beside it. It can't be cut or drilled, because:";
const Arrival = struct { o: work.Open, unit: usize };
const Modal = union(enum) { none, units: Arrival, files: files.Dialog, confirm: Next, settings: settings.Window, about, recover };
const Grid = struct { f: m.Frame, step: f64, at: [2]i64, n: i64, fade: f32 };
pub const Main = struct { name: []const u8, short: []const u8, n: V3 };
pub const mains = [_]Main{ .{ .name = "Top (XY)", .short = "XY", .n = .{ 0, 0, 1 } }, .{ .name = "Front (XZ)", .short = "XZ", .n = .{ 0, -1, 0 } }, .{ .name = "Right (YZ)", .short = "YZ", .n = .{ 1, 0, 0 } } };
pub const Region = struct { feature: usize, face: usize, at: V2 };
const View = struct { name: []const u8, yaw: f64, pitch: f64, key: u8, icon: ui.Icon = .cube, side: ?[4]V2 = null };
const views = [_]View{
    .{ .name = "Home", .yaw = 45, .pitch = 35.264, .key = 8, .icon = .home },
    .{ .name = "Top", .yaw = 0, .pitch = 90, .key = 6, .side = .{ .{ 4, 7.5 }, .{ 12, 3 }, .{ 20, 7.5 }, .{ 12, 12 } } },
    .{ .name = "Front", .yaw = 0, .pitch = 0, .key = 2, .side = .{ .{ 4, 7.5 }, .{ 12, 12 }, .{ 12, 21 }, .{ 4, 16.5 } } },
    .{ .name = "Right", .yaw = 90, .pitch = 0, .key = 5, .side = .{ .{ 12, 12 }, .{ 20, 7.5 }, .{ 20, 16.5 }, .{ 12, 21 } } },
    .{ .name = "Back", .yaw = 180, .pitch = 0, .key = 3, .icon = .cube_back, .side = .{ .{ 12, 3 }, .{ 20, 7.5 }, .{ 20, 16.5 }, .{ 12, 12 } } },
    .{ .name = "Left", .yaw = -90, .pitch = 0, .key = 4, .icon = .cube_back, .side = .{ .{ 4, 7.5 }, .{ 12, 3 }, .{ 12, 12 }, .{ 4, 16.5 } } },
    .{ .name = "Bottom", .yaw = 0, .pitch = -90, .key = 7, .icon = .cube_back, .side = .{ .{ 4, 16.5 }, .{ 12, 12 }, .{ 20, 16.5 }, .{ 12, 21 } } },
};
const Drag = enum { none, orbit, pan, zoom, box };
const Seen = struct { cam: render.Camera, mesh: ?*const k.Mesh, tool: ?*const k.Mesh, marks: u64, version: u64, around: ?*const k.Mesh, near: u64, fine: u64, fresh: u32, coat: ?render.Coat, cut: ?m.Frame, grid: ?m.Frame, look: settings.Settings, w: usize, h: usize, pose: ?m.Place };

pub const App = struct {
    a: std.mem.Allocator,
    sys: bz.system.System,
    ui: ui.Ui,
    view: render.View,
    doc: *doc.Doc,
    project: Project,
    scene: project_.Scene,
    whole_mesh: ?*const k.Mesh = null,
    hidden: bool = false,
    around: project_.Scene,
    around_mesh: ?*const k.Mesh = null,
    probe: ?struct { at: [2]i32, hit: ?pick_.Hit } = null,
    whole: bool = false,
    item: u32 = 0,
    items: assembler.Items = .{},
    known: std.AutoHashMapUnmanaged(u32, struct { of: *k.Shape, props: k.Props }) = .empty,
    clashes: std.ArrayListUnmanaged(work.Clash) = .empty,
    clash: ?usize = null,
    section: ?inspect.Section = null,
    peek: ?*Work = null,
    fine: Refiner,
    pose: std.ArrayListUnmanaged(k.Part) = .empty,
    pose_mesh: k.Mesh = undefined,
    next: std.ArrayListUnmanaged(doc.FaceRef) = .empty,
    body: Gizmo = .{},
    nudged: u64 = 0,
    nudges: u32 = 0,
    menu: ?usize = null,
    context: ?bar.Context = null,
    ask_at: ?[2]f32 = null,
    asks: bool = false,
    hot_chip: ?usize = null,
    hot_near: ?usize = null,
    recent: std.ArrayListUnmanaged([]u8) = .empty,
    last_tool: [bar.groups.len]usize = @splat(0),
    last_sketch: [@import("sketcher.zig").groups.len]usize = @splat(0),
    only: bool = false,
    separately: bool = false,
    marks: std.ArrayListUnmanaged(render.Mark) = .empty,
    px: []u32 = &.{},
    w: usize = 0,
    h: usize = 0,

    cam: render.Camera = .{},
    goal: ?render.Camera = null,
    from: render.Camera = .{},
    began: u64 = 0,
    now: u64 = 0,
    drag: Drag = .none,
    held: bool = false,
    moved: bool = false,
    down: [2]f32 = .{ 0, 0 },
    last: [2]f32 = .{ 0, 0 },
    pivot: V3 = .{ 0, 0, 0 },
    turned: ?render.Camera = null,
    turned_of: V3 = .{ 0, 0, 0 },
    click: bool = false,
    grabbed: V3 = .{ 0, 0, 0 },
    shifted: ?u64 = null,

    still: bool = false,
    stood: render.Camera = .{},
    prefs: settings.Settings = .{},
    remembers: bool = false,
    screen: f32 = 1,
    scaled: u32 = 0,
    keeper: ?Keeper = null,
    asked: bool = false,
    line: struct { at: f32 = 0, seen: ?usize = null, count: usize = 0 } = .{},
    nav: Drag = .none,
    work: ?*Work = null,
    area: struct { mesh: ?*const k.Mesh = null, face: usize = 0, v: f64 = 0 } = .{},

    mode: Mode = .model,
    modal: Modal = .none,
    faces: std.ArrayListUnmanaged(usize) = .empty,
    edges: std.ArrayListUnmanaged(usize) = .empty,
    bodies: bool = false,
    hot_edge: ?usize = null,
    hot_datum: ?usize = null,
    hot_face: ?usize = null,
    hot_region: ?Region = null,
    feature: ?usize = null,
    picked: u32 = 0,
    picks: Picks = .empty,

    path: ?[]u8 = null,
    name: []u8,
    after: ?Next = null,
    wanted: files.Purpose = .open,
    toast: ui.Text = .{},
    toast_bad: bool = false,
    toast_until: u64 = 0,
    quit: bool = false,
    lines: std.ArrayListUnmanaged(render.Line) = .empty,
    seen: ?Seen = null,
    fit_next: bool = false,
    panel_h: f32 = 200,
    panel_was: f32 = 200,
    chips: [2]f32 = .{ 0, 0 },

    pub fn init(a: std.mem.Allocator, sys: bz.system.System) !*App {
        const app = try a.create(App);
        app.* = .{
            .a = a,
            .sys = sys,
            .ui = .{ .c = .{ .px = &.{}, .w = 0, .h = 0, .font = bz.picture.ownFont(1) orelse return error.NoFont } },
            .view = .{ .a = a, .run = sys.run },
            .doc = undefined,
            .project = try Project.init(a),
            .scene = .{ .a = a },
            .around = .{ .a = a },
            .fine = .{ .a = a },
            .name = try a.dupe(u8, "Untitled"),
        };
        app.settleIn();
        return app;
    }
    fn settleIn(app: *App) void {
        const first = app.project.state.items[0];
        app.item = first.id;
        app.doc = app.project.of(first.part);
        app.whole = app.project.state.items.len > 1;
        app.items.ids.clearRetainingCapacity();
        app.items.named = 0;
        app.section = null;
        app.scene.stamp = 0;
        app.around.stamp = 0;
        app.around_mesh = null;
        app.items.forget();
        app.known.clearRetainingCapacity();
        app.leave();
    }
    pub fn deinit(app: *App) void {
        app.calm();
        if (app.keeper) |*q| q.deinit();
        for (app.recent.items) |n| app.a.free(n);
        app.recent.deinit(app.a);
        app.leave();
        app.closeModal();
        app.fine.deinit();
        app.pose.deinit(app.a);
        app.next.deinit(app.a);
        app.project.deinit();
        app.scene.deinit();
        app.around.deinit();
        app.items.deinit(app.a);
        app.known.deinit(app.a);
        app.clashes.deinit(app.a);
        app.marks.deinit(app.a);
        app.faces.deinit(app.a);
        app.edges.deinit(app.a);
        app.view.deinit();
        app.lines.deinit(app.a);
        app.picks.deinit(app.a);
        app.a.free(app.px);
        app.a.free(app.name);
        if (app.path) |p| app.a.free(p);
        app.a.destroy(app);
    }
    pub fn wide(app: *const App) f32 {
        return @floatFromInt(app.w);
    }
    pub fn high(app: *const App) f32 {
        return @floatFromInt(app.h);
    }

    pub fn say(app: *App, comptime f: []const u8, args: anytype, bad: bool) void {
        app.toast.n = (std.fmt.bufPrint(&app.toast.b, f, args) catch app.toast.b[0..0]).len;
        app.toast_bad = bad;
        app.toast_until = app.now + if (bad) @as(u64, 7000) else 3000;
    }

    fn begin(app: *App, job: @FieldType(Work, "job"), comptime label_: []const u8, args: anytype) void {
        app.calm();
        const w = app.a.create(Work) catch return app.say("Out of memory", .{}, true);
        w.* = .{ .a = app.a, .sys = app.sys, .job = job, .began = app.now };
        w.label.n = (std.fmt.bufPrint(&w.label.b, label_, args) catch w.label.b[0..0]).len;
        app.work = w;
        app.ui.focus = 0;
        w.start();
        if (w.finished()) app.finishWork();
    }
    pub fn watch(app: *App, d: doc.Draft) void {
        const w = app.a.create(Work) catch return app.doc.discard(d);
        w.* = .{ .a = app.a, .sys = app.sys, .job = .{ .change = .{ .doc = app.doc, .draft = d, .then = .stay } }, .began = app.now };
        app.fine.halt(app.sys);
        app.peek = w;
        k.begin();
        w.startAlways();
    }
    fn forgetPeek(app: *App) void {
        const w = app.peek.?;
        app.peek = null;
        w.job.change.doc.discard(w.job.change.draft);
        app.a.destroy(w);
        k.begin();
    }
    fn calm(app: *App) void {
        app.fine.halt(app.sys);
        const w = app.peek orelse return;
        w.stop();
        while (!w.finished()) app.sys.sleep(app.sys.ctx, 1);
        app.forgetPeek();
    }
    fn finishWork(app: *App) void {
        const w = app.work.?;
        app.work = null;
        k.begin();
        const failed = w.problem.n > 0 and !w.stopping;
        if (failed) app.say("{s}", .{w.problem.get()}, true) else if (w.stopping) app.say("Stopped", .{}, false);
        switch (w.job) {
            .open => |*o| {
                if (o.project == null and !failed and !w.stopping) if (o.soup != null) {
                    app.closeModal();
                    app.modal = .{ .units = .{ .o = o.*, .unit = meshes.usual(o.name, app.prefs.unit) } };
                    return app.a.destroy(w);
                };
                if (o.soup) |s| app.a.free(s.body);
                if (o.project) |*d| if (w.stopping) d.deinit() else if (o.adding) app.added(d, files.stem(o.name)) else if (o.saved) app.recovered(d.*) else app.opened(o.name, d.*);
                library.rest();
                app.a.free(o.name);
            },
            .change => |c| app.settle(c, w.stopping),
            .resize => |*r| app.resized(r, w.stopping),
            .@"export" => |e| {
                if (host.alone) app.sendOut(files.stem(e.name), !failed and !w.stopping);
                if (!failed and !w.stopping) if (e.separate) app.say("Exported {d} files", .{e.count}, false) else app.say("Exported {s}", .{files.base(e.name)}, false);
                if (!failed and !w.stopping and e.left > 0) app.say("Exported without {d} {s} of loose triangles, which STEP can't hold", .{ e.left, if (e.left == 1) "part" else "parts" }, true);
                if (e.shape) |q| q.drop();
                if (e.only) |o| app.a.free(o);
                if (e.drawing) |d| switch (d) {
                    .curves => |c| app.a.free(c),
                    .face => |f| f.shape.drop(),
                    .view => |v| if (v.shape) |q| q.drop(),
                };
                app.a.free(e.title);
                app.a.free(e.name);
            },
            .save => |x| {
                if (!failed) app.saved(x);
                app.a.free(x.name);
            },
            .check => |*c| {
                app.a.free(c.only);
                if (w.stopping) c.found.deinit(app.a) else {
                    app.clashes.deinit(app.a);
                    app.clashes = c.found;
                    app.clash = if (c.found.items.len > 0) 0 else null;
                    if (!app.whole) app.showWhole() else app.leave();
                    app.mode = .clash;
                }
            },
        }
        app.a.destroy(w);
    }
    pub fn change(app: *App, draft: anyerror!doc.Draft, then: work.Then, comptime label_: []const u8, args: anytype) void {
        const d = draft catch return app.say("Out of memory", .{}, true);
        app.begin(.{ .change = .{ .doc = app.doc, .draft = d, .then = then } }, label_, args);
    }
    pub fn startSizes(app: *App) void {
        app.leave();
        app.mode = .{ .sizes = Sizes.init(app) catch return app.say("Out of memory", .{}, true) };
        app.ui.want = if (app.project.state.sizes.len > 0) 1501 else 1500;
    }
    pub fn resize(app: *App, all: []const m.Size, changes: []const names.Change) void {
        const r = app.project.resizing(all, changes) catch return app.say("Out of memory", .{}, true);
        app.begin(.{ .resize = r }, "Changing sizes", .{});
    }
    fn resized(app: *App, r: *Project.Resizing, stopped: bool) void {
        defer r.deinit(app.a);
        if (stopped) return r.discard();
        app.project.resize(r) catch return app.say("Out of memory", .{}, true);
        app.toast_until = 0;
        app.leave();
        app.seen = null;
        for (r.docs, r.drafts) |d, w| for (w.features[@min(w.from, w.features.len)..]) |f| if (f.problem.len > 0) {
            const part = app.project.part(d.id).name;
            return app.say("{s}, {s}: {s}. Ctrl+Z brings the old sizes back.", .{ part, f.name, f.problem }, true);
        };
        if (r.lost > 0) app.say("{d} fields used a size that is gone and keep their number", .{r.lost}, false);
    }
    fn takeLinks(app: *App, d: *doc.Draft) void {
        if (app.mode != .tool and app.mode != .extrude and app.mode != .hole) return;
        const kind = d.features[d.index].kind;
        var some: [16]doc.Link = undefined;
        var text: [16][520]u8 = undefined;
        var n: usize = 0;
        for (app.ui.links[0..app.ui.linked]) |*l| {
            const field = doc.fieldOf(kind, l.id) orelse continue;
            const v = doc.get(kind, field) orelse continue;
            const t = l.text.get();
            const back = !app.ui.gives(t, v);
            if (back and !app.ui.gives(t, -v)) continue;
            some[n] = .{ .field = field, .text = if (back) std.fmt.bufPrint(&text[n], "-({s})", .{t}) catch continue else t };
            n += 1;
        }
        app.doc.linking(d, some[0..n]) catch {};
    }
    fn showLinks(app: *App, i: usize) void {
        const f = app.doc.features[i];
        for (f.links) |l| for ([_][2]u32{ .{ 100, 120 }, .{ 1000, 1040 } }) |r| for (r[0]..r[1]) |id| {
            if (std.mem.eql(u8, doc.fieldOf(f.kind, @intCast(id)) orelse continue, l.field)) app.ui.link(@intCast(id), l.text);
        };
    }
    pub fn settle(app: *App, c_: work.Change, stopped: bool) void {
        var c = c_;
        if (c.then != .removed and c.then != .turned) app.takeLinks(&c.draft);
        app.seen = null;
        const strict = c.then != .removed and c.then != .turned;
        const problem = if (strict) c.draft.features[c.draft.index].problem else "";
        if (stopped or problem.len > 0) {
            app.next.clearRetainingCapacity();
            if (!stopped) app.say("{s}", .{problem}, true);
            return app.doc.discard(c.draft);
        }
        app.doc.accept(c.draft) catch return app.say("Out of memory", .{}, true);
        app.toast_until = 0;
        app.leave();
        app.chooseNext();
        const i = c.draft.index;
        switch (c.then) {
            .leave, .stay => switch (app.doc.features[i].kind) {
                .sketch => app.pickOnly(i),
                .datum => app.feature = i,
                .split => if (app.doc.bodyCount() > 1) app.say("This part has {d} bodies now, listed under it. Assemble > Bodies to parts makes them parts.", .{app.doc.bodyCount()}, false),
                else => {},
            },
            .save => app.saveNow(),
            .save_as => app.dialog(.save),
            .extrude => app.extrudeSketch(i),
            .inserted => app.fit_next = true,
            .turned => app.feature = i,
            .removed => for (app.doc.features) |f| if (f.problem.len > 0) {
                app.say("{s}: {s}. Ctrl+Z brings it back.", .{ f.name, f.problem }, true);
                break;
            },
        }
    }

    pub fn open(app: *App, name: []const u8) void {
        const mine = app.a.dupe(u8, name) catch return;
        app.begin(.{ .open = .{ .name = mine } }, "Opening {s}", .{files.base(name)});
    }
    fn recovered(app: *App, d: Project) void {
        const q = &app.keeper.?;
        const f = q.found.items[0];
        app.opened(f.name, d);
        if (f.path) |p| app.path = app.a.dupe(u8, p) catch null;
        app.rename(f.name);
        app.project.saved = std.math.maxInt(u64);
        q.adopt(app.changeMark());
        app.say("Restored. Save it to keep it.", .{}, false);
    }
    fn opened(app: *App, name: []const u8, d: Project) void {
        app.calm();
        if (app.keeper) |*q| q.forget();
        app.leave();
        app.project.deinit();
        app.project = d;
        app.settleIn();
        app.sweep();
        if (app.path) |p| app.a.free(p);
        app.path = if (files.has(name, ".cadz") and !files.isGiven(name)) app.absolute(name) else null;
        if (!files.isOwn(app, name) and !files.isGiven(name)) app.noteRecent(name);
        app.rename(files.stem(name));
        app.fit_next = true;
        var broken: usize = 0;
        for (app.project.docs.values()) |q| for (q.features) |f| {
            broken += @intFromBool(f.problem.len > 0);
        };
        if (broken > 0) app.say("{d} steps have a problem", .{broken}, true) else app.tellLoose();
    }
    fn tellLoose(app: *App) void {
        var n: usize = 0;
        var why: []const u8 = "";
        for (app.project.state.parts) |q| if (app.project.of(q.id).solid()) |s| if (s.loose()) |t| {
            n += 1;
            why = t;
        };
        if (n == 1 and app.project.state.parts.len == 1) return app.say("It stays loose triangles: {s}", .{why}, false);
        if (n > 0) app.say("{d} of {d} parts stay loose triangles: open one to see why", .{ n, app.project.state.parts.len }, false);
    }
    pub fn noteRecent(app: *App, name: []const u8) void {
        const full = app.absolute(name) orelse return;
        app.dropRecent(full);
        app.recent.insert(app.a, 0, full) catch return app.a.free(full);
        if (app.recent.items.len > bar.recents) app.a.free(app.recent.pop().?);
        app.saveRecent();
    }
    fn dropRecent(app: *App, full: []const u8) void {
        for (app.recent.items, 0..) |n, i| if (std.mem.eql(u8, n, full)) return app.a.free(app.recent.orderedRemove(i));
    }
    fn saveRecent(app: *App) void {
        if (!app.remembers) return;
        const set = app.sys.reg_set_text orelse return;
        for (0..bar.recents) |i| {
            var b: [16]u8 = undefined;
            _ = set(app.sys.ctx, "Software\\CADZ", std.fmt.bufPrint(&b, "Recent{d}", .{i + 1}) catch return, if (i < app.recent.items.len) app.recent.items[i] else "");
        }
    }
    pub fn loadRecent(app: *App) void {
        const get = app.sys.reg_get_text orelse return;
        for (0..bar.recents) |i| {
            var b: [16]u8 = undefined;
            const n = get(app.sys.ctx, app.a, "Software\\CADZ", std.fmt.bufPrint(&b, "Recent{d}", .{i + 1}) catch return) orelse continue;
            if (n.len > 0) app.recent.append(app.a, n) catch app.a.free(n) else app.a.free(n);
        }
    }
    pub fn openRecent(app: *App, i: usize) void {
        const n = app.recent.items[i];
        if (app.sys.kind(app.sys.ctx, n) != .file) {
            app.say("{s} is gone from its folder", .{files.base(n)}, true);
            app.dropRecent(n);
            return app.saveRecent();
        }
        app.ask(.{ .open = app.a.dupe(u8, n) catch return });
    }
    fn sweep(app: *App) void {
        const all = app.project.live(app.a) catch return;
        defer app.a.free(all);
        library.sweep(all);
    }
    fn added(app: *App, d: *Project, title: []const u8) void {
        defer d.deinit();
        const p = &app.project;
        const blank = p.state.items.len == 1 and p.of(p.state.items[0].part).features.len == 0;
        const first = p.state.items;
        const ids = p.append(d, if (blank) null else title) catch return app.say("Out of memory", .{}, true);
        defer app.a.free(ids);
        if (blank) {
            p.remove(&.{first[0].id}) catch {};
            p.merge(1);
        } else p.setPlaces(ids, m.Place.moving(assembler.Items.aside(app, ids)), 0) catch {};
        if (!blank) p.merge(1);
        app.showWhole();
        app.items.ids.clearRetainingCapacity();
        app.items.ids.appendSlice(app.a, ids) catch {};
    }
    pub fn addFile(app: *App, name: []const u8) void {
        const mine = app.a.dupe(u8, name) catch return;
        app.begin(.{ .open = .{ .name = mine, .adding = true } }, "Adding {s}", .{files.base(name)});
    }

    pub fn partId(app: *const App) u32 {
        const n = app.project.item(app.item) orelse return app.project.state.parts[0].id;
        return app.project.state.items[n].part;
    }
    pub fn here(app: *const App) m.Place {
        if (app.whole) return .{};
        return app.project.state.items[app.project.item(app.item) orelse return .{}].at;
    }
    fn go(app: *App, whole: bool, id: u32) void {
        app.leave();
        const from = app.here();
        app.whole = whole;
        app.item = id;
        app.doc = app.project.of(app.partId());
        app.section = null;
        const to = app.here();
        app.cam = app.cam.enter(from, to);
        app.from = app.from.enter(from, to);
        if (app.goal) |g| app.goal = g.enter(from, to);
        app.leave();
        app.refreshScene();
    }
    pub fn openPart(app: *App, id: u32) void {
        const n = app.project.item(id) orelse return;
        if (app.project.state.items[n].hidden) app.project.hide(&.{id}, false) catch return app.say("Out of memory", .{}, true);
        app.go(false, id);
        app.items.reveal(app, id);
        if (!app.inSight()) app.fitAll(false);
    }
    fn inSight(app: *const App) bool {
        const g = app.shownMesh() orelse return false;
        return app.sees(g.lo, g.hi, 0.2);
    }
    fn sees(app: *const App, lo: V3, hi: V3, least: f64) bool {
        const c = app.goal orelse app.cam;
        const p = c.project(m.scale(lo + hi, 0.5));
        const long = m.len(hi - lo) * c.scale;
        return p[0] > 0 and p[0] < app.wide() and p[1] > app.barHeight() and p[1] < app.high() and long > least * app.high();
    }
    pub fn findSketch(app: *App, id: u32) void {
        const i = app.doc.find(id) orelse return;
        app.leave();
        app.feature = i;
        const f = app.doc.features[i];
        if (f.kind != .sketch or f.off or f.problem.len > 0) return;
        var lo: V3 = @splat(std.math.inf(f64));
        var hi: V3 = @splat(-std.math.inf(f64));
        include(f.kind.sketch.entities, f.frame, &lo, &hi);
        if (lo[0] > hi[0]) return;
        const now = app.goal orelse app.cam;
        const thin = @abs(m.dot(now.back(), f.frame.n)) < 0.15;
        if (!thin and app.sees(lo, hi, 0.08)) return;
        if (app.shownMesh()) |g| {
            lo = @min(lo, @as(V3, g.lo));
            hi = @max(hi, @as(V3, g.hi));
        }
        app.fly((if (thin) now.facing(f.frame) else now).fit(lo, hi, app.wide() - 40 * app.ui.s, app.high() - 180 * app.ui.s));
    }
    pub fn moving(app: *const App) bool {
        return app.mode == .tool and app.mode.tool.kind == .move;
    }
    pub fn findBody(app: *App, n: usize, add: bool) void {
        const g = app.shownMesh() orelse return;
        if (n >= g.part_count) return;
        const face: usize = @intCast(g.parts[n].first_face);
        if (app.moving()) return app.mode.tool.turnTo(app, face, add);
        if (!add or !app.bodies) app.leave();
        app.bodies = true;
        for (app.faces.items, 0..) |f, i| if (k.partOf(g, f) == n) {
            _ = app.faces.orderedRemove(i);
            if (app.faces.items.len == 0) app.bodies = false;
            return;
        };
        app.faces.append(app.a, face) catch {};
    }
    pub fn enterChosen(app: *App) void {
        const id = app.items.ids.items[0];
        const spot = app.items.spot;
        app.openPart(id);
        if (spot) |q| if (q.item == id) if (app.shownMesh()) |g| if (q.face < g.face_count) app.faces.append(app.a, q.face) catch {};
    }
    pub fn showWhole(app: *App) void {
        app.go(true, app.item);
        app.items.ids.clearRetainingCapacity();
        if (app.project.item(app.item) != null) app.items.ids.append(app.a, app.item) catch {};
        app.fitAll(false);
    }
    fn refreshScene(app: *App) void {
        app.hidden = !app.whole and if (app.project.item(app.item)) |n| app.project.state.items[n].hidden else false;
        if (app.unseen()) {
            app.faces.clearRetainingCapacity();
            app.edges.clearRetainingCapacity();
            app.bodies = false;
        }
        if (!app.whole) {
            const on = app.prefs.around and app.project.state.items.len > 1;
            app.around_mesh = if (on) app.around.refresh(&app.project, &.{}, .{}, .{ .skip = app.item, .into = app.here().inverse() }) catch null else null;
            return;
        }
        const snap = app.mode == .snap;
        const held = if (snap) app.mode.snap.ids.items else app.items.moving(app);
        const by = if (snap) app.mode.snap.shift() else app.items.gizmo.by;
        app.whole_mesh = app.scene.refresh(&app.project, held, by, null) catch null;
    }
    pub fn propsOf(app: *App, part: u32) ?k.Props {
        const solid = app.project.of(part).solid() orelse return null;
        if (app.known.get(part)) |q| if (q.of == solid) return q.props;
        if (app.peek != null) return null;
        const props = solid.measure() catch return null;
        app.known.put(app.a, part, .{ .of = solid, .props = props }) catch {};
        return props;
    }
    pub fn linkedItem(app: *const App) ?usize {
        const id = if (!app.whole) app.item else if (app.items.ids.items.len == 1) app.items.ids.items[0] else return null;
        const n = app.project.item(id) orelse return null;
        return if (app.project.copies(app.project.state.items[n].part) > 1) n else null;
    }
    pub fn duplicate(app: *App, linked: bool) void {
        const p = &app.project;
        var mine = [_]u32{app.item};
        const from = app.a.dupe(u32, if (app.whole) app.items.ids.items else &mine) catch return;
        defer app.a.free(from);
        if (from.len == 0) return;
        const by = assembler.Items.beside(app, from);
        if (app.whole) if (app.items.chosenGroup(app)) |g| {
            const new = p.copyGroup(g, linked, m.Place.moving(by)) catch return app.say("Out of memory", .{}, true);
            app.items.chooseGroup(app, new, false);
            return app.say("{s}", .{if (linked) "Linked copies: their shapes and materials change with the originals" else "Independent copies: they change on their own"}, false);
        };
        var made: std.ArrayListUnmanaged(u32) = .empty;
        defer made.deinit(app.a);
        for (from) |id| if (p.item(id)) |n| {
            const new = p.duplicate(n, linked, p.state.items[n].at.then(m.Place.moving(by))) catch return app.say("Out of memory", .{}, true);
            made.append(app.a, new) catch {};
        };
        if (made.items.len == from.len) p.copyJoints(from, made.items) catch {};
        p.merge(@max(1, made.items.len) - 1);
        if (!app.whole) app.showWhole();
        app.items.ids.clearRetainingCapacity();
        app.items.ids.appendSlice(app.a, made.items) catch {};
        app.say("{s}", .{if (linked) "A linked copy: its shape and material change with the original" else "An independent copy: it changes on its own"}, false);
    }
    pub fn separate(app: *App) void {
        const n = app.linkedItem() orelse return;
        app.project.separate(n) catch return app.say("Out of memory", .{}, true);
        if (!app.whole) app.openPart(app.item);
        app.say("It changes on its own now", .{}, false);
    }
    pub fn spreadable(app: *const App) ?usize {
        const id = if (!app.whole) app.item else if (app.items.ids.items.len == 1) app.items.ids.items[0] else return null;
        const n = app.project.item(id) orelse return null;
        return if (app.project.of(app.project.state.items[n].part).bodyCount() > 1) n else null;
    }
    pub fn spread(app: *App) void {
        const n = app.spreadable() orelse return;
        const count = app.project.of(app.project.state.items[n].part).bodyCount();
        if (count > 100) return app.say("This part has {d} bodies: 100 at most can become parts", .{count}, true);
        if (!app.whole) app.showWhole();
        app.calm();
        const g = (app.project.spread(n) catch return app.say("These bodies can't be told apart", .{}, true)) orelse return;
        app.items.open.put(app.a, g, {}) catch {};
        app.items.chooseGroup(app, g, false);
        app.item = app.items.ids.items[0];
        app.doc = app.project.of(app.partId());
        app.leave();
        app.say("{d} parts now, in the same place", .{count}, false);
    }
    pub fn newPart(app: *App) void {
        var d = doc.Doc.init(app.a) catch return;
        const id = app.project.addPart("Part 1", d, .{}, null) catch return d.deinit();
        app.openPart(id);
    }
    pub fn removeItems(app: *App) void {
        if (app.items.ids.items.len == 0) return;
        if (app.items.ids.items.len == app.project.state.items.len) return app.say("An assembly keeps at least one part", .{}, true);
        app.project.remove(app.items.ids.items) catch return app.say("Out of memory", .{}, true);
        app.items.ids.clearRetainingCapacity();
        app.leave();
    }
    pub fn startSnap(app: *App, joint: ?@import("joints.zig").Kind) void {
        app.leave();
        app.mode = .{ .snap = .{ .joint = joint } };
    }
    pub fn materialPart(app: *const App) ?u32 {
        if (!app.whole) return app.partId();
        if (app.items.ids.items.len == 0) return null;
        return app.project.state.items[app.project.item(app.items.ids.items[0]) orelse return null].part;
    }
    pub fn startMaterial(app: *App) void {
        app.leave();
        app.mode = .material;
    }
    pub fn startMeasure(app: *App) void {
        app.leave();
        app.mode = .{ .measure = .{} };
    }
    pub fn startSection(app: *App) void {
        app.leave();
        if (app.section == null) app.section = inspect.Section.on(app, .{ 1, 0, 0 });
        app.mode = .section;
    }
    pub fn cutting(app: *const App) ?m.Frame {
        return if (app.section) |q| q.frame() else null;
    }
    pub fn startCheck(app: *App) void {
        const only = app.a.dupe(u32, if (app.whole) app.items.ids.items else &.{}) catch return;
        app.begin(.{ .check = .{ .project = &app.project, .only = only } }, "Looking for overlaps", .{});
    }
    pub fn looseness(app: *const App) ?[]const u8 {
        return (app.doc.solid() orelse return null).loose();
    }
    fn refuses(app: *App) bool {
        if (app.looseness() == null) return false;
        app.say("{s}", .{doc.loose}, true);
        return true;
    }
    pub fn startTool(app: *App, kind: doc.Kind) void {
        if (kind != .datum and app.refuses()) return;
        var arena: std.heap.ArenaAllocator = .init(app.a);
        defer arena.deinit();
        const x = app.prefill(arena.allocator(), kind) catch kind;
        app.leave();
        app.mode = .{ .tool = Tooler.init(app, null, x) catch return app.say("Out of memory", .{}, true) };
        app.ui.want = 1000;
    }
    fn prefill(app: *App, a: std.mem.Allocator, kind: doc.Kind) !doc.Kind {
        var o = kind;
        const g = app.shownMesh();
        var edges: std.ArrayListUnmanaged(doc.EdgeRef) = .empty;
        var faces: std.ArrayListUnmanaged(doc.FaceRef) = .empty;
        var bodies: std.ArrayListUnmanaged(doc.FaceRef) = .empty;
        if (g) |q| {
            for (app.edges.items) |i| if (kind != .fillet or q.edges[i].smooth == 0) try edges.append(a, doc.edgeRef(q, i));
            for (app.faces.items) |i| {
                try faces.append(a, doc.refOf(q, i));
                const part = k.partOf(q, i);
                const seen = for (bodies.items) |b| {
                    if (k.partOf(q, doc.nearest(q, b, false).?) == part) break true;
                } else false;
                if (!seen) try bodies.append(a, doc.refOf(q, i));
            }
            if (bodies.items.len == 0 and q.part_count == 1 and q.face_count > 0) try bodies.append(a, doc.refOf(q, 0));
        }
        const face: ?doc.FaceRef = if (app.onlyFlat()) |i| doc.refOf(g.?, i) else null;
        const picks = try a.dupe([2]f64, app.picks.items);
        const chosen: ?doc.Feature = if (app.feature) |i| app.doc.features[i] else null;
        const step: ?u32 = if (chosen) |f| switch (f.kind) {
            .extrude, .hole, .revolve, .sweep, .loft, .text => f.id,
            else => null,
        } else null;
        const plane: ?doc.Plane = if (chosen != null and chosen.?.kind == .datum) blk: {
            var q = doc.Plane.of(chosen.?.frame, null);
            q.datum = chosen.?.id;
            break :blk q;
        } else if (face) |f| blk: {
            const i = app.onlyFlat().?;
            break :blk doc.Plane.of(m.Frame.on(g.?.faces[i].point, g.?.faces[i].normal), f);
        } else null;
        switch (o) {
            .fillet => |*x| {
                x.edges = edges.items;
                x.faces = faces.items;
            },
            inline .tilt, .push => |*x| x.faces = faces.items,
            .thread => |*x| if (g) |q| {
                var round: std.ArrayListUnmanaged(doc.FaceRef) = .empty;
                for (app.faces.items) |i| if (q.faces[i].kind == k.c.CZ_CYLINDER) {
                    if (round.items.len == 0) x.pitch = Tooler.pitchOf(q, i);
                    try round.append(a, doc.refOf(q, i));
                };
                x.faces = round.items;
            },
            .text => |*x| {
                x.plane = plane;
                if (app.onlyFlat()) |i| if (plane) |p| {
                    x.at = p.frame().of(g.?.faces[i].center);
                };
            },
            .shell => |*x| x.faces = faces.items,
            .split => |*x| {
                x.bodies = bodies.items;
                if (chosen != null and chosen.?.kind == .datum) x.plane = plane;
            },
            .move => |*x| x.bodies = bodies.items,
            .combine => |*x| if (bodies.items.len > 0) {
                x.bodies = bodies.items[0..1];
                x.tools = bodies.items[1..];
            },
            .remove => |*x| x.bodies = if (app.faces.items.len > 0) bodies.items else &.{},
            inline .mirror, .pattern => |*x| {
                if (step) |id| x.step = id else x.bodies = bodies.items;
                if (@hasField(@TypeOf(x.*), "plane") and chosen != null and chosen.?.kind == .datum) x.plane = plane;
            },
            inline .revolve, .sweep => |*x| if (picks.len > 0) {
                x.sketch = app.picked;
                x.picks = picks;
            } else if (chosen != null and chosen.?.kind == .sketch) {
                x.sketch = chosen.?.id;
                if (chosen.?.regions) |r| if (app.onlyRegion(r, chosen.?.frame)) |p| {
                    x.picks = try a.dupe([2]f64, &.{p});
                };
            } else {
                x.face = face;
            },
            .loft => |*x| {
                const all = try a.alloc(doc.Section, picks.len);
                for (all, picks) |*to, p| to.* = .{ .sketch = app.picked, .at = p };
                x.sections = all;
            },
            .datum => |*x| x.a = plane,
            else => {},
        }
        return o;
    }
    fn onlyFlat(app: *const App) ?usize {
        if (app.faces.items.len != 1) return null;
        const g = app.shownMesh() orelse return null;
        const i = app.faces.items[0];
        return if (i < g.face_count and g.faces[i].kind == k.c.CZ_PLANE) i else null;
    }

    fn absolute(app: *App, name: []const u8) ?[]u8 {
        if (name.len > 0 and (name[0] == '/' or name[0] == '\\' or std.mem.indexOfScalar(u8, name, ':') != null)) return app.a.dupe(u8, name) catch null;
        var b: [1024]u8 = undefined;
        const f = app.sys.folder(app.sys.ctx, &b);
        const slash: []const u8 = if (std.mem.indexOfScalar(u8, f, '\\') != null) "\\" else "/";
        const gap = if (f.len > 0 and (f[f.len - 1] == '/' or f[f.len - 1] == '\\')) "" else slash;
        return std.mem.concat(app.a, u8, &.{ f, gap, name }) catch null;
    }
    fn rename(app: *App, stem: []const u8) void {
        const n = app.a.dupe(u8, stem) catch return;
        app.a.free(app.name);
        app.name = n;
        app.entitle();
    }
    pub fn call(app: *App, typed: []const u8) void {
        var to = std.mem.trim(u8, typed, " ");
        if (files.has(to, ".cadz")) to = files.stem(to);
        if (to.len == 0 or std.mem.eql(u8, to, app.name)) return;
        if (std.mem.indexOfAny(u8, to, "/\\:*?\"<>|") != null) return app.say("A name can't have any of / \\ : * ? \" < > |", .{}, true);
        if (app.path) |old| {
            const folder = old[0 .. old.len - files.base(old).len];
            const new = std.mem.concat(app.a, u8, &.{ folder, to, ".cadz" }) catch return;
            if (!std.ascii.eqlIgnoreCase(old, new) and app.sys.kind(app.sys.ctx, new) != .none) {
                defer app.a.free(new);
                return app.say("There is already a {s}", .{files.base(new)}, true);
            }
            if (!app.sys.change(app.sys.ctx, .rename, old, new)) {
                defer app.a.free(new);
                return app.say("{s} can't be renamed", .{files.base(old)}, true);
            }
            app.dropRecent(old);
            app.a.free(old);
            app.path = new;
            app.noteRecent(new);
            app.say("The file is {s} now", .{files.base(new)}, false);
        }
        app.rename(to);
    }
    pub fn entitle(app: *App) void {
        const t = std.fmt.allocPrint(app.a, "{s} - CADZ", .{app.name}) catch return;
        defer app.a.free(t);
        app.sys.window(app.sys.ctx, .{ .title = t });
    }
    fn fresh(app: *App) void {
        const d = Project.init(app.a) catch return;
        app.calm();
        if (app.keeper) |*q| q.forget();
        app.leave();
        app.project.deinit();
        app.project = d;
        app.settleIn();
        app.sweep();
        if (app.path) |p| app.a.free(p);
        app.path = null;
        app.rename("Untitled");
    }
    fn insert(app: *App, name: []const u8) void {
        if (meshes.is(name)) {
            const mine = app.a.dupe(u8, name) catch return;
            return app.begin(.{ .open = .{ .name = mine, .inserting = true } }, "Reading {s}", .{files.base(name)});
        }
        const data = app.sys.read(app.sys.ctx, app.a, name) orelse return app.say("Can't read {s}", .{name}, true);
        defer app.a.free(data);
        const base = files.base(name);
        app.change(app.doc.adding(base, .{ .import = .{ .file = base, .data = data } }), .inserted, "Inserting {s}", .{base});
    }
    fn arrive(app: *App) void {
        const x = app.modal.units;
        app.modal = .none;
        app.ui.focus = 0;
        const unit = meshes.units[x.unit];
        switch (meshes.Format.ofName(x.o.name) orelse .x) {
            .stl, .glb, .gltf => {},
            else => {
                app.prefs.unit = @intCast(x.unit);
                app.savePrefs();
            },
        }
        var o = x.o;
        o.mm = unit.mm;
        o.round = app.prefs.round;
        if (!o.inserting) return app.begin(.{ .open = o }, "Building {s}", .{files.base(o.name)});
        defer {
            app.a.free(o.soup.?.body);
            app.a.free(o.name);
        }
        const text = o.soup.?.text(app.a, o.mm, o.round) catch return app.say("Out of memory", .{}, true);
        defer app.a.free(text);
        const base = files.base(o.name);
        app.change(app.doc.adding(base, .{ .import = .{ .file = base, .data = text } }), .inserted, "Inserting {s}", .{base});
    }
    fn drawUnits(app: *App) void {
        const u = &app.ui;
        const s = u.s;
        const x = &app.modal.units;
        const soup = x.o.soup.?;
        const w = @min(460 * s, app.wide() - 24 * s);
        const r: Rect = .{ .x = (app.wide() - w) / 2, .y = (app.high() - 262 * s) / 2, .w = w, .h = 262 * s };
        u.c.round(r, 8 * s, theme.panel, 1);
        const in = r.w - 40 * s;
        const left = r.x + 20 * s;
        u.c.bold(left, r.y + 18 * s, 18 * s, "What is its unit?", theme.text);
        var b: [160]u8 = undefined;
        u.c.textIn(.{ .x = left, .y = r.y + 46 * s, .w = in, .h = 20 * s }, 14 * s, std.fmt.bufPrint(&b, "{s}: {d} {s}, {d} triangles", .{ files.base(x.o.name)[0..@min(60, files.base(x.o.name).len)], soup.parts, if (soup.parts == 1) "mesh" else "meshes", soup.triangles }) catch "", theme.dim);
        var names_: [meshes.units.len][]const u8 = undefined;
        for (&names_, meshes.units) |*n, q| n.* = q.name;
        _ = u.choice(.{ .x = left, .y = r.y + 78 * s, .w = in, .h = 32 * s }, &names_, &x.unit);
        const mm = meshes.units[x.unit].mm;
        u.c.textIn(.{ .x = left, .y = r.y + 122 * s, .w = in, .h = 22 * s }, 15 * s, std.fmt.bufPrint(&b, "It will be {d:.2} x {d:.2} x {d:.2} mm", .{ soup.size[0] * mm, soup.size[1] * mm, soup.size[2] * mm }) catch "", theme.text);
        if (u.check(.{ .x = left, .y = r.y + 154 * s, .w = in, .h = 26 * s }, "Make round shapes round", &app.prefs.round)) app.savePrefs();
        const y = r.y + r.h - 54 * s;
        if (u.button(.{ .x = r.x + r.w - 240 * s, .y = y, .w = 104 * s, .h = 34 * s }, "Cancel", .plain) or u.in.key(Key.esc)) return app.closeModal();
        if (u.button(.{ .x = r.x + r.w - 126 * s, .y = y, .w = 106 * s, .h = 34 * s }, if (x.o.adding) "Add" else if (x.o.inserting) "Insert" else "Open", .main) or u.in.key(Key.enter) or u.in.key(Key.pad_enter)) app.arrive();
    }
    pub fn save(app: *App, name: []const u8) void {
        const full = app.absolute(name) orelse return;
        app.begin(.{ .save = .{ .name = full, .project = &app.project, .changes = app.project.total() } }, "Saving {s}", .{files.base(name)});
    }
    fn saved(app: *App, x: work.Save) void {
        const full = app.a.dupe(u8, x.name) catch return;
        app.rename(files.stem(full));
        if (app.path) |p| app.a.free(p);
        app.path = full;
        app.project.saved = x.changes;
        app.noteRecent(x.name);
        if (app.keeper) |*q| q.forget();
        if (host.alone and app.prefs.download) app.download(full);
        app.say(if (host.alone) "Kept in this browser" else "Saved", .{}, false);
        app.continueAfter();
    }
    pub const Source = enum { sketch, face, view };
    pub fn drawingSource(app: *const App) Source {
        if (app.whole) return .view;
        if (app.feature) |i| if (app.doc.features[i].kind == .sketch) return .sketch;
        if (app.picks.items.len > 0) return .sketch;
        return if (app.onlyFlat() != null) .face else .view;
    }
    fn drawingOf(app: *App) !work.Drawing {
        switch (app.drawingSource()) {
            .sketch => {
                const i = app.feature orelse app.doc.find(app.picked) orelse return error.Nothing;
                var c: std.ArrayListUnmanaged(k.Curve) = .empty;
                errdefer c.deinit(app.a);
                const q = app.doc.features[i].kind.sketch;
                for (q.entities, 0..) |e, n| if (!q.guide(n)) try e.curves(&c, app.a);
                return .{ .curves = try c.toOwnedSlice(app.a) };
            },
            .face => {
                const i = app.onlyFlat().?;
                const f = app.shownMesh().?.faces[i];
                return .{ .face = .{ .shape = app.shownSolid().?.keep(), .i = i, .frame = m.Frame.on(f.point, f.normal) } };
            },
            .view => return .{ .view = .{ .shape = if (app.whole) null else (app.shownSolid() orelse return error.Nothing).keep(), .frame = .{ .o = app.middle(), .x = app.cam.right(), .n = app.cam.back() }, .hidden = app.prefs.hidden } },
        }
    }
    pub fn exportTo(app: *App, name: []const u8) void {
        const flat = files.has(name, ".dxf") or files.has(name, ".svg");
        var e: work.Export = .{ .name = undefined, .title = undefined, .project = &app.project, .detail = k.details[app.prefs.detail], .unit = app.prefs.unit };
        if (flat) {
            e.drawing = app.drawingOf() catch return app.say("There is nothing to export yet", .{}, true);
        } else if (!app.whole) {
            const s = app.doc.solid() orelse return app.say("There is nothing to export yet", .{}, true);
            e.shape = project_.painted(app.a, s, app.project.part(app.partId()).material) catch return app.say("Out of memory", .{}, true);
        }
        if (app.whole) {
            if (app.only and app.items.ids.items.len > 0) e.only = app.a.dupe(u32, app.items.ids.items) catch return;
            e.separate = app.separately and !flat;
        }
        e.title = app.a.dupeZ(u8, app.name) catch return;
        e.name = app.a.dupe(u8, name) catch return;
        app.begin(.{ .@"export" = e }, "Exporting {s}", .{files.base(name)});
    }
    pub fn rescale(app: *App) void {
        for (app.ui.in.keys) |p| if (p.ctrl) switch (p.code) {
            13, 78 => app.prefs.step(app.ui.s, true),
            12, 74 => app.prefs.step(app.ui.s, false),
            11, 82 => app.prefs.scale = 0,
            else => continue,
        } else continue;
        const chosen = @as(f32, @floatFromInt(app.prefs.scale)) / 100;
        const c = app.ui.c;
        const fits = if (c.w == 0) chosen else @max(0.75, @min(@as(f32, @floatFromInt(c.w)) / 840, @as(f32, @floatFromInt(c.h)) / 480));
        app.ui.s = if (chosen == 0) app.screen else @min(chosen, fits);
        if (app.prefs.scale == app.scaled) return;
        app.scaled = app.prefs.scale;
        app.savePrefs();
    }
    pub fn savePrefs(app: *App) void {
        if (app.remembers) app.prefs.save(app.sys);
    }
    pub fn rememberFolder(app: *App) void {
        var b: [1024]u8 = undefined;
        if (!app.remembers) return;
        if (app.sys.reg_set_text) |f| _ = f(app.sys.ctx, "Software\\CADZ", "Folder", app.sys.folder(app.sys.ctx, &b));
    }

    pub fn ask(app: *App, next: Next) void {
        if (app.project.dirty()) {
            app.closeModal();
            app.modal = .{ .confirm = next };
        } else app.proceed(next);
    }
    fn proceed(app: *App, next: Next) void {
        switch (next) {
            .quit => {
                if (app.keeper) |*q| q.forget();
                app.quit = true;
            },
            .new => app.fresh(),
            .open => |n| {
                app.open(n);
                app.a.free(n);
            },
        }
    }
    pub fn dialog(app: *App, what: files.Purpose) void {
        app.closeModal();
        var b: [300]u8 = undefined;
        const name = switch (what) {
            .open, .insert, .part, .drawing => "",
            .save => std.fmt.bufPrint(&b, "{s}.cadz", .{app.name}) catch "",
            .@"export" => app.name,
        };
        if (host.alone) {
            app.wanted = what;
            if (what != .save and what != .@"export" and !files.anyKept(app, what)) return app.sys.choose.?(app.sys.ctx);
        }
        app.modal = .{ .files = files.Dialog.init(app, what, name) };
    }
    pub fn closeModal(app: *App) void {
        switch (app.modal) {
            .files => |*d| d.deinit(),
            .units => |x| {
                app.a.free(x.o.soup.?.body);
                app.a.free(x.o.name);
            },
            .settings => app.savePrefs(),
            else => {},
        }
        app.modal = .none;
        app.ui.focus = 0;
    }
    pub fn saveNow(app: *App) void {
        if (app.path) |p| app.save(p) else app.dialog(.save);
    }
    fn continueAfter(app: *App) void {
        const n = app.after orelse return;
        app.after = null;
        app.proceed(n);
    }

    pub fn leave(app: *App) void {
        switch (app.mode) {
            .sketch => |*s| s.deinit(),
            .extrude => |*e| {
                e.picks.deinit(app.a);
                if (e.preview) |p| p.drop();
            },
            .hole => |*h| {
                h.points.deinit(app.a);
                if (h.preview) |p| p.drop();
            },
            .tool => |*q| q.deinit(app),
            .snap => |*q| q.deinit(app.a),
            .sizes => |*q| q.deinit(app.a),
            else => {},
        }
        app.mode = if (app.whole) .assembly else .model;
        app.ui.linked = 0;
        app.stand(app.here());
        app.faces.clearRetainingCapacity();
        app.edges.clearRetainingCapacity();
        app.bodies = false;
        app.hot_edge = null;
        app.hot_datum = null;
        app.hot_near = null;
        app.items.hot = null;
        app.items.gizmo = .{};
        app.items.tidy(app);
        app.feature = null;
        app.hot_face = null;
        app.hot_region = null;
        app.picks.clearRetainingCapacity();
        app.ui.focus = 0;
        app.seen = null;
    }
    pub fn shownSolid(app: *const App) ?*k.Shape {
        if (app.whole) return null;
        return switch (app.mode) {
            .tool => |*q| q.shown orelse q.base(app),
            .sketch => |*s| app.doc.before(s.index orelse app.doc.features.len),
            .extrude => |e| app.doc.before(e.index orelse app.doc.features.len),
            .hole => |h| app.doc.before(h.index orelse app.doc.features.len),
            else => app.doc.solid(),
        };
    }
    fn unseen(app: *const App) bool {
        return app.hidden and !app.whole and app.mode != .tool and app.mode != .extrude and app.mode != .hole;
    }
    pub fn shownMesh(app: *const App) ?*const k.Mesh {
        if (app.whole) return app.whole_mesh;
        if (app.unseen()) return null;
        const s = app.shownSolid() orelse return null;
        return s.mesh() catch null;
    }
    pub fn datumShown(app: *const App, i: usize) bool {
        const f = app.doc.features[i];
        if (f.kind != .datum or f.off or f.problem.len > 0) return false;
        return (f.show orelse true) or app.mode == .model and app.feature == i or app.items.points(app, .datum, f.id);
    }
    pub fn sketchShown(app: *const App, i: usize) bool {
        const f = app.doc.features[i];
        if (f.kind != .sketch or f.off or f.problem.len > 0) return false;
        return switch (app.mode) {
            .model => !app.hidden and (f.show orelse !app.doc.used(f.id)) or app.feature == i or app.items.points(app, .sketch, f.id),
            .tool => |*q| i < q.limit(app) and (f.show == true or !app.doc.used(f.id) or q.kind.uses(f.id) or q.takesAreas() and app.areasLeft(i)),
            .extrude => |e| i < (e.index orelse app.doc.features.len) and (f.show == true or e.x.sketch == f.id or !app.doc.used(f.id) or app.areasLeft(i)),
            else => false,
        };
    }

    fn areasLeft(app: *const App, i: usize) bool {
        const f = app.doc.features[i];
        if (f.kind.sketch.outline) return false;
        const g = (f.regions orelse return false).mesh() catch return false;
        var used: usize = 0;
        for (app.doc.features) |e| switch (e.kind) {
            inline .extrude, .revolve, .sweep => |x| if (x.sketch == f.id) {
                used += x.picks.len;
            },
            .loft => |x| for (x.sections) |s| {
                used += @intFromBool(s.sketch == f.id);
            },
            else => {},
        };
        return used < g.face_count;
    }

    pub fn startSketch(app: *App) void {
        if (app.onlyFlat()) |i| return app.sketchOnFace(i);
        if (app.feature) |i| if (app.doc.features[i].kind == .datum) return app.sketchOnDatum(i);
        app.leave();
        app.mode = .plane;
    }
    fn sketchOnFace(app: *App, i: usize) void {
        const g = app.shownMesh().?;
        const f = m.Frame.on(g.faces[i].point, g.faces[i].normal);
        app.sketchOn(doc.Plane.of(f, doc.refOf(g, i)), f);
    }
    pub fn sketchOnDatum(app: *App, i: usize) void {
        const f = app.doc.features[i];
        var p = doc.Plane.of(f.frame, null);
        p.datum = f.id;
        app.sketchOn(p, f.frame);
    }
    fn sketchOn(app: *App, p: doc.Plane, f: m.Frame) void {
        app.leave();
        app.enterSketch(null, .{ .plane = p }, f);
    }
    fn enterSketch(app: *App, index: ?usize, s: doc.Sketch, f: m.Frame) void {
        app.calm();
        const q = Sketcher.init(app, index, s, f) catch return app.say("Out of memory", .{}, true);
        app.mode = .{ .sketch = q };
        app.stand(.{});
        var c = (app.goal orelse app.cam).facing(f);
        if (app.doc.before(index orelse app.doc.features.len) == null and s.entities.len == 0) c.target = f.o;
        app.fly(c);
    }
    fn finishSketch(app: *App, then: work.Then) void {
        const q = &app.mode.sketch;
        const nothing = q.set.entities.items.len == 0;
        if (nothing or q.index != null and !q.changed) {
            const i = q.index;
            app.leave();
            return switch (then) {
                .save => app.saveNow(),
                .save_as => app.dialog(.save),
                .extrude => if (!nothing) app.extrudeSketch(i.?),
                else => {},
            };
        }
        const kind: doc.Kind = .{ .sketch = q.result() };
        app.change(if (q.index) |i| app.doc.setting(i, kind) else app.doc.adding(null, kind), then, "Updating the part", .{});
    }
    fn pickOnly(app: *App, i: usize) void {
        const f = app.doc.features[i];
        if (app.doc.used(f.id)) return;
        if (f.regions) |r| if (app.onlyRegion(r, f.frame)) |p| {
            app.picked = f.id;
            app.picks.append(app.a, p) catch {};
        };
    }
    fn extrudeSketch(app: *App, i: usize) void {
        app.feature = i;
        app.startExtrude();
    }
    fn onlyRegion(_: *App, r: *k.Shape, f: m.Frame) ?V2 {
        const g = r.mesh() catch return null;
        return if (g.face_count == 1) inside(g, f, 0) else null;
    }

    pub fn startExtrude(app: *App) void {
        if (app.mode == .sketch) return app.finishSketch(.extrude);
        if (app.refuses()) return;
        var way: ?V3 = null;
        var e: Extruder = .{ .index = null, .x = .{} };
        if (app.picks.items.len > 0) {
            e.x.sketch = app.picked;
            e.picks.appendSlice(app.a, app.picks.items) catch {};
        } else if (app.feature != null and app.doc.features[app.feature.?].kind == .sketch) {
            const f = app.doc.features[app.feature.?];
            e.x.sketch = f.id;
            way = f.frame.n;
            if (f.regions) |r| if (app.onlyRegion(r, f.frame)) |q| e.picks.append(app.a, q) catch {};
        } else if (app.onlyFlat()) |i| {
            e.x.face = doc.refOf(app.shownMesh().?, i);
        }
        app.leave();
        app.mode = .{ .extrude = e };
        app.ui.want = 100;
        if (app.handle()) |h| way = h.n;
        if (way) |n| if (@abs(m.dot((app.goal orelse app.cam).back(), n)) > 0.95) {
            var c = app.goal orelse app.cam;
            c.yaw += 0.5;
            c.pitch = if (@abs(c.way.turn(n)[2]) > 0.5) std.math.copysign(@as(f64, 0.6), c.pitch) else c.pitch + 0.45;
            app.fly(c);
        };
    }
    pub fn startHole(app: *App) void {
        if (app.refuses()) return;
        const face = app.onlyFlat();
        const g = app.shownMesh() orelse return app.say("There is nothing to drill yet", .{}, true);
        app.leave();
        app.mode = .{ .hole = .{ .index = null, .h = .{ .plane = doc.Plane.of(.{}, null) } } };
        if (face) |i| app.holeOn(g, i);
    }
    fn holeOn(app: *App, g: *const k.Mesh, i: usize) void {
        const h = &app.mode.hole;
        const r = doc.refOf(g, i);
        if (h.h.plane.face) |f| if (f.name == r.name and h.frame != null and @abs(h.frame.?.height(g.faces[i].point)) < 1e-6) return;
        const f = m.Frame.on(g.faces[i].point, g.faces[i].normal);
        h.frame = f;
        h.h.plane = doc.Plane.of(f, r);
        h.points.clearRetainingCapacity();
        h.stale = true;
    }
    pub fn edit(app: *App, i: usize) void {
        const f = app.doc.features[i];
        app.leave();
        defer app.showLinks(i);
        switch (f.kind) {
            .import => app.feature = i,
            .sketch => |s| {
                app.enterSketch(i, s, if (f.problem.len > 0 or f.off) s.plane.frame() else f.frame);
            },
            .extrude => |x| {
                var e: Extruder = .{ .index = i, .x = x, .auto = false, .aim = x.to != null };
                e.picks.appendSlice(app.a, x.picks) catch {};
                app.mode = .{ .extrude = e };
                app.ui.want = 100;
            },
            .hole => |x| {
                var h: Driller = .{ .index = i, .h = x, .frame = if (f.problem.len > 0 or f.off) x.plane.frame() else f.frame, .through = x.depth == 0 };
                if (x.depth > 0) h.depth = x.depth;
                if (x.head > 0) h.style = 1;
                if (x.sink > 0) h.style = 2;
                if (x.head > 0) h.head = x.head;
                if (x.head_depth > 0) h.head_depth = x.head_depth;
                if (x.sink > 0) h.sink = x.sink;
                h.points.appendSlice(app.a, x.points) catch {};
                app.mode = .{ .hole = h };
            },
            else => {
                app.mode = .{ .tool = Tooler.init(app, i, f.kind) catch return app.say("Out of memory", .{}, true) };
                app.ui.want = 1000;
            },
        }
    }
    fn finishExtrude(app: *App, then: work.Then) void {
        const e = &app.mode.extrude;
        if (e.x.face == null and e.picks.items.len == 0) return app.say("Click an area of a sketch, or a flat face", .{}, true);
        if (e.aim and e.x.to == null) return app.say("Click the face to stop at", .{}, true);
        e.x.picks = e.picks.items;
        const kind: doc.Kind = .{ .extrude = e.x };
        app.change(if (e.index) |i| app.doc.setting(i, kind) else app.doc.adding(null, kind), then, "{s}", .{if (e.x.op == .cut) "Cutting" else "Extruding"});
    }
    fn holeNow(h: *Driller) doc.Hole {
        var x = h.h;
        x.points = h.points.items;
        x.depth = if (h.through) 0 else h.depth;
        x.head = if (h.style == 1) h.head else 0;
        x.head_depth = if (h.style == 1) h.head_depth else 0;
        x.sink = if (h.style == 2) h.sink else 0;
        return x;
    }
    fn finishHole(app: *App, then: work.Then) void {
        const h = &app.mode.hole;
        if (h.points.items.len == 0) return app.say("Click on a flat face where the hole goes", .{}, true);
        const kind: doc.Kind = .{ .hole = holeNow(h) };
        app.change(if (h.index) |i| app.doc.setting(i, kind) else app.doc.adding(null, kind), then, "Drilling", .{});
    }
    pub fn finish(app: *App, then: work.Then) void {
        switch (app.mode) {
            .sketch => app.finishSketch(then),
            .extrude => app.finishExtrude(then),
            .hole => app.finishHole(then),
            .tool => |*q| q.finish(app, then),
            .sizes => |*q| q.finish(app),
            .snap => |*q| {
                q.finish(app) catch return app.say("Out of memory", .{}, true);
                app.items.ids.clearRetainingCapacity();
                app.items.ids.appendSlice(app.a, q.with.items) catch {};
                app.leave();
            },
            else => {
                app.leave();
                if (then == .save) app.saveNow() else if (then == .save_as) app.dialog(.save);
            },
        }
    }
    pub fn undo(app: *App, back: bool) void {
        if (app.mode == .sketch) return app.mode.sketch.undo(app, back);
        if (app.mode != .model and app.mode != .assembly) return app.leave();
        const p = &app.project;
        const many = p.state.items.len > 1;
        const done = p.step(back) orelse return;
        const lost = p.item(app.item) == null;
        if (lost) app.item = p.state.items[0].id;
        const here_ = app.partId();
        const word = if (back) "Undone" else "Redone";
        if (done.part) |id| {
            if (app.whole) app.say("{s} in {s}", .{ word, p.part(id).name }, false) else if (id != here_) {
                for (p.state.items) |i| if (i.part == id) {
                    app.openPart(i.id);
                    app.say("{s} in {s}", .{ word, i.name }, false);
                    break;
                };
            }
        } else if (many != (p.state.items.len > 1)) {
            app.go(!many, app.item);
        } else if (!app.whole) {
            if (lost) app.go(true, app.item) else if (many) app.say("{s} in the assembly", .{word}, false);
        }
        app.doc = p.of(app.partId());
        app.leave();
    }
    pub fn canUndo(app: *const App, back: bool) bool {
        return switch (app.mode) {
            .sketch => |*q| q.canUndo(back),
            .model, .assembly => app.project.canStep(back),
            else => false,
        };
    }

    fn stand(app: *App, at: m.Place) void {
        const way = at.then(m.Place.moving(-at.shift()));
        if (std.meta.eql(app.cam.way, way)) return;
        app.cam = app.cam.stand(way);
        app.from = app.from.stand(way);
        if (app.goal) |g| app.goal = g.stand(way);
    }
    fn fly(app: *App, to: render.Camera) void {
        app.from = app.cam;
        app.goal = to;
        app.began = app.now;
    }
    fn include(all: []const sk.Entity, f: m.Frame, lo: *V3, hi: *V3) void {
        for (all) |e| {
            var b: [5]V2 = undefined;
            var n: [5]V2 = undefined;
            for ([2][]V2{ e.handles(&b), e.middles(&n) }) |l| for (l) |p| {
                lo.* = @min(lo.*, f.at(p));
                hi.* = @max(hi.*, f.at(p));
            };
        }
    }
    fn bounds(app: *const App) [2]V3 {
        var lo: V3 = @splat(std.math.inf(f64));
        var hi: V3 = @splat(-std.math.inf(f64));
        if (app.shownMesh()) |g| {
            lo = @min(lo, @as(V3, g.lo));
            hi = @max(hi, @as(V3, g.hi));
        }
        if (app.mode == .sketch) include(app.mode.sketch.set.entities.items, app.mode.sketch.frame, &lo, &hi);
        if (!app.whole) for (app.doc.features, 0..) |f, i| if (app.sketchShown(i)) include(f.kind.sketch.entities, f.frame, &lo, &hi);
        return if (lo[0] > hi[0]) .{ .{ -50, -50, 0 }, .{ 50, 50, 0 } } else .{ lo, hi };
    }
    pub fn fitAll(app: *App, fast: bool) void {
        const lo, const hi = app.bounds();
        const c = (app.goal orelse app.cam).fit(lo, hi, app.wide() - 40 * app.ui.s, app.high() - 180 * app.ui.s);
        if (fast) app.cam = c else app.fly(c);
    }
    fn look(app: *App, yaw: f64, pitch: f64) void {
        var c = app.goal orelse app.cam;
        c.yaw = std.math.degreesToRadians(yaw);
        c.pitch = std.math.degreesToRadians(pitch);
        c.roll = 0;
        app.fly(c);
    }
    fn show(app: *App, v: View) void {
        app.look(v.yaw, v.pitch);
        app.fitAll(false);
    }
    fn animate(app: *App) void {
        const g = app.goal orelse return;
        const t = @min(1, @as(f64, @floatFromInt(app.now - app.began)) / 260);
        const e = t * t * (3 - 2 * t);
        app.cam = if (t >= 1) g else app.from.between(g, e);
        if (t >= 1) app.goal = null;
    }

    pub fn busy(app: *const App) bool {
        return app.goal != null or !app.view.finished() or app.now < app.toast_until or app.work != null or app.peek != null or app.fine.job != null;
    }
    pub fn onlyWaiting(app: *const App) bool {
        return (app.work != null or app.peek != null or app.fine.job != null) and app.goal == null and app.view.finished();
    }

    pub fn frame(app: *App, in: ui.Input, w: usize, h: usize, now: u64) ![]const u32 {
        var px = try app.once(in, w, h, now);
        var rest = in;
        rest.pressed = false;
        rest.released = false;
        rest.double = false;
        rest.wheel = 0;
        rest.pan = .{ 0, 0 };
        rest.pinch = 1;
        rest.keys = &.{};
        rest.typed = &.{};
        for (0..3) |_| {
            if (app.panelFits()) break;
            px = try app.once(rest, w, h, now);
        }
        return px;
    }
    pub fn panelFits(app: *const App) bool {
        return app.panelRect() == null or @abs(app.panel_h - app.panel_was) < 0.5;
    }
    fn once(app: *App, in: ui.Input, w: usize, h: usize, now: u64) ![]const u32 {
        const u = &app.ui;
        app.now = now;
        if (w != app.w or h != app.h) {
            app.px = try app.a.realloc(app.px, w * h);
            app.w = w;
            app.h = h;
            try app.view.resize(w, h);
        }
        u.c.px = app.px;
        u.c.w = @intCast(w);
        u.c.h = @intCast(h);
        u.in = in;
        app.rescale();
        if (app.work) |q| if (q.finished()) app.finishWork();
        u.begin();
        if (u.focus == 0) app.project.log.tag = 0;
        u.sizes = app.project.state.sizes;
        u.blocked = app.modal != .none or app.work != null or app.menu != null or app.context != null;
        app.refreshScene();
        app.probe = null;
        app.cam.cx = app.wide() / 2;
        app.cam.cy = (app.high() + app.barHeight() - app.lineHeight()) / 2;
        if (app.fit_next) {
            app.goal = null;
            app.fitAll(true);
            app.fit_next = false;
        }
        app.animate();
        app.items.list(app) catch {};
        if (app.work) |q| {
            if (app.modal == .none and in.key(Key.esc) and q.stoppable()) q.stop();
        } else if (!u.blocked) app.shortcuts();
        app.refreshScene();
        app.still = std.meta.eql(app.stood, app.cam);
        app.stood = app.cam;
        if (!app.still) app.shifted = now;
        if (app.rested(now)) app.shifted = null;
        app.probe = null;
        app.pointer();
        app.probe = null;
        app.refreshScene();
        if (app.work == null) app.refreshPreview();
        try app.drawView();
        app.drawOverlay();
        app.drawPanel();
        app.items.tree(app);
        app.drawLinked();
        app.drawTimeline();
        app.drawGizmo();
        app.drawHint();
        bar.draw(app);
        bar.menu(app);
        bar.context(app);
        if (app.asks and app.modal == .none and app.work == null and app.menu == null) bar.ask(app);
        app.drawWork();
        app.drawModal();
        app.last = .{ in.x, in.y };
        app.refine();
        return app.px;
    }

    fn viewKey(app: *const App) u64 {
        var h = std.hash.Wyhash.init(app.project.total());
        h.update(std.mem.asBytes(&[_]u64{ app.w, app.h, @intFromPtr(app.shownMesh()), @intFromPtr(app.around_mesh), if (app.whole) app.scene.version else 0, app.around.version }));
        if (app.mode == .tool) if (app.mode.tool.posed()) |at| h.update(std.mem.asBytes(&at.m));
        const c = app.cam;
        for ([_]f64{ c.target[0], c.target[1], c.target[2], c.yaw, c.pitch, c.roll, c.scale, c.cx, c.cy } ++ c.way.m) |v| h.update(std.mem.asBytes(&v));
        return h.final() | 1;
    }
    fn refine(app: *App) void {
        app.fine.collect();
        const key = app.viewKey();
        if (app.fine.job != null and app.fine.key != key) app.fine.stop();
        if (app.held or app.goal != null or app.work != null or app.peek != null or !app.view.finished()) return;
        app.fine.start(&.{ if (app.shownMesh()) |g| app.posed(g, g) else null, if (app.whole) null else app.around_mesh }, app.cam, app.wide(), app.high(), key);
    }
    pub fn finely(app: *App, g: *const k.Mesh) *const k.Mesh {
        return app.posed(g, app.fine.of(g, @intFromBool(!app.whole and g == app.around_mesh)));
    }
    fn posing(app: *const App, g: *const k.Mesh) ?m.Place {
        if (app.mode != .tool) return null;
        const at = app.mode.tool.posed() orelse return null;
        return if (at.still() or app.mode.tool.mesh(app) != g) null else at;
    }
    fn posed(app: *App, g: *const k.Mesh, seen: *const k.Mesh) *const k.Mesh {
        const at = app.posing(g) orelse return seen;
        app.pose.clearRetainingCapacity();
        app.pose.appendSlice(app.a, seen.parts[0..seen.part_count]) catch return seen;
        for (app.pose.items, 0..) |*p, i| if (app.mode.tool.holds(g, i)) carry(p, at);
        app.pose_mesh = seen.*;
        app.pose_mesh.parts = app.pose.items.ptr;
        return &app.pose_mesh;
    }
    fn carry(p: *k.Part, at: m.Place) void {
        p.at = (if (p.placed != 0) (m.Place{ .m = p.at }).then(at) else at).m;
        p.placed = 1;
    }
    fn partShown(app: *const App, g: *const k.Mesh, i: usize) k.Part {
        var p = app.fine.part(g.parts[i]);
        if (app.posing(g)) |at| if (app.mode.tool.holds(g, i)) carry(&p, at);
        return p;
    }
    pub fn chooseNext(app: *App) void {
        defer app.next.clearRetainingCapacity();
        if (app.mode != .model or app.next.items.len == 0) return;
        const g = app.shownMesh() orelse return;
        for (app.next.items) |r| app.faces.append(app.a, doc.nearest(g, r, false) orelse continue) catch {};
        app.bodies = app.faces.items.len > 0;
    }
    fn bodyMiddle(app: *const App) ?V3 {
        const b = app.bodyBox() orelse return null;
        return m.scale(b[0] + b[1], 0.5);
    }
    fn bodyBox(app: *const App) ?[2]V3 {
        if (app.mode != .model or !app.bodies) return null;
        const g = app.shownMesh() orelse return null;
        var lo: V3 = @splat(1e300);
        var hi: V3 = @splat(-1e300);
        for (app.faces.items) |i| if (i < g.face_count) {
            const p = g.parts[k.partOf(g, i)];
            lo = @min(lo, @as(V3, p.lo));
            hi = @max(hi, @as(V3, p.hi));
        };
        return if (lo[0] > hi[0] or app.looseness() != null) null else .{ lo, hi };
    }
    fn grabBody(app: *App, press: bool) bool {
        if (!press or !app.body.touches(app, app.bodyMiddle() orelse return false)) return false;
        app.startTool(.{ .move = .{} });
        app.ui.want = 0;
        if (app.mode != .tool) return false;
        app.mode.tool.gizmo.off = app.body.off;
        return app.mode.tool.grab(app, true);
    }

    pub const Nudge = struct {
        d: V3 = .{ 0, 0, 0 },
        v: f64 = 0,
        axis: V3 = .{ 0, 0, 1 },
        angle: f64 = 0,

        pub fn at(n: Nudge, o: V3) m.Place {
            return if (n.angle == 0) m.Place.moving(n.d) else m.Place.turning(o, n.axis, n.angle);
        }
    };
    fn nearest(d: V3, but: ?usize) struct { usize, V3 } {
        var best: usize = if (but == 0) 1 else 0;
        for (best + 1..3) |i| if (i != but and @abs(d[i]) > @abs(d[best]) + 1e-6) {
            best = i;
        };
        var o: V3 = .{ 0, 0, 0 };
        o[best] = if (d[best] < 0) -1 else 1;
        return .{ best, o };
    }
    fn nudge(app: *App, p: bz.system.Press) bool {
        const turning = p.code == 26 or p.code == 27;
        const back = p.code == Key.left or p.code == Key.down or p.code == 27;
        if (!turning and p.code != Key.left and p.code != Key.right and p.code != Key.up and p.code != Key.down or p.alt) return false;
        switch (app.mode) {
            .assembly => if (app.items.ids.items.len == 0) return false,
            .tool => |q| if (q.kind != .move) return false,
            .model => if (app.bodyMiddle() == null) return false,
            else => return false,
        }
        const u = &app.ui;
        const in_place = u.focus >= 1000 and u.focus < 1006 or u.focus >= 1210 and u.focus < 1226;
        if (u.focus != 0 and !(in_place and (u.all or p.code == Key.up or p.code == Key.down))) return false;

        const sign: f64 = if (back) -1 else 1;
        var by: Nudge = .{};
        if (turning) {
            by.axis = nearest(app.cam.back(), null)[1];
            by.angle = sign * std.math.degreesToRadians(@as(f64, if (p.shift) 90 else if (p.ctrl) 1 else 15));
            by.v = std.math.radiansToDegrees(by.angle);
        } else {
            const right = nearest(app.cam.right(), null);
            const way = if (p.code == Key.left or p.code == Key.right) right[1] else nearest(app.cam.up(), right[0])[1];
            by.v = sign * @as(f64, @floatFromInt(app.prefs.nudge)) / 1000 * @as(f64, if (p.shift) 10 else if (p.ctrl) 0.1 else 1);
            by.d = m.scale(way, by.v);
        }
        if (app.mode == .model) {
            app.startTool(.{ .move = .{} });
            u.want = 0;
        }
        if (app.mode == .tool) {
            if (!app.mode.tool.nudge(app, by)) return false;
        } else {
            const now = app.sys.millis(app.sys.ctx);
            if (now - app.nudged > 1000) app.nudges +%= 1;
            app.nudged = now;
            app.items.nudge(app, by, 0xA << 60 | @as(u64, app.nudges));
        }
        u.nudged = true;
        if (u.focus != 0) u.all = true;
        u.renew();
        u.spend(p.code);
        return true;
    }
    pub fn openView(app: *const App) Rect {
        const s = app.ui.s;
        const edge = 56 * s;
        const left = if (assembler.Items.treeRect(app)) |r| r.x + r.w else 0;
        const right = if (app.panelRect()) |r| r.x else app.wide();
        const top = app.barHeight();
        const low = app.high() - app.lineHeight() - 50 * s;
        return .{ .x = left + edge, .y = top + edge, .w = @max(1, right - left - 2 * edge), .h = @max(1, low - top - 2 * edge) };
    }

    fn shortcuts(app: *App) void {
        const u = &app.ui;
        const in = &u.in;
        for (in.keys) |p| {
            if (app.nudge(p)) continue;
            if (p.ctrl) switch (p.code) {
                44 => app.undo(!p.shift),
                21 => app.undo(false),
                31 => app.finish(if (p.shift) .save_as else .save),
                24 => app.dialog(.open),
                18 => bar.hurry(app, .@"export"),
                23 => bar.hurry(app, .add_file),
                49 => app.ask(.new),
                32 => bar.hurry(app, if (p.shift) .clone else .link),
                else => for (views) |v| if (v.key == p.code and !p.alt) app.show(v),
            } else if (p.code == Key.f1) {
                app.showDocs();
            } else if (p.code == Key.esc) {
                const only_field = u.typing() and switch (app.mode) {
                    .model, .assembly => true,
                    .sketch => |*q| q.tool == .select and q.editing == null,
                    else => app.moving(),
                };
                if (only_field and app.mode != .sketch) u.revert = u.focus;
                u.focus = 0;
                if (app.nav == .box) app.nav = .none else if (!only_field) switch (app.mode) {
                    .sketch => |*s| if (app.nav != .none) {
                        app.nav = .none;
                    } else if (!s.escape()) app.finish(.leave),
                    .assembly => {
                        app.nav = .none;
                        app.items.clear();
                    },
                    .model => {
                        const nothing = app.nav == .none and app.faces.items.len + app.edges.items.len + app.picks.items.len == 0 and app.feature == null;
                        if (nothing and app.project.state.items.len > 1) return app.showWhole();
                        app.nav = .none;
                        app.faces.clearRetainingCapacity();
                        app.edges.clearRetainingCapacity();
                        app.bodies = false;
                        app.feature = null;
                        app.picks.clearRetainingCapacity();
                    },
                    else => app.leave(),
                };
            } else if (p.code == Key.enter or p.code == Key.pad_enter) {
                if (u.typing() and app.moving()) u.focus = 0 else switch (app.mode) {
                    .extrude, .hole, .tool, .snap, .section, .measure, .material, .clash, .sizes => app.finish(.leave),
                    .model, .assembly => if (!app.items.titling) {
                        u.focus = 0;
                    },
                    else => {},
                }
            } else if (p.code == Key.tab and !u.typing()) {
                if (app.moving() or app.bodyMiddle() != null) u.want = 1000 else if (app.mode == .assembly and app.items.ids.items.len > 0) bar.hurry(app, .move);
            } else if (p.code == Key.delete and !u.typing() and app.mode == .assembly) {
                app.removeItems();
            } else if (p.code == Key.delete and !u.typing() and app.mode == .model) {
                if (app.feature) |i| app.removeFeature(i) else if (app.bodies) app.startTool(.{ .remove = .{} });
            } else if (!u.typing()) {
                app.letter(p.code);
                u.spend(p.code);
            }
            if (app.modal != .none or app.work != null) return;
        }
    }
    pub fn showDocs(app: *App) void {
        const show_it = app.sys.docs orelse return;
        if (!show_it(app.sys.ctx, "cadz", "https://cadzdos.pages.dev/docs/")) app.say("Can't open a browser", .{}, true);
    }
    fn sharpChosen(app: *const App) bool {
        const g = app.shownMesh() orelse return false;
        return for (app.edges.items) |i| {
            if (g.edges[i].smooth == 0) break true;
        } else false;
    }
    fn letter(app: *App, code: u8) void {
        if (code == 33) return if (app.mode == .model and app.sharpChosen()) bar.hurry(app, .fillet) else app.fitAll(false);
        if (code == 34) {
            const on = if (app.mode == .sketch) &app.prefs.sketch_grid else &app.prefs.grid;
            on.* = !on.*;
            app.savePrefs();
            return;
        }
        if (code == Key.home) return app.show(views[0]);
        if (app.mode == .sketch) {
            if (code == 18) app.startExtrude() else app.mode.sketch.letter(app, code);
            return;
        }
        if (app.mode != .model and app.mode != .assembly) return;
        switch (code) {
            31 => bar.hurry(app, .sketch),
            18 => bar.hurry(app, .extrude),
            35 => bar.hurry(app, .hole),
            50 => bar.hurry(app, .move),
            60 => bar.renameChosen(app),
            23 => bar.hurry(app, .measure),
            36 => bar.hurry(app, .snap),
            37 => bar.hurry(app, .joint),
            25 => bar.hurry(app, .sizes),
            48 => app.nav = .box,
            17 => app.toggleWire(),
            else => {},
        }
    }

    pub fn barHeight(app: *const App) f32 {
        return 58 * app.ui.s;
    }
    pub fn lineHeight(app: *const App) f32 {
        return 42 * app.ui.s;
    }
    fn panelRect(app: *const App) ?Rect {
        const s = app.ui.s;
        if (app.mode == .model and app.feature == null and app.faces.items.len == 0 and app.edges.items.len == 0 and app.picks.items.len == 0) {
            if (app.doc.features.len > 0 or app.work != null) return null;
        }
        const w = 268 * s;
        return .{ .x = app.wide() - w - 12 * s, .y = app.barHeight() + 12 * s, .w = w, .h = app.panel_h };
    }
    pub fn onView(app: *const App) bool {
        const u = &app.ui;
        if (app.modal != .none or app.menu != null or app.context != null or u.in.y < app.barHeight() or u.in.y >= app.high() - app.lineHeight()) return false;
        if (app.panelRect()) |r| if (r.has(u.in.x, u.in.y)) return false;
        if (app.linkRect()) |r| if (r.has(u.in.x, u.in.y)) return false;
        if (assembler.Items.treeRect(app)) |r| if (r.has(u.in.x, u.in.y)) return false;
        if (app.work != null and app.workRect().has(u.in.x, u.in.y)) return false;
        return !app.gizmoRect().has(u.in.x, u.in.y) and !app.navRect().has(u.in.x, u.in.y) and !app.viewsRect().has(u.in.x, u.in.y);
    }

    fn pointer(app: *App) void {
        const u = &app.ui;
        const in = &u.in;
        const free = app.onView();
        const x: i32 = @intFromFloat(in.x);
        const y: i32 = @intFromFloat(in.y);
        const press = free and (in.pressed or ((in.right or in.middle) and app.drag == .none and !app.held));
        app.click = false;
        app.asks = false;
        if (in.right and app.ask_at == null) app.ask_at = .{ in.x, in.y };
        if (app.ask_at) |p| if (@max(@abs(in.x - p[0]), @abs(in.y - p[1])) > 4 * u.s) {
            app.ask_at = .{ -1e6, 0 };
        } else if (!in.right) {
            app.asks = true;
        };
        if (!in.right) app.ask_at = null;

        if (press) {
            app.held = true;
            app.moved = false;
            app.down = .{ in.x, in.y };
            app.last = app.down;
            app.grabbed = app.cam.unproject(.{ in.x, in.y, 0 });
            app.setPivot();
        }
        if (app.held and !app.still and (app.drag == .none or app.drag == .box)) {
            const p = app.cam.project(app.grabbed);
            app.down = .{ @floatCast(p[0]), @floatCast(p[1]) };
        }
        if (app.held and @max(@abs(in.x - app.down[0]), @abs(in.y - app.down[1])) > 4 * u.s) app.moved = true;
        const idle = app.work == null;
        const way: Drag = if (in.space and !u.typing()) .pan else if (in.ctrl) .zoom else app.nav;
        const steer = way != .none;
        const knob = idle and !steer and app.mode == .extrude and app.dragKnob(press and in.pressed);
        const down = press and in.pressed;
        const spot = idle and !steer and switch (app.mode) {
            .hole => app.dragSpot(down),
            .tool => |*q| q.grab(app, down),
            .assembly => app.items.grab(app, down),
            .model => app.grabBody(down),
            .section => app.section.?.grab(app, down),
            else => false,
        };
        if (app.held and app.drag == .none and !knob and !spot) {
            if (in.middle) app.drag = if (in.shift) .orbit else .pan;
            if (in.right and app.moved) app.drag = if (in.shift) .pan else .orbit;
            if (in.left and app.moved) app.drag = if (steer) way else if (app.mode != .sketch) (if (in.shift) .pan else .orbit) else if (app.mode.sketch.idle()) .pan else .none;
        }
        const dx = in.x - app.last[0];
        const dy = in.y - app.last[1];
        if ((dx != 0 or dy != 0) and app.drag != .none) {
            app.goal = null;
            if (app.drag == .box) {} else if (app.drag == .pan) {
                app.panBy(dx, dy);
            } else if (app.drag == .zoom) {
                app.zoomAt(app.down[0], app.down[1], -dy / (30 * u.s));
            } else {
                app.turnBy(dx, dy);
            }
        }
        if (free and in.wheel != 0) {
            app.goal = null;
            app.zoomAt(in.x, in.y, in.wheel);
        }
        if (free and (in.pan[0] != 0 or in.pan[1] != 0)) {
            app.goal = null;
            const by = [2]f32{ in.pan[0] * u.s, in.pan[1] * u.s };
            if (in.ctrl) app.zoomAt(in.x, in.y, by[1] / (30 * u.s)) else if (in.shift) {
                app.setPivot();
                app.turnBy(by[0], by[1]);
            } else app.panBy(by[0], by[1]);
        }
        if (free and in.pinch != 1) {
            app.goal = null;
            app.zoomAt(in.x, in.y, @log(@as(f64, in.pinch)) / @log(1.18));
        }
        if (in.released) app.click = app.held and !app.moved and app.drag == .none and !knob and !spot;
        if (in.released and app.drag == .box) app.boxed(in.ctrl or in.shift);
        if (!in.left and !in.right and !in.middle) {
            app.held = false;
            app.drag = .none;
        }

        app.hot_face = null;
        app.hot_region = null;
        app.hot_edge = null;
        app.hot_datum = null;
        app.hot_near = null;
        app.items.hot = null;
        if (!idle) return;
        const seeing = free and app.drag == .none and app.goal == null;
        const hovering = seeing and !spot;
        switch (app.mode) {
            .sketch => return app.mode.sketch.interact(app, free and app.drag == .none and !steer),
            .tool => |*q| {
                q.hot = .none;
                if (hovering) q.hover(app);
                return;
            },
            .assembly => {
                var face: usize = 0;
                if (hovering) if (app.faceUnder(x, y)) |i| if (app.scene.owner(.{ .i = i })) |o| {
                    app.items.hot = app.project.state.items[o.item].id;
                    face = o.spot.i;
                };
                if (!app.click or !free) return;
                const id = app.items.hot orelse return app.items.clear();
                if (in.double) return app.openPart(id);
                app.items.choose(app, id, in.ctrl or in.shift);
                app.items.spot = .{ .item = id, .face = face };
                return app.items.reveal(app, id);
            },
            .measure => |*q| {
                q.hot = if (hovering) inspect.under(app, true) else null;
                if (app.click and free) q.click(app);
                return;
            },
            .snap => |*q| {
                if (hovering) q.hover(app) else q.hot = null;
                if (app.click and free) q.click(app);
                return;
            },
            .section => {
                if (app.click and free) if (app.shownMesh()) |g| if (app.faceUnder(x, y)) |i| if (i < g.face_count and g.faces[i].kind == k.c.CZ_PLANE) {
                    app.section = .{ .f = m.Frame.on(g.faces[i].point, g.faces[i].normal), .by = -0.01 };
                };
                return;
            },
            .material, .clash, .sizes => return,
            else => {},
        }
        if (seeing and !knob) {
            if (!app.aiming()) app.hot_region = app.regionUnder(x, y);
            if (app.hot_region == null) app.hot_face = app.faceUnder(x, y);
            if (app.mode == .model or app.mode == .plane) app.hot_datum = app.datumUnder(app.depthUnder(x, y), app.doc.features.len);
            if (app.hot_datum != null) app.hot_face = null;
            if (app.mode == .model and app.hot_region == null and app.hot_datum == null) if (app.shownMesh()) |g| {
                app.hot_edge = pick_.anyEdge(app.finely(g), app.cam, in.x, in.y, 5 * u.s, app.cutting());
                if (app.hot_edge != null) app.hot_face = null;
            };
        }
        if (app.mode != .model and !app.aiming()) if (app.hot_face) |i| if (app.shownMesh()) |g| if (i >= g.face_count or g.faces[i].kind != k.c.CZ_PLANE) {
            app.hot_face = null;
        };
        if (seeing and !knob and app.hot_face == null and app.hot_datum == null and (app.mode == .plane or app.aiming() or app.mode == .model and (app.asks or app.click and in.double))) app.hot_near = app.nearUnder(app.mode != .model);
        if (app.click and free) app.clicked();
    }
    fn nearUnder(app: *App, flat: bool) ?usize {
        const g = app.around_mesh orelse return null;
        if (!app.still) return null;
        const h = pick_.face(app.finely(g), app.cam, app.ui.in.x, app.ui.in.y, null) orelse return null;
        return if (flat and g.faces[h.i].kind != k.c.CZ_PLANE) null else h.i;
    }
    pub fn nearItem(app: *App) ?u32 {
        const o = app.around.owner(.{ .i = app.hot_near orelse return null }) orelse return null;
        return app.project.state.items[o.item].id;
    }
    pub fn centerBeside(app: *App, f: m.Frame, raw: V2, within: f64) ?struct { p: V2, edge: usize } {
        const g = app.around_mesh orelse return null;
        var d = within;
        var best: ?usize = null;
        for (g.edges[0..g.edge_count], 0..) |e, i| if (e.kind == k.c.CZ_CIRCLE and @abs(m.dot(e.axis, f.n)) > 0.99999) {
            const l = m.dist2(f.of(e.center), raw);
            if (l < d) {
                d = l;
                best = i;
            }
        };
        const i = best orelse return null;
        return .{ .p = f.of(g.edges[i].center), .edge = i };
    }
    fn boxArea(app: *const App) pick_.Area {
        const a: V2 = .{ app.down[0], app.down[1] };
        const b: V2 = .{ app.ui.in.x, app.ui.in.y };
        return .{ .lo = @min(a, b), .hi = @max(a, b), .touch = b[0] < a[0] };
    }
    fn boxed(app: *App, add: bool) void {
        const r = app.boxArea();
        app.nav = .none;
        switch (app.mode) {
            .sketch => |*q| return q.boxed(app, r, add),
            .tool => |*q| return q.box(app, r),
            .model, .assembly => {},
            else => return,
        }
        const g = app.shownMesh() orelse return;
        const faces = app.a.alloc(bool, g.face_count) catch return;
        defer app.a.free(faces);
        const edges = app.a.alloc(bool, g.edge_count) catch return;
        defer app.a.free(edges);
        pick_.boxed(g, app.cam, r, faces, edges);
        if (app.mode == .assembly) {
            if (!add) app.items.clear();
            app.items.group = null;
            const first = app.scene.first.items;
            for (first, 0..) |f, n| {
                const own = faces[f.face..if (n + 1 < first.len) first[n + 1].face else faces.len];
                const id = app.project.state.items[f.item].id;
                const in = if (r.touch) std.mem.indexOfScalar(bool, own, true) != null else std.mem.indexOfScalar(bool, own, false) == null;
                if (in and !app.items.has(id)) app.items.ids.append(app.a, id) catch {};
            }
            return app.say("{d} parts chosen", .{app.items.ids.items.len}, false);
        }
        app.feature = null;
        app.picks.clearRetainingCapacity();
        app.bodies = false;
        if (!add) {
            app.faces.clearRetainingCapacity();
            app.edges.clearRetainingCapacity();
        }
        const whole_face = std.mem.indexOfScalar(bool, faces, true) != null;
        const l = if (whole_face) &app.faces else &app.edges;
        for (if (whole_face) faces else edges, 0..) |on, i| if (on and std.mem.indexOfScalar(usize, l.items, i) == null) l.append(app.a, i) catch {};
        app.say("{d} {s} chosen", .{ l.items.len, if (whole_face) "faces" else "edges" }, false);
    }
    fn setPivot(app: *App) void {
        const lo, const hi = app.bounds();
        const middle_ = m.scale(lo + hi, 0.5);
        const reach = m.len(hi - lo) / 2;
        const origin = app.here().inverse().at(.{ 0, 0, 0 });
        const center = if (m.len(origin - middle_) <= reach) origin else middle_;
        if (app.turned) |c| if (std.meta.eql(c, app.cam) and m.len(center - app.turned_of) < 1e-9) return;
        app.turned = app.cam;
        app.turned_of = center;
        const w = app.wide();
        const h = app.high();
        const p = app.cam.project(center);
        const small = reach * app.cam.scale < @max(w, h);
        const in = &app.ui.in;
        app.pivot = if (small and p[0] >= 0 and p[0] < w and p[1] >= 0 and p[1] < h) center else if (app.hitUnder(@intFromFloat(in.x), @intFromFloat(in.y))) |q| app.cam.unproject(.{ in.x, in.y, q.z }) else app.cam.unproject(.{ app.cam.cx, app.cam.cy, app.cam.project(middle_)[2] });
    }
    fn panBy(app: *App, dx: f32, dy: f32) void {
        app.cam.target += m.scale(app.cam.up(), dy / app.cam.scale) - m.scale(app.cam.right(), dx / app.cam.scale);
    }
    fn turnBy(app: *App, dx: f32, dy: f32) void {
        const was = app.cam.project(app.pivot);
        const far = std.math.hypot(dx, dy);
        if (far == 0) return;
        app.cam = app.cam.rotated(m.scale(app.cam.up(), -dx) - m.scale(app.cam.right(), dy), far * 0.008 / app.ui.s);
        app.cam.target += app.pivot - app.cam.unproject(was);
        app.turned = app.cam;
    }
    fn zoomAt(app: *App, x: f64, y: f64, steps: f64) void {
        const at = app.cam.unproject(.{ x, y, 0 });
        app.cam.scale = std.math.clamp(app.cam.scale * std.math.pow(f64, 1.18, steps), 0.002, 20000);
        app.cam.target += at - app.cam.unproject(.{ x, y, 0 });
    }
    fn sketchPoint(app: *App, i: usize) ?V2 {
        const f = app.doc.features[i];
        return if (app.sketchShown(i)) app.cam.onPlane(app.ui.in.x, app.ui.in.y, f.frame) else null;
    }
    pub fn lineUnder(app: *App) ?struct { feature: usize, at: V2 } {
        const near = 7 * app.ui.s / app.cam.scale;
        for (app.doc.features, 0..) |f, i| if (app.sketchPoint(i)) |p| for (f.kind.sketch.entities) |e| if (e.straight(p)) |l| {
            if (m.toSegment(p, l[0], l[1]) < near) return .{ .feature = i, .at = m.scale2(l[0] + l[1], 0.5) };
        };
        return null;
    }
    pub fn straightAt(app: *App, i: usize, at: V2) ?[2]V3 {
        const f = app.doc.features[i];
        for (f.kind.sketch.entities) |e| if (e.straight(at)) |l| if (m.toSegment(at, l[0], l[1]) < 1e-6) return .{ f.frame.at(l[0]), f.frame.at(l[1]) };
        return null;
    }
    pub fn curveUnder(app: *App) ?usize {
        const near = 7 * app.ui.s / app.cam.scale;
        for (app.doc.features, 0..) |f, i| if (app.sketchPoint(i)) |p| for (f.kind.sketch.entities) |e| if (e.distance(p) < near) return i;
        return null;
    }
    pub fn size(app: *const App) f64 {
        const g = app.shownMesh() orelse return 100;
        return @max(1, m.len(@as(V3, g.hi) - @as(V3, g.lo)));
    }
    pub fn middle(app: *const App) V3 {
        const g = app.shownMesh() orelse return .{ 0, 0, 0 };
        return m.scale(@as(V3, g.lo) + @as(V3, g.hi), 0.5);
    }
    pub fn middleOn(app: *const App, f: m.Frame) V3 {
        const p = app.middle();
        return p - m.scale(f.n, f.height(p));
    }
    fn datumHalf(app: *const App) f64 {
        return app.size() * 0.34;
    }
    pub fn datumUnder(app: *App, wall: ?f64, end: usize) ?usize {
        if (app.whole) return null;
        var near = wall orelse std.math.inf(f64);
        var best: ?usize = null;
        for (app.doc.features[0..end], 0..) |f, i| if (app.datumShown(i)) {
            const p = app.cam.onPlane(app.ui.in.x, app.ui.in.y, f.frame) orelse continue;
            const c = f.frame.of(app.middleOn(f.frame));
            if (@reduce(.Max, @abs(p - c)) > app.datumHalf()) continue;
            const z = app.cam.project(f.frame.at(p))[2];
            if (z >= near) continue;
            near = z;
            best = i;
        };
        return best;
    }
    pub fn regionUnder(app: *App, x: i32, y: i32) ?Region {
        if (app.mode != .model and app.mode != .extrude and app.mode != .tool) return null;
        var best: ?Region = null;
        var near: f64 = (app.depthUnder(x, y) orelse std.math.inf(f64)) + 3;
        for (app.doc.features, 0..) |f, i| if (app.sketchShown(i)) {
            const r = f.regions orelse continue;
            const p = app.cam.onPlane(app.ui.in.x, app.ui.in.y, f.frame) orelse continue;
            const z = app.cam.project(f.frame.at(p))[2];
            if (z >= near) continue;
            const n = r.regionAt(f.frame, p) orelse continue;
            near = z;
            best = .{ .feature = i, .face = n, .at = p };
        };
        return best;
    }
    fn aiming(app: *const App) bool {
        return app.mode == .extrude and app.mode.extrude.aim and (app.mode.extrude.x.face != null or app.mode.extrude.picks.items.len > 0);
    }
    fn aimAt(app: *App, face: usize) void {
        const e = &app.mode.extrude;
        const x = app.ui.in.x;
        const y = app.ui.in.y;
        const z = app.depthUnder(@intFromFloat(x), @intFromFloat(y)) orelse return;
        const p = app.cam.unproject(.{ x, y, z });
        e.x.to = .{ .face = doc.refOf(app.shownMesh().?, face), .point = p };
        app.aimed(p);
    }
    fn aimed(app: *App, p: V3) void {
        const e = &app.mode.extrude;
        e.stale = true;
        if (app.handle()) |h| if (e.auto) {
            e.x.op = if (m.dot(p - h.base, h.n) < 0) .cut else .join;
        };
    }
    pub fn toggle(app: *App, picks: *Picks, r: Region, tool: bool) void {
        const f = app.doc.features[r.feature];
        for (picks.items, 0..) |p, i| if (f.regions.?.regionAt(f.frame, p) == r.face) {
            if (tool and picks.items.len == 1) if (f.regions.?.mesh()) |g| {
                if (g.face_count == 1) return;
            } else |_| {};
            _ = picks.orderedRemove(i);
            return;
        };
        picks.append(app.a, r.at) catch {};
    }
    pub fn clicked(app: *App) void {
        switch (app.mode) {
            .plane => if (app.hot_datum) |i| app.sketchOnDatum(i) else if (app.hot_face) |i| app.sketchOnFace(i) else if (app.hot_near) |i| {
                const q = app.around_mesh.?.faces[i];
                const f = m.Frame.on(q.point, q.normal);
                app.sketchOn(doc.Plane.of(f, null), f);
            },
            .model => {
                if (app.ui.in.double) if (app.nearItem()) |id| return app.openPart(id);
                app.feature = app.hot_datum;
                const add = app.ui.in.ctrl or app.ui.in.shift;
                if (app.hot_region) |r| {
                    app.faces.clearRetainingCapacity();
                    app.edges.clearRetainingCapacity();
                    const id = app.doc.features[r.feature].id;
                    if (id != app.picked) app.picks.clearRetainingCapacity();
                    app.picked = id;
                    app.toggle(&app.picks, r, false);
                    return;
                }
                app.picks.clearRetainingCapacity();
                if (!add) app.bodies = false;
                choose(app.a, &app.faces, app.hot_face, add);
                choose(app.a, &app.edges, app.hot_edge, add);
                if (app.ui.in.double) if (app.hot_face) |i| {
                    const id: u32 = @intCast(app.shownMesh().?.faces[i].name >> 16);
                    if (app.doc.find(id)) |n| if (app.doc.features[n].kind != .import) app.edit(n);
                };
            },
            .extrude => |*e| {
                if (app.aiming()) {
                    if (app.hot_face) |i| return app.aimAt(i);
                    const near = app.hot_near orelse return;
                    const f = app.around_mesh.?.faces[near];
                    e.x.to = .{ .point = f.center, .n = f.normal };
                    return app.aimed(f.center);
                }
                app.ui.want = 100;
                if (app.hot_region) |r| {
                    const id = app.doc.features[r.feature].id;
                    if (e.x.sketch != id) e.picks.clearRetainingCapacity();
                    e.x.sketch = id;
                    e.x.face = null;
                    app.toggle(&e.picks, r, true);
                    e.stale = true;
                } else if (app.hot_face) |i| {
                    e.picks.clearRetainingCapacity();
                    e.x.sketch = null;
                    e.x.face = doc.refOf(app.shownMesh().?, i);
                    e.stale = true;
                }
            },
            .hole => |*h| if (app.hot_face) |i| {
                app.holeOn(app.shownMesh().?, i);
                const p = app.holeSpot() orelse return;
                h.points.append(app.a, p) catch return;
                h.chosen = h.points.items.len - 1;
                h.stale = true;
            },
            else => {},
        }
    }
    fn choose(a: std.mem.Allocator, l: *std.ArrayListUnmanaged(usize), hot: ?usize, add: bool) void {
        const i = hot orelse return if (!add) l.clearRetainingCapacity();
        const at = std.mem.indexOfScalar(usize, l.items, i);
        const only = l.items.len == 1;
        if (!add) l.clearRetainingCapacity();
        if (at) |n| if (add) {
            _ = l.orderedRemove(n);
            return;
        } else if (only) return;
        l.append(a, i) catch {};
    }

    fn holeSpot(app: *App) ?V2 {
        const h = &app.mode.hole;
        const f = h.frame orelse return null;
        const raw = app.cam.onPlane(app.ui.in.x, app.ui.in.y, f) orelse return null;
        if (app.ui.in.shift) return raw;
        const near = 10 * app.ui.s / app.cam.scale;
        var d: f64 = near;
        var best: ?V2 = null;
        if (app.shownMesh()) |g| for (g.edges[0..g.edge_count]) |e| if (e.kind == k.c.CZ_CIRCLE and @abs(f.height(e.center)) < 1e-3) {
            const c = f.of(e.center);
            if (m.dist2(c, raw) < d) {
                d = m.dist2(c, raw);
                best = c;
            }
        };
        if (app.centerBeside(f, raw, d)) |c| best = c.p;
        if (best) |b| return b;
        const g = nice(9 * app.ui.s / app.cam.scale);
        var p: V2 = .{ @round(raw[0] / g) * g, @round(raw[1] / g) * g };
        for (h.points.items, 0..) |q, i| if (!h.dragging or i != h.chosen) for (0..2) |n| {
            if (@abs(q[n] - raw[n]) < near) p[n] = q[n];
        };
        return p;
    }
    fn dragSpot(app: *App, press: bool) bool {
        const h = &app.mode.hole;
        const f = h.frame orelse return false;
        const in = &app.ui.in;
        if (press) for (h.points.items, 0..) |q, i| {
            const p = app.cam.project(f.at(q));
            if (@max(@abs(p[0] - in.x), @abs(p[1] - in.y)) < 9 * app.ui.s) {
                h.chosen = i;
                h.dragging = true;
            }
        };
        const was = h.dragging;
        if (was and app.moved) if (app.holeSpot()) |p| {
            h.stale = h.stale or !std.meta.eql(h.points.items[h.chosen], @as([2]f64, p));
            h.points.items[h.chosen] = p;
        };
        if (!in.left) h.dragging = false;
        return was;
    }

    const Handle = struct { base: V3, n: V3 };
    fn handle(app: *App) ?Handle {
        const e = &app.mode.extrude;
        if (e.x.sketch) |id| {
            const f = app.doc.features[app.doc.find(id) orelse return null];
            if (e.picks.items.len == 0) return null;
            const r = f.regions orelse return null;
            const n = r.regionAt(f.frame, e.picks.items[0]) orelse return null;
            const g = r.mesh() catch return null;
            return .{ .base = g.faces[n].center, .n = f.frame.n };
        }
        const g = app.shownMesh() orelse return null;
        const i = doc.faceOf(g, e.x.face orelse return null) orelse return null;
        return .{ .base = g.faces[i].center, .n = g.faces[i].normal };
    }
    fn tip(app: *App, h: Handle) [2]V3 {
        const e = &app.mode.extrude;
        const out = 34 * app.ui.s / app.cam.scale;
        const d = e.x.distance;
        const end = h.base + m.scale(h.n, d);
        return .{ app.cam.project(end), app.cam.project(end + m.scale(h.n, if (d < 0) -out else out)) };
    }
    fn dragKnob(app: *App, press: bool) bool {
        const e = &app.mode.extrude;
        if (e.aim) return false;
        const in = &app.ui.in;
        const h = app.handle() orelse return false;
        const p = app.tip(h)[1];
        if (press and @max(@abs(p[0] - in.x), @abs(p[1] - in.y)) < 13 * app.ui.s) {
            e.knob = true;
            e.from = e.x.distance;
        }
        const was = e.knob;
        if (was and app.moved) {
            const o = app.cam.project(h.base);
            const q = app.cam.project(h.base + h.n) - o;
            const way: V2 = if (@abs(q[0]) + @abs(q[1]) < 0.15 * app.cam.scale) .{ 0, -app.cam.scale } else .{ q[0], q[1] };
            const by: V2 = .{ in.x - app.down[0], in.y - app.down[1] };
            const g = nice(4 * app.ui.s / app.cam.scale);
            const d = @round((e.from + @reduce(.Add, by * way) / @reduce(.Add, way * way)) / g) * g;
            if (d != e.x.distance) app.setDistance(d);
        }
        if (!in.left) e.knob = false;
        return was;
    }
    fn setDistance(app: *App, d: f64) void {
        const e = &app.mode.extrude;
        e.x.distance = d;
        e.stale = true;
        if (e.auto) e.x.op = if (d < 0 and app.shownSolid() != null) .cut else .join;
    }

    fn refreshPreview(app: *App) void {
        if (app.mode != .tool) if (app.peek) |w| {
            if (!w.stopping) w.stop();
            if (!w.finished()) return;
            app.forgetPeek();
        };
        switch (app.mode) {
            .tool => |*q| q.refresh(app),
            .extrude => |*e| if (e.stale) {
                e.stale = false;
                app.seen = null;
                e.problem.n = 0;
                if (e.preview) |p| p.drop();
                e.preview = null;
                if (e.x.face == null and e.picks.items.len == 0 or e.aim and e.x.to == null) return;
                var x = e.x;
                x.picks = e.picks.items;
                e.preview = app.doc.toolOf(x, e.index orelse app.doc.features.len, 0xFFFF) catch |err| blk: {
                    e.problem.set(if (err == error.Kernel) k.problem() else "This can't be extruded that way");
                    break :blk null;
                };
            },
            .hole => |*h| if (h.stale) {
                h.stale = false;
                app.seen = null;
                h.problem = "";
                if (h.preview) |p| p.drop();
                h.preview = null;
                const s = app.shownSolid() orelse return;
                if (h.points.items.len == 0) return;
                h.preview = app.doc.drillsOf(holeNow(h), h.frame.?, s, 0xFFFF) catch null;
                if (h.preview == null) h.problem = "These sizes make no hole";
            },
            else => {},
        }
    }

    fn drawView(app: *App) !void {
        const s = app.ui.s;
        const grid = app.gridFrame();
        const dark = settings.dark(app.prefs.backdrop);
        const tool: ?*k.Shape = switch (app.mode) {
            .extrude => |e| e.preview,
            .hole => |h| h.preview,
            else => null,
        };
        const g = app.shownMesh();
        app.markFaces(g) catch app.marks.clearRetainingCapacity();
        const coat: ?render.Coat = if (app.whole) null else if (app.project.part(app.partId()).material) |x| .{ .color = x.color, .look = x.look } else null;
        const newest: u32 = if (app.mode == .tool) (if (app.mode.tool.draft) |d| d.features[d.index].id else 0) else 0;
        const now: Seen = .{ .cam = app.cam, .mesh = g, .tool = if (tool) |t| t.mesh() catch null else null, .marks = std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(app.marks.items)), .version = if (app.whole) app.scene.version else 0, .around = if (app.whole) null else app.around_mesh, .near = app.around.version, .fine = app.fine.version, .fresh = newest, .coat = coat, .cut = app.cutting(), .grid = grid, .look = app.prefs, .w = app.w, .h = app.h, .pose = if (g) |o| app.posing(o) else null };
        if (app.seen == null or !std.meta.eql(app.seen.?, now)) {
            const same = if (app.seen) |q| std.meta.eql(q.cam, now.cam) and q.around == now.around and q.near == now.near and q.fine == now.fine and std.meta.eql(q.cut, now.cut) and std.meta.eql(q.look, now.look) and q.w == now.w and q.h == now.h else false;
            app.seen = now;
            app.view.restart(!same);
            app.lines.clearRetainingCapacity();
            if (grid) |f| if (app.gridOn(f)) |q| try app.drawGrid(q, dark);
        }
        const scene: render.Scene = .{
            .cam = now.cam,
            .mesh = if (g) |o| app.finely(o) else null,
            .around = if (now.around) |o| app.finely(o) else null,
            .tool = now.tool,
            .tool_color = if (app.mode == .hole or app.mode == .extrude and app.mode.extrude.x.op == .cut) theme.red else theme.accent,
            .marks = app.marks.items,
            .fresh = now.fresh,
            .coat = now.coat,
            .cut = now.cut,
            .lines = app.lines.items,
            .edge_half = 0.62 * s,
            .top = app.prefs.backdrop,
            .bottom = app.prefs.bottom(),
            .body = 0xCDD1D7,
            .hot_color = 0x8CC4FF,
            .chosen_color = 0x5FA8F0,
            .goal_color = 0x4CC98C,
            .edge_color = 0x20252C,
            .wire = app.prefs.wire,
            .around_wire = app.prefs.around_wire,
            .wire_color = if (dark) 0xD5DBE3 else 0x20252C,
        };
        try app.view.draw(&scene);
        @memcpy(app.px, app.view.pixels);
    }
    fn hitUnder(app: *App, x: i32, y: i32) ?pick_.Hit {
        const at = [2]i32{ x, y };
        if (app.probe) |p| if (std.meta.eql(p.at, at)) return p.hit;
        const g = app.finely(app.shownMesh() orelse return null);
        const hit = pick_.face(g, app.cam, @floatFromInt(x), @floatFromInt(y), app.cutting());
        app.probe = .{ .at = at, .hit = hit };
        return hit;
    }
    pub fn faceUnder(app: *App, x: i32, y: i32) ?usize {
        if (!app.prefs.wire) return app.view.faceAt(x, y);
        return if (app.hitUnder(x, y)) |h| h.i else null;
    }
    fn depthUnder(app: *App, x: i32, y: i32) ?f64 {
        if (!app.prefs.wire) return app.view.depthAt(x, y);
        return if (app.hitUnder(x, y)) |h| h.z else null;
    }
    pub fn toggleWire(app: *App) void {
        app.prefs.wire = !app.prefs.wire;
        app.savePrefs();
    }
    fn markFaces(app: *App, mesh: ?*const k.Mesh) !void {
        app.marks.clearRetainingCapacity();
        const g = mesh orelse return;
        try app.marks.appendNTimes(app.a, .none, g.face_count);
        const all = app.marks.items;
        const set = struct {
            fn set(to: []render.Mark, i: ?usize, v: render.Mark) void {
                if (i) |n| if (n < to.len) {
                    to[n] = v;
                };
            }
        }.set;
        switch (app.mode) {
            .assembly, .clash => {
                const pair: ?work.Clash = if (app.mode == .clash and app.clash != null and app.clash.? < app.clashes.items.len) app.clashes.items[app.clash.?] else null;
                const first = app.scene.first.items;
                const over = app.items.pointed;
                for (first, 0..) |f, n| {
                    const id = app.project.state.items[f.item].id;
                    const mark: render.Mark = if (app.mode == .clash) (if (pair) |q| (if (q.a == id) .chosen else if (q.b == id) .goal else .none) else .none) else if (app.items.has(id)) .chosen else if (app.items.hot == id or app.items.isOver(app, over, f.item)) .hot else .none;
                    const end = if (n + 1 < first.len) first[n + 1].face else all.len;
                    @memset(all[f.face..end], mark);
                    if (app.mode == .assembly) if (app.items.face(app)) |q| if (q.item == id and f.face + q.face < end) {
                        all[f.face + q.face] = .hot;
                    };
                }
            },
            .model, .plane => {
                set(all, app.hot_face, .hot);
                if (app.items.pointed) |r| if (r.kind == .body and r.item == app.item and r.n < g.part_count) {
                    const last = if (r.n + 1 < g.part_count) g.parts[r.n + 1].first_face else all.len;
                    @memset(all[g.parts[r.n].first_face..last], .hot);
                };
                for (app.faces.items) |i| {
                    set(all, i, .chosen);
                    if (!app.bodies or i >= all.len) continue;
                    const p = k.partOf(g, i);
                    @memset(all[g.parts[p].first_face..if (p + 1 < g.part_count) g.parts[p + 1].first_face else all.len], .chosen);
                }
            },
            .extrude => |e| {
                set(all, app.hot_face, .hot);
                if (e.x.face) |f| set(all, doc.faceOf(g, f), .chosen);
                if (e.x.to) |to| if (to.face) |f| set(all, doc.nearest(g, f, false), .goal);
            },
            .hole => set(all, app.hot_face, .hot),
            .tool => |*q| if (q.posed() != null) for (0..g.part_count) |i| if (q.holds(g, i)) {
                @memset(all[g.parts[i].first_face..if (i + 1 < g.part_count) g.parts[i + 1].first_face else all.len], .chosen);
            },
            else => {},
        }
    }
    fn gridFrame(app: *const App) ?m.Frame {
        if (app.mode == .sketch) return if (app.prefs.sketch_grid) app.mode.sketch.frame else null;
        if (!app.prefs.grid) return null;
        const back = app.cam.way.turn(app.cam.back());
        const f: m.Frame = if (@abs(back[0]) > 0.9999) .{ .x = .{ 0, 1, 0 }, .n = .{ 1, 0, 0 } } else if (@abs(back[1]) > 0.9999) .{ .n = .{ 0, -1, 0 } } else .{};
        return app.here().inverse().frame(f);
    }
    fn gridOn(app: *const App, f: m.Frame) ?Grid {
        const step = nice(16 * app.ui.s / app.cam.scale);
        const center = app.cam.onPlane(app.wide() / 2, app.high() / 2, f) orelse return null;
        const slope = @abs(m.dot(app.cam.back(), f.n));
        return .{
            .f = f,
            .step = step,
            .at = .{ @intFromFloat(@round(center[0] / step)), @intFromFloat(@round(center[1] / step)) },
            .n = @min(120, @as(i64, @intFromFloat((app.wide() + app.high()) / app.cam.scale / step / 1.4)) + 2),
            .fade = @floatCast(std.math.clamp((slope - 0.03) / 0.15, 0, 1)),
        };
    }
    fn drawGrid(app: *App, g: Grid, dark: bool) !void {
        const s = app.ui.s;
        const reach = @as(f64, @floatFromInt(g.n)) * g.step;
        const sketching = app.mode == .sketch;
        for (0..2) |axis| {
            const along = if (sketching) @as(V3, if (axis == 1) .{ 1, 0, 0 } else .{ 0, 1, 0 }) else app.cam.way.turn(if (axis == 1) g.f.x else g.f.y());
            const own: u32 = if (@abs(along[0]) > 0.9) 0xD0443C else if (@abs(along[1]) > 0.9) 0x3C9A50 else 0x3A78D0;
            var i = -g.n;
            while (i <= g.n) : (i += 1) {
                const line = g.at[axis] + i;
                var p: V2 = undefined;
                var q: V2 = undefined;
                p[axis] = @as(f64, @floatFromInt(line)) * g.step;
                q[axis] = p[axis];
                p[1 - axis] = @as(f64, @floatFromInt(g.at[1 - axis])) * g.step - reach;
                q[1 - axis] = p[1 - axis] + 2 * reach;
                const main = line == 0;
                const alpha: f32 = if (main) 0.9 else if (@mod(line, 5) == 0) 0.34 else 0.15;
                try app.lines.append(app.a, .{
                    .a = g.f.at(p),
                    .b = g.f.at(q),
                    .color = if (main) own else if (!dark) 0x5B6675 else if (sketching) 0x8391A2 else 0xA9B4C2,
                    .half = if (main) 0.8 * s else 0.4 * s,
                    .alpha = alpha * g.fade,
                    .bias = if (sketching) 2.5 else -1.5,
                });
            }
        }
    }
    fn drawNumbers(app: *App, g: Grid) void {
        if (g.fade < 0.5) return;
        const s = app.ui.s;
        const area: [4]f64 = .{ 8 * s, app.barHeight() + 6 * s, app.wide() - 8 * s, app.high() - app.lineHeight() - 44 * s };
        for (0..2) |axis| {
            var pinned = false;
            while (true) : (pinned = true) {
                var any = false;
                var i = @divFloor(g.at[axis] - g.n, 5) * 5;
                while (i <= g.at[axis] + g.n) : (i += 5) {
                    if (i == 0 and axis == 1 and !pinned) continue;
                    const v = @as(f64, @floatFromInt(i)) * g.step;
                    var p: V2 = .{ 0, 0 };
                    p[axis] = v;
                    const z = app.cam.project(g.f.at(p));
                    var at: V2 = .{ z[0], z[1] };
                    if (pinned) {
                        p[1 - axis] = 1;
                        const q = app.cam.project(g.f.at(p));
                        at = entry(area, at, .{ q[0] - z[0], q[1] - z[1] }) orelse continue;
                    } else if (at[0] < area[0] or at[0] > area[2] or at[1] < area[1] or at[1] > area[3]) continue;
                    any = true;
                    app.drawNumber(at, g.f, v);
                }
                if (any or pinned) break;
            }
        }
    }
    fn drawNumber(app: *App, at: V2, f: m.Frame, v: f64) void {
        const c = &app.ui.c;
        const s = app.ui.s;
        var b: [40]u8 = undefined;
        const t = m.show(&b, v);
        const w = c.width(12 * s, t);
        const x = std.math.clamp(@as(f32, @floatCast(at[0])) + 4 * s, 4 * s, app.wide() - w - 4 * s);
        const y = @as(f32, @floatCast(at[1])) + 3 * s;
        const p = app.cam.onPlane(at[0], at[1], f) orelse return;
        const deep = app.cam.project(f.at(p))[2];
        for ([_]f32{ x, x + w }) |q| for ([_]f32{ y, y + 12 * s }) |r|
            if (app.depthUnder(@intFromFloat(q), @intFromFloat(r))) |d| if (app.mode != .sketch and d < deep + 2) return;
        const under = app.px[@as(usize, @intFromFloat(y + 6 * s)) * app.w + @as(usize, @intFromFloat(x + w / 2))];
        c.text(x, y, 12 * s, t, if (settings.dark(under)) 0xB4BECB else 0x4A5461);
    }
    fn faint(app: *const App) u32 {
        return if (settings.dark(app.prefs.backdrop)) 0xB4BECB else 0x4A5461;
    }

    fn drawOverlay(app: *App) void {
        const u = &app.ui;
        const s = u.s;
        if (app.prefs.numbers) if (app.gridFrame()) |f| if (app.gridOn(f)) |g| app.drawNumbers(g);
        for (app.doc.features, 0..) |f, i| if (app.sketchShown(i)) {
            const lit = app.mode == .model and (app.feature == i or app.items.points(app, .sketch, f.id));
            const picks = if (app.mode == .tool) (if (app.mode.tool.sketchOf() == f.id) app.mode.tool.picks.items else &.{}) else if (app.mode == .extrude) (if (app.mode.extrude.x.sketch == f.id) app.mode.extrude.picks.items else &.{}) else if (app.picked == f.id) app.picks.items else &.{};
            if (f.regions) |r| app.drawRegions(r, f.frame, theme.accent, 0.14, if (app.hot_region) |h| (if (h.feature == i) h.face else null) else if (app.mode == .tool) (switch (app.mode.tool.hot) {
                .region => |h| if (h.feature == i) h.face else null,
                else => null,
            }) else null, picks);
            for (f.kind.sketch.entities, 0..) |e, n| app.drawEntity(f.frame, e, if (lit) theme.orange else if (f.kind.sketch.guide(n)) 0xC98A1E else 0x1E6FD0, if (lit) 1.6 * s else 0.8 * s);
        };
        if (!app.whole) if (app.items.marked(app)) |x| if (app.doc.find(x.id)) |i| {
            const f = app.doc.features[i];
            if (f.kind == .sketch and !f.off and f.problem.len == 0 and x.e < f.kind.sketch.entities.len) app.drawEntity(f.frame, f.kind.sketch.entities[x.e], theme.accent, 2.4 * s);
        };
        if (!app.whole and (app.mode == .model or app.mode == .plane or app.mode == .tool)) for (app.doc.features, 0..) |f, i| if (app.datumShown(i)) {
            const on = app.feature == i or app.hot_datum == i or app.items.points(app, .datum, f.id);
            app.drawDatum(f.frame, if (on) theme.accent else 0xE0A030, if (on) 0.3 else 0.12);
        };
        if (app.mode != .model) if (app.hot_near) |i| app.shadeFace(app.around_mesh.?, i, theme.accent, 0.35);
        if (app.drag == .box) {
            const r = app.boxArea();
            const color: u32 = if (r.touch) theme.green else theme.accent;
            const lo = [2]f32{ @floatCast(r.lo[0]), @floatCast(r.lo[1]) };
            const hi = [2]f32{ @floatCast(r.hi[0]), @floatCast(r.hi[1]) };
            u.c.round(.{ .x = lo[0], .y = lo[1], .w = hi[0] - lo[0], .h = hi[1] - lo[1] }, 0, color, 0.15);
            for ([_][4]f32{ .{ lo[0], lo[1], hi[0], lo[1] }, .{ hi[0], lo[1], hi[0], hi[1] }, .{ hi[0], hi[1], lo[0], hi[1] }, .{ lo[0], hi[1], lo[0], lo[1] } }) |l| u.c.line(l[0], l[1], l[2], l[3], 0.8 * s, color, 1);
        }
        switch (app.mode) {
            .model => if (app.shownMesh()) |g| {
                if (app.items.pointed) |r| if (r.kind == .body and r.item == app.item and r.n < g.part_count) app.drawBody(g, r.n, theme.accent);
                for (app.edges.items) |i| if (i < g.edge_count) app.drawEdge(g, i, theme.orange, 1.8 * s, 1);
                if (app.hot_edge) |i| if (i < g.edge_count) app.drawEdge(g, i, theme.accent, 2.2 * s, 1);
                if (app.bodyBox()) |b| app.body.draw(app, m.scale(b[0] + b[1], 0.5), m.scale(b[1] - b[0], 0.5));
            },
            .tool => |*q| q.draw(app),
            .assembly => app.items.draw(app),
            .measure => |*q| q.draw(app),
            .snap => |*q| q.draw(app),
            .section => app.section.?.draw(app),
            .sketch => |*q| q.draw(app),
            .extrude => |*e| if (e.aim) {
                if (e.x.to) |to| {
                    if (to.n) |n| app.drawPatch(to.point, n, theme.green);
                    app.drawDot(to.point, 4 * s, theme.green);
                }
            } else if (app.handle()) |h| {
                const t = app.tip(h);
                const o = app.cam.project(h.base);
                const color: u32 = if (e.x.op == .cut) theme.red else theme.accent;
                u.c.line(@floatCast(o[0]), @floatCast(o[1]), @floatCast(t[1][0]), @floatCast(t[1][1]), 1.3 * s, color, 1);
                u.c.dot(@floatCast(t[1][0]), @floatCast(t[1][1]), 10 * s, 0xFFFFFF);
                u.c.dot(@floatCast(t[1][0]), @floatCast(t[1][1]), 7.5 * s, color);
                var b: [40]u8 = undefined;
                if (!e.x.through) app.label(@floatCast(t[1][0] + 16 * s), @floatCast(t[1][1] - 12 * s), m.show(&b, e.x.distance));
            },
            .hole => |*h| if (h.frame) |f| {
                for (h.points.items, 0..) |p, i| app.drawDot(f.at(p), 5 * s, if (i == h.chosen) theme.orange else theme.red);
                if (app.hot_face != null and !h.dragging) if (app.holeSpot()) |p| {
                    const g = app.shownMesh().?;
                    if (@abs(f.height(g.faces[app.hot_face.?].point)) < 1e-6) {
                        app.drawEntity(f, .{ .circle = .{ .c = p, .r = h.h.diameter / 2 } }, theme.red, 0.9 * s);
                        app.drawDot(f.at(p), 2.5 * s, theme.red);
                    }
                };
            },
            else => {},
        }
    }
    fn veil(app: *App, q: [3]V3, color: u32, alpha: f32) void {
        const a = q[1] - q[0];
        const b = q[2] - q[0];
        const area = a[0] * b[1] - a[1] * b[0];
        if (@abs(area) < 1e-9) return;
        const gx = (a[2] * b[1] - b[2] * a[1]) / area;
        const gy = (b[2] * a[0] - a[2] * b[0]) / area;
        var rows = render.Spans.flat(.{ .{ q[0][0], q[0][1] }, .{ q[1][0], q[1][1] }, .{ q[2][0], q[2][1] } }, 0, app.h, app.w) orelse return;
        while (rows.next()) |r| for (r.x0..r.x1) |x| {
            const z = q[0][2] + gx * (@as(f64, @floatFromInt(x)) + 0.5 - q[0][0]) + gy * (@as(f64, @floatFromInt(r.y)) + 0.5 - q[0][1]);
            if (!app.view.front(@intCast(x), @intCast(r.y), z)) continue;
            const o = &app.px[r.y * app.w + x];
            o.* = render.mix(o.*, color, alpha);
        };
    }
    fn shade(app: *App, g: *const k.Mesh, part: usize, face: ?usize, color: u32, alpha: f32) void {
        const own = app.partShown(g, part);
        const p = &own;
        for (0..p.triangles) |i| {
            if (face) |f| if (p.first_face + p.owners[i] != f) continue;
            var q: [3]V3 = undefined;
            for (&q, 0..) |*o, n| o.* = app.cam.project(k.pointOf(p, p.indices[i * 3 + n]));
            if (p.closed != 0 and (q[1][0] - q[0][0]) * (q[2][1] - q[0][1]) - (q[1][1] - q[0][1]) * (q[2][0] - q[0][0]) > 0) continue;
            app.veil(q, color, alpha);
        }
    }
    pub fn shadeFace(app: *App, g: *const k.Mesh, i: usize, color: u32, alpha: f32) void {
        if (i < g.face_count) app.shade(g, k.partOf(g, i), i, color, alpha);
    }
    pub fn drawBody(app: *App, g: *const k.Mesh, part: usize, color: u32) void {
        app.shade(g, part, null, color, 0.3);
    }
    pub fn drawEdge(app: *App, g: *const k.Mesh, i: usize, color: u32, half: f32, alpha: f32) void {
        const e = k.Path.of(app.partShown(g, @intCast(g.edges[i].part)), g.edges[i], i);
        var a = app.cam.project(e.at(0));
        for (1..@max(1, e.count)) |j| {
            const b = app.cam.project(e.at(j));
            defer a = b;
            const n: usize = @intFromFloat(std.math.clamp(@ceil(std.math.hypot(b[0] - a[0], b[1] - a[1]) / 12), 1, 400));
            for (0..n) |c| {
                const p = a + m.scale(b - a, @as(f64, @floatFromInt(c)) / @as(f64, @floatFromInt(n)));
                const q = a + m.scale(b - a, @as(f64, @floatFromInt(c + 1)) / @as(f64, @floatFromInt(n)));
                const z = m.scale(p + q, 0.5);
                const x = std.math.clamp(z[0], -10, 1e6);
                const y = std.math.clamp(z[1], -10, 1e6);
                const seen = app.view.front(@intFromFloat(x), @intFromFloat(y), z[2]);
                app.ui.c.line(@floatCast(p[0]), @floatCast(p[1]), @floatCast(q[0]), @floatCast(q[1]), half, color, if (seen) alpha else alpha * 0.25);
            }
        }
    }
    fn drawPatch(app: *App, p: V3, n: V3, color: u32) void {
        const f = m.Frame.on(p, n);
        app.drawSquare(f, f.of(p), 40 * app.ui.s / app.cam.scale, color, 0.25);
    }
    pub fn drawDatum(app: *App, f: m.Frame, color: u32, alpha: f32) void {
        app.drawSquare(f, f.of(app.middleOn(f)), app.datumHalf(), color, alpha);
    }
    fn drawSquare(app: *App, f: m.Frame, c: V2, h: f64, color: u32, alpha: f32) void {
        var p: [4]V3 = undefined;
        for (&p, [4]V2{ .{ -h, -h }, .{ h, -h }, .{ h, h }, .{ -h, h } }) |*o, d| o.* = f.at(c + d);
        var q: [4]V3 = undefined;
        for (&q, p) |*o, v| o.* = app.cam.project(v);
        app.veil(.{ q[0], q[1], q[2] }, color, alpha);
        app.veil(.{ q[0], q[2], q[3] }, color, alpha);
        for (0..4) |i| app.stroke(p[i], p[(i + 1) % 4], color, 0.8 * app.ui.s);
    }
    pub fn label(app: *App, x: f32, y: f32, t: []const u8) void {
        const u = &app.ui;
        const w = u.c.width(14 * u.s, t) + 14 * u.s;
        u.c.round(.{ .x = x, .y = y, .w = w, .h = 24 * u.s }, 5 * u.s, theme.bar, 0.92);
        u.c.centered(.{ .x = x, .y = y, .w = w, .h = 24 * u.s }, 14 * u.s, t, theme.text);
    }
    pub fn drawDot(app: *App, p: V3, r: f32, color: u32) void {
        const q = app.cam.project(p);
        app.ui.c.dot(@floatCast(q[0]), @floatCast(q[1]), r + 1 * app.ui.s, 0xFFFFFF);
        app.ui.c.dot(@floatCast(q[0]), @floatCast(q[1]), r, color);
    }
    pub fn stroke(app: *App, p: V3, q: V3, color: u32, half: f32) void {
        const a = app.cam.project(p);
        const b = app.cam.project(q);
        app.ui.c.line(@floatCast(a[0]), @floatCast(a[1]), @floatCast(b[0]), @floatCast(b[1]), half, color, 1);
    }
    pub fn drawEntity(app: *App, f: m.Frame, e: sk.Entity, color: u32, half: f32) void {
        var some = std.heap.stackFallback(8 * @sizeOf(k.Curve), app.a);
        const a = some.get();
        var list: std.ArrayListUnmanaged(k.Curve) = .empty;
        defer list.deinit(a);
        e.curves(&list, a) catch return;
        for (list.items) |c| app.drawCurve(f, c, color, half);
    }
    pub fn drawCurve(app: *App, f: m.Frame, c: k.Curve, color: u32, half: f32) void {
        if (c.kind == k.c.CZ_LINE) return app.stroke(f.at(c.p), f.at(c.q), color, half);
        const arc = sk.arcOf(c) orelse return;
        const n: usize = @intFromFloat(std.math.clamp(@sqrt(arc.r * app.cam.scale) * 8 * @abs(arc.turn) / std.math.tau, 6, 4000));
        var last = f.at(arc.at(0));
        for (1..n + 1) |i| {
            const p = f.at(arc.at(@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(n))));
            app.stroke(last, p, color, half);
            last = p;
        }
    }
    pub fn drawRegions(app: *App, r: *k.Shape, f: m.Frame, color: u32, alpha: f32, hot: ?usize, picks: []const [2]f64) void {
        const g = r.mesh() catch return;
        var chosen: [256]bool = @splat(false);
        for (picks) |p| if (r.regionAt(f, p)) |i| if (i < chosen.len) {
            chosen[i] = true;
        };
        var it = k.triangles(g);
        while (it.next()) |t| {
            var strong = alpha;
            if (hot == t.face) strong += 0.18;
            if (t.face < chosen.len and chosen[t.face]) strong += 0.3;
            var p: [3]V2 = undefined;
            for (&p, t.p) |*q, v| {
                const z = app.cam.project(v);
                q.* = .{ z[0], z[1] };
            }
            app.ui.c.triangle(p, color, strong);
        }
    }

    pub const Panel = struct {
        app: *App,
        x: f32,
        y: f32,
        w: f32,

        pub fn row(p: *Panel, h: f32) Rect {
            const s = p.app.ui.s;
            const r: Rect = .{ .x = p.x, .y = p.y, .w = p.w, .h = h * s };
            p.y += (h + 8) * s;
            return r;
        }
        pub fn halves(p: *Panel, h: f32) [2]Rect {
            const r = p.row(h);
            const gap = 8 * p.app.ui.s;
            const w = (r.w - gap) / 2;
            return .{ .{ .x = r.x, .y = r.y, .w = w, .h = r.h }, .{ .x = r.x + w + gap, .y = r.y, .w = w, .h = r.h } };
        }
        pub fn title(p: *Panel, t: []const u8) void {
            const r = p.row(22);
            p.app.ui.c.bold(r.x, r.y, 17 * p.app.ui.s, t, theme.text);
        }
        pub fn caption(p: *Panel, t: []const u8) void {
            const u = &p.app.ui;
            u.c.textIn(p.row(16), 13 * u.s, t, theme.dim);
        }
        pub fn number(p: *Panel, id: u32, name: []const u8, v: *f64, unit: []const u8) bool {
            const u = &p.app.ui;
            const r = p.row(30);
            u.c.textIn(.{ .x = r.x, .y = r.y, .w = 100 * u.s, .h = r.h }, 15 * u.s, name, theme.text);
            return u.number(id, .{ .x = r.x + 100 * u.s, .y = r.y, .w = r.w - 100 * u.s, .h = r.h }, v, unit);
        }
        pub fn place(p: *Panel, id: u32, at: *m.Place, o: V3) bool {
            var to = at.at(o) - o;
            var w = at.angles();
            var changed = false;
            for (0..3) |i| {
                var v = to[i];
                if (p.number(id + @as(u32, @intCast(i)), ([_][]const u8{ "X", "Y", "Z" })[i], &v, "mm")) {
                    to[i] = v;
                    changed = true;
                }
            }
            for (0..3) |i| {
                var v = std.math.radiansToDegrees(w[i]);
                if (p.number(id + 3 + @as(u32, @intCast(i)), ([_][]const u8{ "Turn X", "Turn Y", "Turn Z" })[i], &v, "°")) {
                    w[i] = std.math.degreesToRadians(v);
                    changed = true;
                }
            }
            if (changed) at.* = m.Place.moving(-o).then(m.Place.angled(w, o + to));
            return changed;
        }
        pub fn step(p: *Panel) void {
            const s = &p.app.prefs.nudge;
            var v = @as(f64, @floatFromInt(s.*)) / 1000;
            if (!p.number(1290, "Arrow keys", &v, "mm")) return;
            s.* = @intFromFloat(std.math.clamp(@round(v * 1000), 1, 0xFFFFFF));
            p.app.savePrefs();
        }
        pub fn check(p: *Panel, name: []const u8, on: *bool) bool {
            return p.app.ui.check(p.row(24), name, on);
        }
        pub fn note(p: *Panel, t: []const u8) void {
            p.wrapped(t, theme.dim);
        }
        pub fn wrapped(p: *Panel, t: []const u8, color: u32) void {
            const u = &p.app.ui;
            const tall = 13.5 * u.s;
            var rest = t;
            while (rest.len > 0) {
                var n: usize = 0;
                var i: usize = 0;
                while (i <= rest.len) : (i += 1) if (i == rest.len or rest[i] == ' ') {
                    if (n > 0 and u.c.width(tall, rest[0..i]) > p.w) break;
                    n = i;
                };
                u.c.text(p.x, p.y, tall, rest[0..n], color);
                p.y += 18 * u.s;
                rest = std.mem.trimLeft(u8, rest[n..], " ");
            }
            p.y += 8 * u.s;
        }
        pub fn value(p: *Panel, name: []const u8, comptime f: []const u8, args: anytype) void {
            const u = &p.app.ui;
            const r = p.row(18);
            var b: [80]u8 = undefined;
            u.c.textIn(r, 14 * u.s, name, theme.dim);
            const t = std.fmt.bufPrint(&b, f, args) catch return;
            u.c.textIn(.{ .x = r.x + r.w - u.c.width(14 * u.s, t), .y = r.y, .w = r.w, .h = r.h }, 14 * u.s, t, theme.text);
        }
        fn material(p: *Panel, f: k.Face) void {
            const u = &p.app.ui;
            const r = p.row(20);
            u.c.round(.{ .x = r.x, .y = r.y + 1 * u.s, .w = 18 * u.s, .h = 18 * u.s }, 4 * u.s, f.color, 1);
            u.c.textIn(.{ .x = r.x + 26 * u.s, .y = r.y, .w = r.w - 26 * u.s, .h = r.h }, 14 * u.s, if (f.material) |t| std.mem.span(t) else "Color from the file", theme.text);
        }
        pub fn okCancel(p: *Panel, ok: []const u8) void {
            p.y += 4 * p.app.ui.s;
            const h = p.halves(34);
            if (p.app.ui.button(h[0], "Cancel", .plain)) return p.app.leave();
            if (p.app.ui.button(h[1], ok, .main)) p.app.finish(.leave);
        }
    };

    fn drawPanel(app: *App) void {
        const u = &app.ui;
        const s = u.s;
        const r = app.panelRect() orelse return;
        u.c.round(.{ .x = r.x - 1, .y = r.y - 1, .w = r.w + 2, .h = r.h + 2 }, 9 * s, 0x15181C, 0.6);
        u.c.round(r, 8 * s, theme.panel, 1);
        var p: Panel = .{ .app = app, .x = r.x + 14 * s, .y = r.y + 14 * s, .w = r.w - 28 * s };
        switch (app.mode) {
            .model => app.modelPanel(&p),
            .plane => {
                p.title("New sketch");
                p.note("Click a flat face of any part, a plane you made, or a main plane:");
                app.planes(&p);
                if (u.button(p.row(30), "Cancel", .plain)) app.leave();
            },
            .sketch => |*q| {
                p.title("Sketch");
                q.panel(app, &p);
                p.okCancel("Finish");
            },
            .extrude => app.extrudePanel(&p),
            .hole => app.holePanel(&p),
            .tool => |*q| q.panel(app, &p),
            .assembly => app.items.panel(app, &p),
            .measure => |*q| q.panel(app, &p),
            .section => app.section.?.panel(app, &p),
            .snap => |*q| q.panel(app, &p),
            .material => assembler.materialPanel(app, &p),
            .clash => assembler.clashPanel(app, &p),
            .sizes => |*q| q.panel(app, &p),
        }
        if (u.want == 1000) u.want = 0;
        app.panel_was = r.h;
        app.panel_h = p.y - r.y + 6 * s;
    }
    fn planes(app: *App, p: *Panel) void {
        for (mains) |x| if (app.ui.button(p.row(32), x.name, .plain)) {
            const f = m.Frame.on(.{ 0, 0, 0 }, x.n);
            return app.sketchOn(doc.Plane.of(f, null), f);
        };
    }
    fn modelPanel(app: *App, p: *Panel) void {
        const u = &app.ui;
        if (app.feature) |i| {
            const f = app.doc.features[i];
            const it = &app.items;
            if (it.step != f.id or u.focus != 1202) {
                it.name.set(f.name);
                it.step = f.id;
            }
            if (u.textField(1202, p.row(30), &it.name)) if (it.name.n > 0) app.doc.call(i, it.name.get(), assembler.tagOf(app, f.id)) catch {};
            if (f.problem.len > 0) p.wrapped(f.problem, theme.orange);
            if (f.kind == .import) p.note(if (app.looseness() == null) "An imported part. Click its faces to sketch, extrude, or drill." else loosely);
            if (f.kind == .import) if (app.looseness()) |t| p.note(t);
            if (f.kind != .import) if (u.button(p.row(32), "Edit", .main)) return app.edit(i);
            if (f.kind == .sketch and f.regions != null) if (u.button(p.row(32), "Extrude  (E)", .plain)) return app.startExtrude();
            if (f.kind == .datum) if (u.button(p.row(32), "Sketch here  (S)", .plain)) return app.startSketch();
            const h = p.halves(32);
            if (u.button(h[0], if (f.off) "Turn on" else "Turn off", .plain)) {
                return app.change(app.doc.turning(i, !f.off), .turned, "Updating the part", .{});
            }
            if (u.button(h[1], "Delete", .danger)) return app.removeFeature(i);
            return;
        }
        if (app.picks.items.len > 0) {
            p.title(if (app.picks.items.len == 1) "Sketch area" else "Sketch areas");
            if (u.button(p.row(34), "Extrude  (E)", .main)) return app.startExtrude();
            return;
        }
        if (app.edges.items.len > 0 or app.faces.items.len > 1 or app.bodies) return app.chosenPanel(p);
        if (app.faces.items.len == 1) {
            const i = app.faces.items[0];
            const g = app.shownMesh() orelse return;
            if (i >= g.face_count) return;
            const f = g.faces[i];
            const flat = f.kind == k.c.CZ_PLANE;
            p.title(switch (f.kind) {
                k.c.CZ_PLANE => "Flat face",
                k.c.CZ_CYLINDER => "Cylinder",
                k.c.CZ_CONE => "Cone",
                k.c.CZ_SPHERE => "Sphere",
                k.c.CZ_TORUS => "Rounding",
                else => "Curved face",
            });
            var b: [40]u8 = undefined;
            if (f.radius > 0) p.value("Diameter", "{s} mm", .{m.show(&b, f.radius * 2)});
            if (app.work == null and (app.area.mesh != g or app.area.face != i)) app.area = .{ .mesh = g, .face = i, .v = app.shownSolid().?.area(i) };
            p.value("Area", "{d:.2} mm²", .{app.area.v});
            if (f.look & k.c.CZ_COLORED != 0) p.material(f);
            const w = if (flat) null else p.halves(32);
            if (w) |q| {
                if (u.button(q[0], "Push/pull", .plain)) return bar.hurry(app, .push);
                if (u.button(q[1], "Whole body", .plain)) app.bodies = true;
                return;
            }
            if (u.button(p.row(32), "Sketch here  (S)", .main)) return app.startSketch();
            const h = p.halves(32);
            if (u.button(h[0], "Extrude  (E)", .plain)) return app.startExtrude();
            if (u.button(h[1], "Hole  (H)", .plain)) return app.startHole();
            const q = p.halves(32);
            if (u.button(q[0], "Push/pull", .plain)) return bar.hurry(app, .push);
            if (u.button(q[1], "Whole body", .plain)) app.bodies = true;
            return;
        }
        p.title("Start a part");
        if (u.button(p.row(36), "Open a file", .main)) return app.dialog(.open);
        p.caption("or sketch on a plane:");
        app.planes(p);
        if (app.recent.items.len == 0) return;
        p.caption("Recent files:");
        const s = u.s;
        for (app.recent.items[0..@min(5, app.recent.items.len)], 0..) |n, i| {
            const r = p.row(24);
            p.y -= 6 * s;
            if (u.over(r)) u.c.round(r, 4 * s, theme.raised, 1);
            ui.icon(&u.c, .file, r.x + 4 * s, r.y + 4 * s, 16 * s, theme.dim);
            u.c.textIn(.{ .x = r.x + 26 * s, .y = r.y, .w = r.w - 28 * s, .h = r.h }, 14 * s, files.base(n), theme.text);
            if (u.clicked(r)) return app.openRecent(i);
        }
        p.y += 6 * s;
    }
    fn chosenPanel(app: *App, p: *Panel) void {
        const u = &app.ui;
        const g = app.shownMesh() orelse return;
        var b: [60]u8 = undefined;
        const bodies = app.bodies and app.faces.items.len > 0;
        if (bodies) {
            p.title("Body");
            p.value("Bodies in this part", "{d}", .{g.part_count});
            if (app.bodyMiddle()) |o| {
                var at: m.Place = .{};
                if (p.place(1000, &at, o)) {
                    const now = .{ u.focus, u.edit, u.caret, u.all };
                    app.startTool(.{ .move = .{ .place = at } });
                    u.want = 0;
                    u.focus, u.edit, u.caret, u.all = now;
                    return;
                }
                p.step();
            }
            for ([_][2]bar.Cmd{ .{ .move, .copy }, .{ .mirror, .row }, .{ .split, .combine } }, [_][2][]const u8{ .{ "Move, turn  (M)", "Copy" }, .{ "Mirror", "Repeat" }, .{ "Split", "Combine" } }) |c, t| {
                const h = p.halves(32);
                for (h, c, t) |r, x, name| if (u.button(r, name, .plain)) return bar.hurry(app, x);
            }
            if (g.part_count > 1) if (u.button(p.row(32), "Bodies to parts", .plain)) return app.spread();
            if (u.button(p.row(32), "Delete", .danger)) return bar.hurry(app, .remove);
            return;
        }
        if (app.edges.items.len == 1 and app.faces.items.len == 0) {
            const e = g.edges[app.edges.items[0]];
            p.title(if (e.kind == k.c.CZ_LINE) "Straight edge" else if (e.kind == k.c.CZ_CIRCLE) "Round edge" else "Curved edge");
            if (e.kind == k.c.CZ_CIRCLE) p.value("Diameter", "{s} mm", .{m.show(&b, e.radius * 2)});
            if (e.kind != k.c.CZ_LINE and app.peek == null and e.smooth != 0) p.note("Its sides already meet smoothly, so it can't be rounded. It works as an axis, for joints, and for measuring.");
            if (app.peek == null) p.value("Length", "{s} mm", .{m.show(&b, app.shownSolid().?.length(app.edges.items[0]))});
        } else {
            p.title(std.fmt.bufPrint(&b, "{d} edges, {d} faces", .{ app.edges.items.len, app.faces.items.len }) catch "");
        }
        if (app.faces.items.len == 0 and for (app.edges.items) |i| {
            if (g.edges[i].smooth == 0) break false;
        } else true) return;
        const h = p.halves(32);
        if (u.button(h[0], "Fillet", .main)) return bar.hurry(app, .fillet);
        if (u.button(h[1], "Chamfer", .plain)) return bar.hurry(app, .chamfer);
        if (app.edges.items.len > 0) return p.note("Ctrl+click chooses more edges.");
        const q = p.halves(32);
        if (u.button(q[0], "Push/pull", .plain)) return bar.hurry(app, .push);
        if (u.button(q[1], "Shell", .plain)) return bar.hurry(app, .shell);
    }
    fn extrudePanel(app: *App, p: *Panel) void {
        const e = &app.mode.extrude;
        p.title(if (e.index == null) "Extrude" else "Edit extrude");
        const none = e.x.face == null and e.picks.items.len == 0;
        if (none) p.note("Click areas of a sketch, or a flat face.") else if (e.x.face != null) p.caption("A face of the part") else p.value("Areas", "{d}", .{e.picks.items.len});
        var extent: usize = if (e.x.through) 2 else if (e.aim) 1 else 0;
        if (app.ui.choice(p.row(30), &.{ "Distance", "To face", "All" }, &extent)) {
            e.aim = extent == 1;
            e.x.through = extent == 2;
            if (!e.aim) e.x.to = null;
            e.stale = true;
            if (e.x.through and e.auto and e.x.distance > 0 and app.shownSolid() != null) app.setDistance(-e.x.distance);
        }
        if (e.aim) {
            p.note(if (e.x.to == null) "Click the face to stop at, also on another part. Turn the view to reach the far side." else if (e.x.to.?.n != null) "Stops where that face of the other part is now. It stays there if the part moves." else "Stops at the green face. Click another one to change it.");
        } else {
            var d = e.x.distance;
            if (!e.x.through and p.number(100, "Distance", &d, "mm")) app.setDistance(d);
            if (p.check("Both directions", &e.x.both)) e.stale = true;
            if (app.ui.button(p.row(28), "Other way", .plain)) app.setDistance(-e.x.distance);
        }
        var op: usize = @intCast(@intFromEnum(e.x.op));
        if (app.shownSolid() != null) {
            if (app.ui.choice(p.row(30), &.{ "Join", "Cut", "Common", "New" }, &op)) {
                e.x.op = @enumFromInt(op);
                e.auto = false;
                app.seen = null;
            }
        }
        if (e.problem.n > 0) p.wrapped(e.problem.get(), theme.orange);
        p.okCancel("OK");
    }
    fn holePanel(app: *App, p: *Panel) void {
        const h = &app.mode.hole;
        const u = &app.ui;
        p.title(if (h.index == null) "Hole" else "Edit hole");
        if (h.points.items.len == 0) p.note("Click a flat face where the holes go. Centers of round edges attract the pointer.");
        const r = p.row(28);
        const w = r.w / screws.len;
        for (screws, 0..) |q, i| {
            const b: Rect = .{ .x = r.x + w * @as(f32, @floatFromInt(i)), .y = r.y, .w = w - 3 * u.s, .h = r.h };
            if (u.button(b, q.name, if (h.h.diameter == q.hole) .chosen else .plain)) {
                h.h.diameter = q.hole;
                h.head = q.head;
                h.head_depth = q.head_depth;
                h.sink = q.sink;
                h.stale = true;
                u.focus = 0;
            }
        }
        var changed = p.number(110, "Diameter", &h.h.diameter, "mm");
        changed = u.choice(p.row(30), &.{ "Plain", "Counterbore", "Sink" }, &h.style) or changed;
        if (h.style == 1) {
            changed = p.number(111, "Head", &h.head, "mm") or changed;
            changed = p.number(112, "Head depth", &h.head_depth, "mm") or changed;
        } else if (h.style == 2) changed = p.number(113, "Head", &h.sink, "mm") or changed;
        changed = p.check("Through all", &h.through) or changed;
        if (!h.through) {
            changed = p.number(114, "Depth", &h.depth, "mm") or changed;
            changed = p.check("Flat bottom", &h.h.flat) or changed;
        }
        if (h.chosen < h.points.items.len) {
            const at = &h.points.items[h.chosen];
            var b: [40]u8 = undefined;
            p.caption(std.fmt.bufPrint(&b, "Hole {d} of {d}", .{ h.chosen + 1, h.points.items.len }) catch "");
            changed = p.number(115, "X", &at[0], "mm") or changed;
            changed = p.number(116, "Y", &at[1], "mm") or changed;
            if (u.button(p.row(28), "Remove this hole", .plain) or (!u.typing() and u.in.key(Key.delete))) {
                _ = h.points.orderedRemove(h.chosen);
                h.chosen = h.points.items.len -| 1;
                changed = true;
            }
        }
        if (changed) h.stale = true;
        if (h.problem.len > 0) p.wrapped(h.problem, theme.orange);
        p.okCancel("OK");
    }
    pub fn removeFeature(app: *App, i: usize) void {
        app.change(app.doc.removing(i), .removed, "Updating the part", .{});
    }

    fn drawTimeline(app: *App) void {
        const u = &app.ui;
        const s = u.s;
        const h = app.lineHeight();
        const y = app.high() - h;
        u.c.fill(.{ .x = 0, .y = y, .w = app.wide(), .h = h }, theme.bar);
        u.c.fill(.{ .x = 0, .y = y, .w = app.wide(), .h = 1 }, 0x15181C);
        if (app.whole) return u.c.textIn(.{ .x = 14 * s, .y = y, .w = app.wide(), .h = h }, 14 * s, "The whole assembly. Double-click a part to change its shape.", theme.dim);
        const caption = "History";
        const start = 14 * s + u.c.width(13 * s, caption) + 12 * s;
        const side = 30 * s;
        const gap = 4 * s;
        const editing: ?usize = switch (app.mode) {
            .sketch => |*q| q.index,
            .extrude => |e| e.index,
            .hole => |e| e.index,
            .tool => |*q| q.index,
            else => null,
        };
        const all = (side + gap) * @as(f32, @floatFromInt(app.doc.features.len));
        const bar_: Rect = .{ .x = 0, .y = y, .w = app.wide(), .h = h };
        var from = start;
        var to = app.wide() - 8 * s;
        const long = all > to - from;
        if (long) {
            from += 24 * s;
            to -= 24 * s;
        }
        const room = @floor((to - from) / (side + gap)) * (side + gap);
        const most = @max(0, all - room);
        const l = &app.line;
        const look_at = editing orelse app.feature;
        if (l.count != app.doc.features.len) l.at = most;
        if (l.count != app.doc.features.len or l.seen != look_at) if (look_at) |n| {
            const p = (side + gap) * @as(f32, @floatFromInt(n));
            if (p < l.at) l.at = p;
            if (p + side + gap > l.at + room) l.at = p + side + gap - room;
        };
        l.count = app.doc.features.len;
        l.seen = look_at;
        if (long) {
            if (u.over(bar_)) l.at -= (u.in.wheel * 3 + (u.in.pan[0] + u.in.pan[1]) / 34) * (side + gap);
            for ([_]f32{ start - 4 * s, to }, [_]f32{ -1, 1 }) |bx, way| {
                const r: Rect = .{ .x = bx, .y = y + (h - side) / 2, .w = 22 * s, .h = side };
                const more = if (way < 0) l.at > 1 else l.at < most - 1;
                if (more and u.over(r)) u.c.round(r, 5 * s, theme.raised, 1);
                const c: V2 = .{ r.x + r.w / 2, r.y + r.h / 2 };
                const d: V2 = .{ way * 4.5 * s, 6 * s };
                u.c.triangle(.{ c + V2{ -d[0], -d[1] }, c + V2{ d[0], 0 }, c + V2{ -d[0], d[1] } }, if (more) theme.text else theme.line, 1);
                if (more and u.clicked(r)) l.at += way * @max(side + gap, room - 2 * (side + gap));
            }
        }
        l.at = std.math.clamp(l.at, 0, most);
        var x = from - @round(l.at / (side + gap)) * (side + gap);
        app.chips = .{ x + side / 2, side + gap };
        var tip_: ?struct { x: f32, f: doc.Feature } = null;
        app.hot_chip = null;
        for (app.doc.features, 0..) |f, i| {
            const r: Rect = .{ .x = x, .y = y + (h - side) / 2, .w = side, .h = side };
            x += side + gap;
            if (r.x < from - 1 or r.x + side > from + room + 1) continue;
            const on = app.feature == i or editing == i;
            u.c.round(r, 6 * s, if (on) theme.accent else if (u.over(r)) theme.line else theme.raised, if (f.off) 0.4 else 1);
            const which: ui.Icon = switch (f.kind) {
                .import => .file,
                .sketch => .sketch,
                .extrude => .extrude,
                .hole => .hole,
                .revolve => .revolve,
                .sweep => .sweep,
                .loft => .loft,
                .fillet => |q| if (q.chamfer) .chamfer else .fillet,
                .tilt => .tilt,
                .shell => .shell,
                .push => .push,
                .thread => .thread,
                .text => .text,
                .split => .split,
                .combine => .combine,
                .mirror => .mirror,
                .pattern => |q| if (q.round) .round else .row,
                .move => |q| if (q.copy) .copy else .move,
                .remove => .trash,
                .datum => .plane,
            };
            ui.icon(&u.c, which, r.x + 5 * s, r.y + 5 * s, 20 * s, if (f.off) theme.dim else theme.text);
            if (f.problem.len > 0) u.c.dot(r.x + side - 4 * s, r.y + 4 * s, 5 * s, theme.orange);
            if (u.over(r)) {
                tip_ = .{ .x = r.x, .f = f };
                app.hot_chip = i;
            }
            if (u.clicked(r) and app.mode == .tool) app.mode.tool.takeChip(app, i);
            if (u.clicked(r) and app.mode == .model) {
                if (u.in.double) return app.edit(i);
                app.leave();
                app.feature = i;
            }
        }
        if (tip_) |t| {
            const w = u.c.width(14 * s, t.f.name) + 20 * s;
            const r: Rect = .{ .x = @min(t.x, app.wide() - w - 4 * s), .y = y - 32 * s, .w = w, .h = 27 * s };
            u.c.round(r, 5 * s, theme.bar, 0.96);
            u.c.centered(r, 14 * s, t.f.name, theme.text);
        }
        if (app.doc.features.len > 0) u.c.textIn(.{ .x = 14 * s, .y = y, .w = start, .h = h }, 13 * s, caption, theme.dim);
        if (app.doc.features.len == 0) u.c.textIn(.{ .x = 14 * s, .y = y, .w = app.wide(), .h = h }, 14 * s, "What you do to the part lines up here. Double-click a step to change it.", theme.dim);
    }
    fn gizmoRect(app: *const App) Rect {
        const s = app.ui.s;
        const z = 126 * s;
        const y = app.high() - app.lineHeight() - z - 8 * s;
        const right = if (app.panelRect()) |r| (if (r.y + r.h > y) r.x else app.wide()) else app.wide();
        return .{ .x = right - z - 8 * s, .y = y, .w = z, .h = z };
    }
    fn navRect(app: *const App) Rect {
        const s = app.ui.s;
        const g = app.gizmoRect();
        return .{ .x = g.x - 176 * s, .y = g.y + g.h - 38 * s, .w = 168 * s, .h = 34 * s };
    }
    fn viewsRect(app: *const App) Rect {
        const s = app.ui.s;
        const n = app.navRect();
        const w = (3 + 33 * @as(f32, views.len)) * s;
        if (app.wide() < 960 * s) return .{ .x = @max(4 * s, n.x + n.w - w), .y = n.y - n.h - 6 * s, .w = w, .h = n.h };
        return .{ .x = n.x - w - 8 * s, .y = n.y, .w = w, .h = n.h };
    }
    fn drawViews(app: *App) void {
        const u = &app.ui;
        const s = u.s;
        const r = app.viewsRect();
        u.c.round(r, 7 * s, theme.bar, 0.92);
        const now = app.goal orelse app.cam;
        for (views, 0..) |v, i| {
            const q: Rect = .{ .x = r.x + (2 + 33 * @as(f32, @floatFromInt(i))) * s, .y = r.y + 2 * s, .w = 32 * s, .h = 30 * s };
            const hot = app.modal == .none and q.has(u.in.x, u.in.y);
            const c: render.Camera = .{ .yaw = std.math.degreesToRadians(v.yaw), .pitch = std.math.degreesToRadians(v.pitch) };
            const on = m.dot(c.back(), now.way.turn(now.back())) > 0.99999 and m.dot(c.right(), now.way.turn(now.right())) > 0.99999;
            if (hot) u.c.round(q, 5 * s, theme.raised, 1);
            const color: u32 = if (on) theme.accent else theme.text;
            const x = q.x + 6 * s;
            const y = q.y + 5 * s;
            if (v.side) |side| {
                var p: [4]V2 = undefined;
                for (&p, side) |*to, c4| to.* = .{ x + c4[0] * s * 20 / 24, y + c4[1] * s * 20 / 24 };
                u.c.triangle(.{ p[0], p[1], p[2] }, color, 0.75);
                u.c.triangle(.{ p[0], p[2], p[3] }, color, 0.75);
            }
            ui.icon(&u.c, v.icon, x, y, 20 * s, color);
            if (hot) {
                var b: [40]u8 = undefined;
                app.label(q.x, r.y - 30 * s, std.fmt.bufPrint(&b, "{s} (Ctrl+{d})", .{ v.name, v.key - 1 }) catch v.name);
            }
            if (hot and u.in.pressed) app.show(v);
        }
    }
    fn drawNav(app: *App) void {
        const u = &app.ui;
        const s = u.s;
        const r = app.navRect();
        u.c.round(r, 7 * s, theme.bar, 0.92);
        for ([_]Drag{ .none, .box, .orbit, .pan, .zoom }, [_]ui.Icon{ .wire, .box, .turn, .move, .zoom }, [_][]const u8{ "Wireframe (W)", "Choose with a box (B)", "Turn", "Move", "Zoom" }, 0..) |d, i, name, n| {
            const q: Rect = .{ .x = r.x + (2 + 33 * @as(f32, @floatFromInt(n))) * s, .y = r.y + 2 * s, .w = 32 * s, .h = 30 * s };
            const hot = app.modal == .none and q.has(u.in.x, u.in.y);
            if (if (d == .none) app.prefs.wire else app.nav == d) u.c.round(q, 5 * s, theme.accent, 1) else if (hot) u.c.round(q, 5 * s, theme.raised, 1);
            ui.icon(&u.c, i, q.x + 6 * s, q.y + 5 * s, 20 * s, theme.text);
            if (hot) app.label(@min(q.x, app.wide() - u.c.width(14 * s, name) - 18 * s), @min(r.y, app.viewsRect().y) - 30 * s, name);
            if (hot and u.in.pressed) if (d == .none) app.toggleWire() else {
                app.nav = if (app.nav == d) .none else d;
            };
        }
    }

    fn workRect(app: *const App) Rect {
        const s = app.ui.s;
        const w = @min(400 * s, app.wide() - 24 * s);
        return .{ .x = (app.wide() - w) / 2, .y = app.viewsRect().y - 90 * s, .w = w, .h = 78 * s };
    }
    fn drawWork(app: *App) void {
        const w = app.work orelse return;
        if (app.now -% w.began < 200) return;
        const u = &app.ui;
        const s = u.s;
        const r = app.workRect();
        u.c.round(.{ .x = r.x - 1, .y = r.y - 1, .w = r.w + 2, .h = r.h + 2 }, 9 * s, 0x15181C, 0.6);
        u.c.round(r, 8 * s, theme.panel, 1);
        ui.spinner(&u.c, r.x + 28 * s, r.y + 28 * s, 11 * s, app.now);
        const x = r.x + 52 * s;
        const cancel: Rect = .{ .x = r.x + r.w - 92 * s, .y = r.y + 13 * s, .w = 78 * s, .h = 30 * s };
        const room = (if (w.stoppable()) cancel.x else r.x + r.w) - x - 10 * s;
        u.c.textIn(.{ .x = x, .y = r.y + 10 * s, .w = room, .h = 18 * s }, 15 * s, w.label.get(), theme.text);
        var b: [80]u8 = undefined;
        const seconds = (app.now -% w.began) / 1000;
        const stage = if (w.stopping) "Stopping" else w.stage();
        const t = (if (seconds >= 3) std.fmt.bufPrint(&b, "{s}, {d} s", .{ stage, seconds }) else std.fmt.bufPrint(&b, "{s}", .{stage})) catch "";
        u.c.textIn(.{ .x = x, .y = r.y + 30 * s, .w = room, .h = 16 * s }, 13 * s, t, theme.dim);
        ui.progress(&u.c, .{ .x = r.x + 16 * s, .y = r.y + 58 * s, .w = r.w - 32 * s, .h = 7 * s }, w.progress(), app.now);
        if (!w.stoppable() or w.stopping) return;
        const blocked = u.blocked;
        u.blocked = app.modal != .none;
        defer u.blocked = blocked;
        if (u.button(cancel, "Cancel", .plain)) w.stop();
    }
    fn drawGizmo(app: *App) void {
        app.drawNav();
        app.drawViews();
        const u = &app.ui;
        const s = u.s;
        const r = app.gizmoRect();
        const cx = r.x + r.w / 2;
        const cy = r.y + r.h / 2;
        if (u.over(r)) u.c.round(r, r.w / 2, 0xFFFFFF, 0.35);
        const Way = struct { d: V3, name: []const u8 = "", color: u32 = 0x8A939E, near: f64 = 0 };
        var ways: [18]Way = undefined;
        for ([_]Way{
            .{ .d = .{ 1, 0, 0 }, .name = "X", .color = 0xD9483F },
            .{ .d = .{ -1, 0, 0 }, .color = 0xD9483F },
            .{ .d = .{ 0, 1, 0 }, .name = "Y", .color = 0x3E9F52 },
            .{ .d = .{ 0, -1, 0 }, .color = 0x3E9F52 },
            .{ .d = .{ 0, 0, 1 }, .name = "Z", .color = 0x3A78D0 },
            .{ .d = .{ 0, 0, -1 }, .color = 0x3A78D0 },
        }, ways[0..6]) |w, *to| to.* = w;
        const half = @sqrt(0.5);
        for (0..12) |i| {
            var d: [3]f64 = .{ 0, 0, 0 };
            d[i / 4] = if (i & 1 == 0) half else -half;
            d[(i / 4 + 1) % 3] = if (i & 2 == 0) half else -half;
            ways[6 + i] = .{ .d = d };
        }
        const right = app.cam.way.turn(app.cam.right());
        const up = app.cam.way.turn(app.cam.up());
        const back = app.cam.way.turn(app.cam.back());
        for (&ways) |*w| w.near = m.dot(w.d, back);
        std.sort.block(Way, &ways, {}, struct {
            fn less(_: void, p: Way, q: Way) bool {
                return p.near < q.near;
            }
        }.less);
        var hit: ?Way = null;
        var spots: [18][3]f32 = undefined;
        for (ways, &spots) |w, *q| {
            const small = w.color == 0x8A939E;
            const far = (if (small) @as(f32, 43.4) else 46) * s;
            q.* = .{ cx + @as(f32, @floatCast(m.dot(w.d, right))) * far, cy - @as(f32, @floatCast(m.dot(w.d, up))) * far, if (w.name.len > 0) 10 * s else if (small) 4.4 * s else 7 * s };
        }
        for (ways, &spots) |w, *q| {
            if (w.color != 0x8A939E) continue;
            for (0..8) |_| for (ways, spots) |v, b| {
                if (v.color == 0x8A939E) continue;
                const x_ = q[0] - b[0];
                const y_ = q[1] - b[1];
                const far = std.math.hypot(x_, y_);
                const least = q[2] + b[2] + 2.5 * s;
                if (far < 0.001 or far >= least) continue;
                q[0] = b[0] + x_ * least / far;
                q[1] = b[1] + y_ * least / far;
            };
        }
        for (ways, spots) |w, q| if (!u.blocked and std.math.hypot(q[0] - u.in.x, q[1] - u.in.y) < q[2] + 2 * s) {
            hit = w;
        };
        for (ways, spots) |w, q| {
            const named = w.name.len > 0;
            const on = if (hit) |h| @reduce(.And, h.d == w.d) else false;
            if (named) u.c.line(cx, cy, q[0], q[1], 1.2 * s, w.color, 1);
            if (on) u.c.dot(q[0], q[1], q[2] + 1.8 * s, theme.accent);
            if (w.color == 0x8A939E) {
                u.c.dot(q[0], q[1], q[2], if (w.near < -0.01) 0xB9C0C8 else w.color);
                continue;
            }
            u.c.dot(q[0], q[1], q[2], w.color);
            if (!named) u.c.dot(q[0], q[1], q[2] - 1.6 * s, 0xE4E9EF);
            u.c.centered(.{ .x = q[0] - q[2], .y = q[1] - q[2], .w = 2 * q[2], .h = 2 * q[2] }, 13 * s, w.name, 0xFFFFFF);
        }
        if (!u.in.pressed) hit = null;
        if (hit) |w| app.fly((app.goal orelse app.cam).seenFrom(w.d));
    }

    fn drawHint(app: *App) void {
        const u = &app.ui;
        const s = u.s;
        const y = app.high() - app.lineHeight();
        if (app.now < app.toast_until) {
            const t = app.toast.get();
            const w = u.c.width(15 * s, t) + 32 * s;
            const r: Rect = .{ .x = (app.wide() - w) / 2, .y = y - 92 * s, .w = w, .h = 36 * s };
            u.c.round(r, 8 * s, if (app.toast_bad) 0x8A3A35 else theme.bar, 0.96);
            u.c.centered(r, 15 * s, t, theme.text);
        }
        const t: []const u8 = if (app.nav == .box) "Drag to the right: what is all inside   Drag to the left: also what it touches   Shift: add   Esc: cancel" else switch (app.mode) {
            .model => if (app.doc.features.len == 0) "" else if (app.bodyMiddle() != null) moving_hint else if (app.project.state.items.len > 1) "Click a face or an edge to work on it   Drag: turn   Space + drag: move   Esc: back to the whole assembly" else "Drag: turn   Space + drag: move   Wheel or Ctrl + drag: zoom   Click a face or an edge to work on it",
            .plane => "Click a flat face",
            .sketch => |*q| q.hint(),
            .tool => |*q| if (q.kind == .move and app.ui.typing()) "Enter: keep the number and go back to the body   Esc: put the old number back   Tab: next field" else if (q.kind == .move and q.bodies.items.len > 0) moving_hint else q.hint(),
            .assembly => if (app.items.ids.items.len > 0) moving_hint else "Click a face, then S, E, or H: work on it   Double-click: open the part   Drag arrows and rings: place",
            .measure => "Click an edge or a face, then another   Esc: done",
            .section => "Drag the orange arrow   Enter: keep the cut   Esc: keep the cut",
            .snap => "Click on the part to move, then where it goes   Enter: OK   Esc: cancel",
            .material, .clash => "Esc: done",
            .sizes => "Tab: next field   Enter: OK   Esc: cancel",
            .extrude => |e| if (e.aim) "Click the face to stop at   Enter: OK   Esc: cancel" else "Drag the round handle or type a distance   Enter: OK   Esc: cancel",
            .hole => "Click to add holes, drag them to move   Enter: OK   Esc: cancel",
        };
        const v = app.viewsRect();
        const n = app.navRect();
        const free = 14 * s + u.c.width(13 * s, t) < if (v.y < n.y) n.x else v.x;
        u.c.text(14 * s, (if (free) y else v.y) - 24 * s, 13 * s, t, app.faint());
    }

    fn drawModal(app: *App) void {
        const u = &app.ui;
        if (app.modal == .none) return;
        u.blocked = false;
        if (app.modal != .settings) for (app.px) |*p| {
            p.* = render.mix(p.*, 0x0C0E11, 0.45);
        };
        switch (app.modal) {
            .none => {},
            .units => app.drawUnits(),
            .files => |*d| switch (d.frame(app)) {
                .no => {},
                .cancel => {
                    app.after = null;
                    app.closeModal();
                },
                .file => |name| app.chosenFile(d.what, name),
            },
            .settings => |*w| if (w.frame(u, &app.prefs, app.wide(), app.high())) app.closeModal(),
            .about => if (settings.about(u, app.wide(), app.high())) app.closeModal(),
            .recover => app.drawRecover(),
            .confirm => |next| {
                const s = u.s;
                const r: Rect = .{ .x = (app.wide() - 440 * s) / 2, .y = (app.high() - 150 * s) / 2, .w = 440 * s, .h = 150 * s };
                u.c.round(r, 8 * s, theme.panel, 1);
                u.c.bold(r.x + 20 * s, r.y + 20 * s, 18 * s, "Save the changes?", theme.text);
                u.c.textIn(.{ .x = r.x + 20 * s, .y = r.y + 48 * s, .w = r.w - 40 * s, .h = 20 * s }, 15 * s, app.name, theme.dim);
                const y = r.y + 96 * s;
                if (u.button(.{ .x = r.x + 20 * s, .y = y, .w = 120 * s, .h = 34 * s }, "Don't save", .danger)) {
                    app.closeModal();
                    app.proceed(next);
                } else if (u.button(.{ .x = r.x + 190 * s, .y = y, .w = 104 * s, .h = 34 * s }, "Cancel", .plain) or u.in.key(Key.esc)) {
                    if (next == .open) app.a.free(next.open);
                    app.closeModal();
                } else if (u.button(.{ .x = r.x + 304 * s, .y = y, .w = 116 * s, .h = 34 * s }, "Save", .main) or u.in.key(Key.enter)) {
                    app.closeModal();
                    app.after = next;
                    app.saveNow();
                }
            },
        }
    }
    fn drawRecover(app: *App) void {
        const u = &app.ui;
        const s = u.s;
        const q = &app.keeper.?;
        const f = q.found.items[0];
        const w = @min(500 * s, app.wide() - 24 * s);
        const r: Rect = .{ .x = (app.wide() - w) / 2, .y = (app.high() - 196 * s) / 2, .w = w, .h = 196 * s };
        u.c.round(r, 8 * s, theme.panel, 1);
        const line_ = struct {
            fn at(o: Rect, z: f32, y: f32) Rect {
                return .{ .x = o.x + 20 * z, .y = o.y + y * z, .w = o.w - 40 * z, .h = 20 * z };
            }
        }.at;
        u.c.bold(r.x + 20 * s, r.y + 18 * s, 18 * s, "Restore unsaved work?", theme.text);
        u.c.textIn(line_(r, s, 48), 14 * s, "CADZ stopped before this was saved:", theme.dim);
        u.c.textIn(line_(r, s, 74), 16 * s, f.name, theme.text);
        u.c.textIn(line_(r, s, 96), 13 * s, f.path orelse "It was never saved to a file", theme.dim);
        var b: [40]u8 = undefined;
        if (q.found.items.len > 1) u.c.textIn(line_(r, s, 116), 13 * s, std.fmt.bufPrint(&b, "{d} more after this one", .{q.found.items.len - 1}) catch "", theme.dim);
        const y = r.y + r.h - 50 * s;
        const wide_ = 116 * s;
        if (u.button(.{ .x = r.x + 20 * s, .y = y, .w = wide_, .h = 34 * s }, "Discard", .danger)) {
            q.drop();
            if (q.found.items.len == 0) app.closeModal();
        } else if (u.button(.{ .x = r.x + r.w - 2 * wide_ - 28 * s, .y = y, .w = wide_, .h = 34 * s }, "Not now", .plain) or u.in.key(Key.esc)) {
            app.closeModal();
        } else if (u.button(.{ .x = r.x + r.w - wide_ - 20 * s, .y = y, .w = wide_, .h = 34 * s }, "Restore", .main) or u.in.key(Key.enter)) {
            app.closeModal();
            const name = q.file(app.a, f.slot, "cadz") catch return;
            app.begin(.{ .open = .{ .name = name, .saved = true } }, "Restoring {s}", .{f.name});
        }
    }
    fn changeMark(app: *const App) u64 {
        const sketch: u64 = if (app.mode == .sketch and app.mode.sketch.changed) app.mode.sketch.edits else 0;
        return app.project.total() *% 1_000_003 +% sketch;
    }
    fn rested(app: *const App, now: u64) bool {
        return app.drag == .none and now >= (app.shifted orelse return false) + 250;
    }
    pub fn steady(app: *const App) bool {
        return app.shifted == null and app.drag == .none and std.meta.eql(app.stood, app.cam);
    }
    pub fn tend(app: *App, now: u64) bool {
        if (app.rested(now) or !std.meta.eql(app.stood, app.cam)) return true;
        const q = if (app.keeper) |*x| x else return false;
        if (app.work != null) return false;
        if (!app.asked and app.modal == .none) {
            app.asked = true;
            if (q.found.items.len > 0) {
                app.modal = .recover;
                return true;
            }
        }
        const sketching = app.mode == .sketch and app.mode.sketch.changed;
        if (!app.project.dirty() and !sketching) return false;
        if (!q.due(app.changeMark(), now)) return false;
        const failed = q.failed;
        app.keepNow() catch {};
        if (failed) app.say("The backup copy can't be written to {s}", .{q.folder}, true);
        return failed;
    }
    pub fn keepNow(app: *App) !void {
        const q = &app.keeper.?;
        var arena: std.heap.ArenaAllocator = .init(app.a);
        errdefer arena.deinit();
        const a = arena.allocator();
        var what = try app.project.snapshot(a);
        if (app.mode == .sketch and app.mode.sketch.changed) {
            const all = try a.dupe([]const doc.Feature, what.features);
            for (all, app.project.state.parts) |*to, p| if (p.id == app.partId()) {
                to.* = try app.mode.sketch.draft(app, a);
            };
            what.features = all;
        }
        const label_ = try std.fmt.allocPrint(a, "{s}\n{s}", .{ app.name, app.path orelse "" });
        try q.keep(arena, what, label_, app.changeMark());
    }
    pub fn eachAlone(app: *const App, name: []const u8) bool {
        return app.whole and app.separately and !files.has(name, ".dxf") and !files.has(name, ".svg");
    }
    pub fn countTaken(app: *App, name: []const u8) usize {
        const only: ?[]const u32 = if (app.only and app.items.ids.items.len > 0) app.items.ids.items else null;
        var n: usize = 0;
        for (0..app.project.state.parts.len) |i| {
            const own = (Work.ownName(&app.project, app.a, name, only, i) catch continue) orelse continue;
            defer app.a.free(own);
            n += @intFromBool(app.sys.kind(app.sys.ctx, own) == .file);
        }
        return n;
    }
    fn linkRect(app: *const App) ?Rect {
        if (app.whole or app.linkedItem() == null) return null;
        const s = app.ui.s;
        const left = 288 * s;
        const right = app.wide() - 292 * s;
        const w = @min(right - left, 430 * s);
        if (w < 200 * s) return null;
        return .{ .x = (left + right - w) / 2, .y = app.barHeight() + 12 * s, .w = w, .h = 34 * s };
    }
    fn drawLinked(app: *App) void {
        const r = app.linkRect() orelse return;
        const u = &app.ui;
        const s = u.s;
        u.c.round(r, 7 * s, theme.bar, 0.94);
        ui.icon(&u.c, .link, r.x + 10 * s, r.y + 9 * s, 16 * s, theme.orange);
        const free = app.mode == .model;
        const button = 134 * s;
        var b: [80]u8 = undefined;
        const n = app.project.copies(app.partId());
        u.c.textIn(.{ .x = r.x + 34 * s, .y = r.y, .w = r.w - 40 * s - (if (free) button else 0), .h = r.h }, 14 * s, std.fmt.bufPrint(&b, "Changes here reach all {d} linked copies", .{n}) catch "", theme.text);
        if (free and u.button(.{ .x = r.x + r.w - button - 4 * s, .y = r.y + 4 * s, .w = button, .h = 26 * s }, "Make independent", .plain)) app.separate();
    }
    fn chosenFile(app: *App, what: files.Purpose, given: []const u8) void {
        const name = app.a.dupe(u8, given) catch return;
        app.closeModal();
        app.rememberFolder();
        app.useFile(what, name);
    }
    fn useFile(app: *App, what: files.Purpose, name: []u8) void {
        switch (what) {
            .open => return app.ask(.{ .open = name }),
            .insert => app.insert(name),
            .part => app.addFile(name),
            .drawing => app.readDrawing(name),
            .save => app.save(name),
            .@"export" => app.exportTo(name),
        }
        app.a.free(name);
    }

    pub fn bring(app: *App) void {
        app.closeModal();
        app.sys.choose.?(app.sys.ctx);
    }
    pub fn takeGiven(app: *App) bool {
        if (app.work != null) return false;
        const all = app.sys.given.?(app.sys.ctx) orelse return false;
        const what: files.Purpose = switch (app.wanted) {
            .save, .@"export" => .open,
            else => |x| x,
        };
        app.wanted = .open;
        const first = for (all) |g| {
            if (files.opens(what, g.name)) break g.name;
        } else {
            for (all) |g| if (files.foreign(g.name)) {
                app.say("{s}", .{files.closed}, true);
                return true;
            };
            if (all.len > 0) app.say("CADZ can't use {s} here", .{files.base(all[0].name)}, true);
            return true;
        };
        files.empty(app, host.given);
        for (all) |g| {
            const full = std.fmt.allocPrint(app.a, "{s}/{s}", .{ host.given, g.name }) catch return true;
            defer app.a.free(full);
            for (full[1..], 1..) |c, i| if (c == '/') {
                _ = app.sys.change(app.sys.ctx, .make_folder, full[0..i], "");
            };
            _ = app.sys.write(app.sys.ctx, full, g.data);
        }
        app.closeModal();
        app.useFile(what, std.fmt.allocPrint(app.a, "{s}/{s}", .{ host.given, first }) catch return true);
        return true;
    }
    fn sendOut(app: *App, name: []const u8, good: bool) void {
        var arena: std.heap.ArenaAllocator = .init(app.a);
        defer arena.deinit();
        const a = arena.allocator();
        if (good) {
            var all: std.ArrayListUnmanaged(bz.system.Given) = .empty;
            for (files.within(app, a, host.outgoing)) |e| {
                const data = app.sys.read(app.sys.ctx, a, std.fmt.allocPrint(a, "{s}/{s}", .{ host.outgoing, e.name }) catch return) orelse continue;
                all.append(a, .{ .name = e.name, .data = data }) catch return;
            }
            app.sys.give.?(app.sys.ctx, name, all.items);
        }
        files.empty(app, host.outgoing);
    }
    pub fn download(app: *App, name: []const u8) void {
        const data = app.sys.read(app.sys.ctx, app.a, name) orelse return;
        defer app.a.free(data);
        app.sys.give.?(app.sys.ctx, files.stem(name), &.{.{ .name = files.base(name), .data = data }});
    }
    pub fn readDrawing(app: *App, name: []const u8) void {
        if (app.mode != .sketch) return;
        const data = app.sys.read(app.sys.ctx, app.a, name) orelse return app.say("Can't read {s}", .{name}, true);
        defer app.a.free(data);
        app.mode.sketch.import(app, data);
    }
    pub fn close(app: *App) void {
        if (app.modal != .confirm) app.ask(.quit);
    }
};

fn entry(area: [4]f64, p: V2, d: V2) ?V2 {
    var from = -std.math.inf(f64);
    var to = std.math.inf(f64);
    for (0..2) |i| {
        if (@abs(d[i]) < 1e-9) {
            if (p[i] < area[i] or p[i] > area[i + 2]) return null;
            continue;
        }
        const a = (area[i] - p[i]) / d[i];
        const b = (area[i + 2] - p[i]) / d[i];
        from = @max(from, @min(a, b));
        to = @min(to, @max(a, b));
    }
    if (from > to) return null;
    return p + m.scale2(d, std.math.clamp(0, from, to));
}

fn inside(g: *const k.Mesh, f: m.Frame, face: usize) ?V2 {
    var best: ?V2 = null;
    var size: f64 = 0;
    var it = k.triangles(g);
    while (it.next()) |t| if (t.face == face) {
        var p: [3]V2 = undefined;
        for (&p, t.p) |*q, v| q.* = f.of(v);
        const a = p[1] - p[0];
        const b = p[2] - p[0];
        const s = @abs(a[0] * b[1] - a[1] * b[0]);
        if (s > size) {
            size = s;
            best = m.scale2(p[0] + p[1] + p[2], 1.0 / 3.0);
        }
    };
    return best;
}
