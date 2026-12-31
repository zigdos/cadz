const std = @import("std");
const host = @import("host");

pub const Found = struct { path: []const u8, name: []const u8 };
var arena: std.heap.ArenaAllocator = .init(@import("mem.zig").gpa);
var known: ?[]const Found = null;

pub fn all() []const Found {
    if (known) |l| return l;
    const a = arena.allocator();
    var out: std.ArrayListUnmanaged(Found) = .empty;
    for (host.fonts(a)) |f| {
        var b = f;
        const name = nameIn(a, &b) orelse continue;
        out.append(a, .{ .path = f.path, .name = name }) catch break;
    }
    std.sort.block(Found, out.items, {}, struct {
        fn less(_: void, p: Found, q: Found) bool {
            return std.ascii.lessThanIgnoreCase(p.name, q.name);
        }
    }.less);
    var n: usize = 0;
    for (out.items) |f| if (n == 0 or !std.ascii.eqlIgnoreCase(out.items[n - 1].name, f.name)) {
        out.items[n] = f;
        n += 1;
    };
    known = out.items[0..n];
    return known.?;
}
pub fn find(name: []const u8) ?Found {
    for (all()) |f| if (std.mem.eql(u8, f.name, name)) return f;
    return null;
}
fn nameIn(a: std.mem.Allocator, r: *host.FontHead) ?[]const u8 {
    const top = r.word(0);
    if (top != 0x00010000 and top != 0x74727565) return null;
    var names: usize = 0;
    var drawn = false;
    for (0..@min(64, r.half(4))) |i| {
        const at = 12 + i * 16;
        const tag = r.word(at);
        if (tag == 0x676C7966) drawn = true;
        if (tag == 0x6E616D65) names = r.word(at + 8);
    }
    if (!drawn or names == 0) return null;
    const texts = names + r.half(names + 4);
    var best: u32 = 0;
    var out: ?[]const u8 = null;
    for (0..@min(400, r.half(names + 2))) |i| {
        const at = names + 6 + i * 12;
        if (r.half(at + 6) != 4) continue;
        const wide = r.half(at) == 3;
        const good: u32 = if (wide and r.half(at + 4) == 0x409) 3 else if (wide) 1 else 2;
        if (good <= best) continue;
        const from = texts + r.half(at + 10);
        const step: usize = if (r.half(at) == 1) 1 else 2;
        var t: std.ArrayListUnmanaged(u8) = .empty;
        for (0..@min(120, r.half(at + 8)) / step) |j| {
            const c: u21 = if (step == 1) r.byte(from + j) else @intCast(r.half(from + j * 2));
            if (c < 32 or c >= 0xD800 and c < 0xE000 or step == 1 and c > 126) continue;
            var b: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(c, &b) catch continue;
            t.appendSlice(a, b[0..n]) catch return null;
        }
        if (t.items.len == 0) continue;
        best = good;
        out = t.items;
    }
    return out;
}
