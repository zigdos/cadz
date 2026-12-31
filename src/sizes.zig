const std = @import("std");
const m = @import("math.zig");
const ui = @import("ui.zig");
const names = @import("names.zig");
const App = @import("app.zig").App;
const theme = ui.theme;

const Row = struct { was: []const u8 = "", name: ui.Text = .{}, text: ui.Text = .{} };
pub const Sizes = struct {
    rows: std.ArrayListUnmanaged(Row) = .empty,
    problem: ui.Text = .{},

    pub fn init(app: *App) !Sizes {
        var q: Sizes = .{};
        errdefer q.rows.deinit(app.a);
        for (app.project.state.sizes) |x| {
            var r: Row = .{ .was = x.name };
            r.name.set(x.name);
            r.text.set(x.text);
            try q.rows.append(app.a, r);
        }
        if (q.rows.items.len == 0) try q.rows.append(app.a, .{});
        return q;
    }
    pub fn deinit(q: *Sizes, a: std.mem.Allocator) void {
        q.rows.deinit(a);
    }
    fn blank(r: *const Row) bool {
        return r.name.n == 0 and r.text.n == 0;
    }
    fn list(q: *const Sizes, a: std.mem.Allocator) ![]m.Size {
        var all: std.ArrayListUnmanaged(m.Size) = .empty;
        for (q.rows.items) |*r| if (!blank(r)) try all.append(a, .{ .name = r.name.get(), .text = r.text.get() });
        return all.toOwnedSlice(a);
    }
    fn has(q: *const Sizes, name: []const u8) bool {
        for (q.rows.items) |*r| if (std.mem.eql(u8, r.name.get(), name)) return true;
        return false;
    }
    pub fn finish(q: *Sizes, app: *App) void {
        var changes: std.ArrayListUnmanaged(names.Change) = .empty;
        defer changes.deinit(app.a);
        for (q.rows.items) |*r| if (r.was.len > 0 and r.name.n > 0 and !q.has(r.was))
            changes.append(app.a, .{ .from = r.was, .to = r.name.get() }) catch return;
        for (q.rows.items) |*r| {
            const text = names.renamed(app.a, r.text.get(), changes.items) catch return;
            if (text.len <= r.text.b.len) r.text.set(text);
        }
        const all = q.list(app.a) catch return;
        defer app.a.free(all);
        q.problem.n = 0;
        for (all, 0..) |x, i| {
            const why: []const u8 = switch (names.check(x.name, all[0..i])) {
                .none => if (m.evaluate(x.text, all) == null) "can't be worked out. Use numbers, + - * /, and the names above" else continue,
                .empty => "A size has no name",
                .letters => "can't be a name. Use letters, digits, and _",
                .unit => "is a unit. Choose another name",
                .twice => "is there twice",
            };
            q.problem.n = (std.fmt.bufPrint(&q.problem.b, "{s}{s}{s}", .{ x.name, if (x.name.len > 0) " " else "", why }) catch "").len;
            return;
        }
        app.resize(all, changes.items);
    }
    pub fn panel(q: *Sizes, app: *App, p: *App.Panel) void {
        const u = &app.ui;
        const s = u.s;
        p.title("Named sizes");
        p.note("Type a name in any field, also in a formula: wall*2 + 1. When a size changes here, everything made with it follows.");
        const all = q.list(app.a) catch return;
        defer app.a.free(all);
        var gone: ?usize = null;
        for (q.rows.items, 0..) |*r, i| {
            const z = p.row(28);
            p.y -= 3 * s;
            const id: u32 = @intCast(1500 + i * 2);
            _ = u.textField(id, .{ .x = z.x, .y = z.y, .w = 84 * s, .h = z.h }, &r.name);
            _ = u.textField(id + 1, .{ .x = z.x + 88 * s, .y = z.y, .w = 88 * s, .h = z.h }, &r.text);
            var b: [40]u8 = undefined;
            const plain = m.number(r.text.get()) != null and std.mem.indexOfNone(u8, r.text.get(), "0123456789. ") == null;
            const v = m.evaluate(r.text.get(), all);
            if (!plain and r.text.n > 0) u.c.textIn(.{ .x = z.x + 180 * s, .y = z.y, .w = z.w - 202 * s, .h = z.h }, 13 * s, if (v) |x| m.show(&b, x.v) else "?", if (v == null) theme.orange else theme.dim);
            const x: ui.Rect = .{ .x = z.x + z.w - 20 * s, .y = z.y + 4 * s, .w = 20 * s, .h = 20 * s };
            ui.icon(&u.c, .trash, x.x + 2 * s, x.y + 2 * s, 16 * s, if (u.over(x)) theme.text else theme.dim);
            if (u.clicked(x)) gone = i;
        }
        if (gone) |i| {
            _ = q.rows.orderedRemove(i);
            u.focus = 0;
        }
        p.y += 3 * s;
        if (q.rows.items.len < 40) if (u.button(p.row(28), "Add a size", .plain)) {
            q.rows.append(app.a, .{}) catch return;
            u.want = @intCast(1500 + (q.rows.items.len - 1) * 2);
        };
        if (q.problem.n > 0) p.wrapped(q.problem.get(), theme.orange);
        p.okCancel("OK");
    }
};
