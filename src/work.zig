const std = @import("std");
const host = @import("host");
const bz = @import("basicz");
const m = @import("math.zig");
const k = @import("kernel.zig");
const doc = @import("doc.zig");
const files = @import("files.zig");
const ui = @import("ui.zig");
const drawing = @import("drawing.zig");
const project = @import("project.zig");
const meshes = @import("meshes.zig");
const Project = project.Project;

pub const Then = enum { leave, stay, save, save_as, extrude, inserted, removed, turned };
pub const Open = struct { name: []u8, adding: bool = false, inserting: bool = false, saved: bool = false, project: ?Project = null, soup: ?meshes.Soup = null, mm: f64 = 0, round: bool = false };
pub const Change = struct { doc: *doc.Doc, draft: doc.Draft, then: Then };
pub const Drawing = union(enum) {
    curves: []k.Curve,
    face: struct { shape: *k.Shape, i: usize, frame: m.Frame },
    view: struct { shape: ?*k.Shape, frame: m.Frame, hidden: bool },
};
pub const Export = struct {
    name: []u8,
    title: [:0]u8,
    project: *const Project,
    shape: ?*k.Shape = null,
    drawing: ?Drawing = null,
    only: ?[]u32 = null,
    separate: bool = false,
    detail: k.Detail,
    unit: usize = 0,
    count: usize = 1,
    left: usize = 0,
};
pub const Save = struct { name: []u8, project: *const Project, changes: u64 };
pub const Clash = struct { a: u32, b: u32, volume: f64 };
pub const Check = struct { project: *const Project, only: []u32, found: std.ArrayListUnmanaged(Clash) = .empty, done: std.atomic.Value(usize) = .init(0), all: usize = 1 };

pub const Work = struct {
    a: std.mem.Allocator,
    sys: bz.system.System,
    job: union(enum) { open: Open, change: Change, @"export": Export, save: Save, check: Check, resize: project.Project.Resizing },
    label: ui.Text = .{},
    problem: ui.Text = .{},
    began: u64,
    stopping: bool = false,
    reached: f32 = 0,
    done: std.atomic.Value(bool) = .init(false),

    pub fn start(w: *Work) void {
        k.begin();
        if (w.job == .change and !w.job.change.draft.long()) return run(w);
        if (w.job == .resize) {
            for (w.job.resize.drafts) |*x| {
                if (x.long()) break;
            } else return run(w);
        }
        w.startAlways();
    }
    pub fn startAlways(w: *Work) void {
        if (!host.spawn(run, w)) run(w);
    }
    pub fn setLabel(w: *Work, t: []const u8) void {
        w.label.set(t);
    }
    pub fn finished(w: *const Work) bool {
        return w.done.load(.acquire);
    }
    pub fn stop(w: *Work) void {
        w.stopping = true;
        k.stop();
    }
    pub fn stoppable(w: *const Work) bool {
        return w.job != .save;
    }
    pub fn stage(w: *const Work) []const u8 {
        return switch (w.job) {
            .save => "Writing the file",
            .check => "Comparing parts",
            .resize => "Updating the parts",
            else => k.progress().stage,
        };
    }
    pub fn progress(w: *Work) ?f32 {
        w.reached = @max(w.reached, switch (w.job) {
            .save => return null,
            .resize => |*r| blk: {
                var sum: f32 = 0;
                for (r.drafts) |*x| sum += x.progress();
                break :blk if (r.drafts.len == 0) 1 else sum / @as(f32, @floatFromInt(r.drafts.len));
            },
            .change => |*c| c.draft.progress(),
            .check => |*c| @as(f32, @floatFromInt(c.done.load(.monotonic))) / @as(f32, @floatFromInt(@max(1, c.all))),
            else => k.progress().done,
        });
        return w.reached;
    }

    fn run(arg: *anyopaque) void {
        const w: *Work = @ptrCast(@alignCast(arg));
        switch (w.job) {
            .open => |*o| w.open(o),
            .change => |*c| c.doc.work(&c.draft),
            .@"export" => |*e| w.write(e) catch |err| w.say("{s}", .{switch (err) {
                error.Kernel => k.problem(),
                error.Nothing => "There is nothing to export",
                error.Loose => "Loose triangles can't be saved as STEP. Choose STL, GLB, OBJ, or X",
                error.CantWrite => "The file can't be written",
                else => "Out of memory",
            }}),
            .save => |*s| w.save(s),
            .resize => |*r| for (r.docs, r.drafts) |d, *x| {
                if (w.stopping) break;
                d.work(x);
            },
            .check => |*c| w.check(c) catch w.say("Out of memory", .{}),
        }
        w.done.store(true, .release);
    }
    fn say(w: *Work, comptime f: []const u8, args: anytype) void {
        w.problem.n = (std.fmt.bufPrint(&w.problem.b, f, args) catch w.problem.b[0..0]).len;
    }
    fn open(w: *Work, o: *Open) void {
        const base = files.base(o.name);
        if (files.foreign(o.name)) return w.say("{s}", .{files.closed});
        if (o.soup) |s| {
            const text = s.text(w.a, o.mm, o.round) catch return w.say("Out of memory", .{});
            defer w.a.free(text);
            o.project = Project.step_file(w.a, base, text) catch |e| return w.say("{s}: {s}", .{ base, if (e == error.Kernel) k.problem() else "Out of memory" });
            return;
        }
        const data = w.sys.read(w.sys.ctx, w.a, o.name) orelse return w.say("Can't read {s}", .{o.name});
        defer w.a.free(data);
        if (meshes.is(o.name)) {
            var near: meshes.Near = .of(w.sys, o.name);
            o.soup = meshes.read(w.a, data, &near) catch |e| return w.say("{s}: {s}", .{ base, meshes.why(e) });
            return;
        }
        o.project = (if (files.has(o.name, ".cadz")) Project.load(w.a, data) else Project.step_file(w.a, base, data)) catch |e| return switch (e) {
            error.Newer => w.say("This file is from a newer CADZ", .{}),
            error.OutOfMemory => w.say("Out of memory", .{}),
            error.Kernel => w.say("{s}: {s}", .{ base, k.problem() }),
            else => w.say("This is not a CADZ file, or it is damaged", .{}),
        };
    }
    fn write(w: *Work, e: *Export) !void {
        if (e.drawing) |*d| {
            var c: k.Curves = .{ .a = w.a };
            defer c.deinit();
            switch (d.*) {
                .curves => |all| try c.list.appendSlice(w.a, all),
                .face => |f| try f.shape.faceCurves(f.i, f.frame, &c),
                .view => |v| {
                    const s = if (v.shape) |s| s.keep() else try e.project.flat(w.a, e.only);
                    defer s.drop();
                    try s.viewCurves(v.frame, v.hidden, &c);
                },
            }
            return w.put(e.name, if (files.has(e.name, ".svg")) try drawing.toSvg(w.a, &c) else try drawing.toDxf(w.a, &c));
        }
        if (meshes.Format.ofName(e.name)) |to| if (to != .stl) return w.writeMeshes(e, to);
        const stl = files.has(e.name, ".stl");
        if (e.shape) |s| return w.put(e.name, if (stl) try s.toStl(w.a, e.detail) else try s.toStep(w.a, e.title));
        if (e.separate) return w.writeEach(e, stl);
        if (!stl) return w.put(e.name, try e.project.toStep(w.a, e.title, e.only, &e.left));
        const s = try e.project.flat(w.a, e.only);
        defer s.drop();
        return w.put(e.name, try s.toStl(w.a, e.detail));
    }
    fn writeMeshes(w: *Work, e: *Export, to: meshes.Format) !void {
        const p = e.project;
        if (!e.separate) {
            var out: meshes.Writer = .init(w.a, to, e.unit, e.detail);
            defer out.deinit();
            if (e.shape) |s| try out.add(s, .{}, e.title) else try meshes.addAll(&out, p, e.only);
            return w.putAll(&out, to, e.name);
        }
        e.count = 0;
        for (p.state.parts, 0..) |q, n| {
            const file = try ownName(p, w.a, e.name, e.only, n) orelse continue;
            defer w.a.free(file);
            const s = try project.painted(w.a, p.of(q.id).solid().?, q.material);
            defer s.drop();
            var out: meshes.Writer = .init(w.a, to, e.unit, e.detail);
            defer out.deinit();
            try out.add(s, .{}, q.name);
            try w.putAll(&out, to, file);
            if (w.stopping) return;
            e.count += 1;
        }
        if (e.count == 0) return error.Nothing;
    }
    fn putAll(w: *Work, out: *meshes.Writer, to: meshes.Format, name: []const u8) !void {
        const base = files.base(name);
        const list = try out.files(to, files.stem(name));
        for (list, 0..) |f, i| {
            const full = if (i == 0) try w.a.dupe(u8, name) else try std.mem.concat(w.a, u8, &.{ name[0 .. name.len - base.len], f.name });
            defer w.a.free(full);
            if (!w.stopping and !host.replace(full, f.data)) return error.CantWrite;
        }
    }
    fn writeEach(w: *Work, e: *Export, stl: bool) !void {
        const p = e.project;
        e.count = 0;
        for (p.state.parts, 0..) |q, n| {
            const file = try ownName(p, w.a, e.name, e.only, n) orelse continue;
            defer w.a.free(file);
            const solid = p.of(q.id).solid().?;
            const s = try project.painted(w.a, solid, q.material);
            defer s.drop();
            const title = try w.a.dupeZ(u8, q.name);
            defer w.a.free(title);
            if (!stl and s.loose() != null) {
                e.left += 1;
                continue;
            }
            try w.put(file, if (stl) try s.toStl(w.a, e.detail) else try s.toStep(w.a, title));
            if (w.stopping) return;
            e.count += 1;
        }
        if (e.count == 0) return error.Nothing;
    }
    pub fn ownName(p: *const Project, a: std.mem.Allocator, name: []const u8, only: ?[]const u32, n: usize) !?[]u8 {
        const q = p.state.parts[n];
        for (p.state.items) |i| {
            if (i.part == q.id and (if (only) |o| std.mem.indexOfScalar(u32, o, i.id) != null else !i.hidden)) break;
        } else return null;
        if (p.of(q.id).solid() == null) return null;
        const end = std.mem.lastIndexOfScalar(u8, name, '.') orelse name.len;
        var same: usize = 1;
        for (p.state.parts[0..n]) |o| same += @intFromBool(std.ascii.eqlIgnoreCase(o.name, q.name));
        const file = if (same == 1) try std.fmt.allocPrint(a, "{s} {s}{s}", .{ name[0..end], q.name, name[end..] }) else try std.fmt.allocPrint(a, "{s} {s} ({d}){s}", .{ name[0..end], q.name, same, name[end..] });
        for (file[end..]) |*c| if (std.mem.indexOfScalar(u8, "/\\:*?\"<>|", c.*) != null) {
            c.* = '_';
        };
        return file;
    }
    fn put(w: *Work, name: []const u8, data: []u8) !void {
        defer w.a.free(data);
        if (!w.stopping and !host.replace(name, data)) return error.CantWrite;
    }
    fn save(w: *Work, s: *Save) void {
        const text = s.project.save(w.a) catch return w.say("Out of memory", .{});
        defer w.a.free(text);
        if (!host.replace(s.name, text)) w.say("Can't write {s}", .{s.name});
    }
    fn check(w: *Work, c: *Check) !void {
        const p = c.project;
        const Box = struct { lo: m.V3, hi: m.V3 };
        const boxes = try w.a.alloc(?Box, p.state.items.len);
        defer w.a.free(boxes);
        for (boxes, p.state.items) |*b, i| {
            b.* = null;
            if (i.hidden) continue;
            const g = (p.of(i.part).solid() orelse continue).mesh() catch continue;
            const mid = i.at.at(m.scale(@as(m.V3, g.lo) + @as(m.V3, g.hi), 0.5));
            const half = m.scale(@as(m.V3, g.hi) - @as(m.V3, g.lo), 0.5);
            var r: m.V3 = undefined;
            for (0..3) |n| {
                var e: m.V3 = .{ 0, 0, 0 };
                e[n] = 1;
                r[n] = @reduce(.Add, @abs(i.at.back(e)) * half);
            }
            b.* = .{ .lo = mid - r, .hi = mid + r };
        }
        for ([_]bool{ true, false }) |counting| {
            if (counting) c.all = 0;
            for (p.state.items, boxes, 0..) |x, bx, n| for (p.state.items[n + 1 ..], boxes[n + 1 ..]) |y, by| {
                const s = bx orelse continue;
                const t = by orelse continue;
                if (c.only.len > 0 and std.mem.indexOfScalar(u32, c.only, x.id) == null and std.mem.indexOfScalar(u32, c.only, y.id) == null) continue;
                if (@reduce(.Min, @min(s.hi, t.hi) - @max(s.lo, t.lo)) < 1e-4) continue;
                if (counting) {
                    c.all += 1;
                    continue;
                }
                if (w.stopping) return;
                const v = p.of(x.part).solid().?.overlap(x.at, p.of(y.part).solid().?, y.at);
                if (v > 1e-3) try c.found.append(w.a, .{ .a = x.id, .b = y.id, .volume = v });
                _ = c.done.fetchAdd(1, .monotonic);
            };
        }
        std.sort.block(Clash, c.found.items, {}, struct {
            fn more(_: void, x: Clash, y: Clash) bool {
                return x.volume > y.volume;
            }
        }.more);
    }
};
