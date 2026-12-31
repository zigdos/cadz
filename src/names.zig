const std = @import("std");
const m = @import("math.zig");
const mem = @import("mem.zig");

var all: std.StringHashMapUnmanaged(void) = .empty;
var lock: mem.Lock = .{};

pub fn keep(text: []const u8) ![]const u8 {
    if (text.len == 0) return "";
    lock.lock();
    defer lock.unlock();
    if (all.getKey(text)) |known| return known;
    const own = try mem.gpa.dupe(u8, text);
    try all.put(mem.gpa, own, {});
    return own;
}

pub const Problem = enum { none, empty, letters, unit, twice };
pub fn check(name: []const u8, others: []const m.Size) Problem {
    if (name.len == 0) return .empty;
    if (!m.starts(name[0])) return .letters;
    for (name) |c| if (!m.continues(c)) return .letters;
    for ([_][]const u8{ "mm", "cm", "in" }) |u| if (std.mem.eql(u8, u, name)) return .unit;
    for (others) |o| if (std.mem.eql(u8, o.name, name)) return .twice;
    return .none;
}

pub const Change = struct { from: []const u8, to: []const u8 };
pub fn renamed(a: std.mem.Allocator, text: []const u8, changes: []const Change) ![]const u8 {
    if (changes.len == 0) return keep(text);
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(a);
    var i: usize = 0;
    while (i < text.len) {
        const from = i;
        if (std.ascii.isDigit(text[i]) or text[i] == '.') {
            while (i < text.len and m.continues(text[i]) or i < text.len and text[i] == '.') i += 1;
        } else if (m.starts(text[i])) {
            while (i < text.len and m.continues(text[i])) i += 1;
            const to = for (changes) |c| {
                if (std.mem.eql(u8, c.from, text[from..i])) break c.to;
            } else text[from..i];
            try out.appendSlice(a, to);
            continue;
        } else i += 1;
        try out.appendSlice(a, text[from..i]);
    }
    return keep(out.items);
}

test renamed {
    const c = [_]Change{ .{ .from = "wall", .to = "w" }, .{ .from = "w", .to = "wall" } };
    try std.testing.expectEqualStrings("2*w + wall/3mm - w2", try renamed(std.testing.allocator, "2*wall + w/3mm - w2", &c));
}
test check {
    const some = [_]m.Size{.{ .name = "wall", .text = "3" }};
    try std.testing.expectEqual(.twice, check("wall", &some));
    try std.testing.expectEqual(.letters, check("2wall", &some));
    try std.testing.expectEqual(.letters, check("wall-2", &some));
    try std.testing.expectEqual(.unit, check("in", &some));
    try std.testing.expectEqual(.none, check("inner_wall2", &some));
}
