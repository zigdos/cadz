const std = @import("std");
const bz = @import("basicz");
const os = @import("host/web.zig");

pub const System = bz.system.System;
pub const alone = true;
pub const projects = "/projects";
pub const given = "/given";
pub const outgoing = "/given/out";
pub const finish = os.finish;
pub const message = os.message;

const Job = struct { run: *const fn (*anyopaque) void, arg: *anyopaque };
var jobs: std.BoundedArray(Job, 16) = .{};
var sys: System = undefined;
var plain_sleep: @FieldType(System, "sleep") = undefined;
var working = false;
var showing = false;
var next: u64 = 0;
pub var during: ?*const fn () void = null;

pub fn console() void {}
pub fn headless(a: std.mem.Allocator) System {
    return begin(a, "CADZ") catch unreachable;
}
pub fn begin(a: std.mem.Allocator, name: []const u8) !System {
    try os.begin(name);
    bz.picture.memory = a;
    sys = os.get();
    plain_sleep = sys.sleep;
    sys.sleep = sleep;
    sys.gpu = null;
    for ([_][]const u8{ projects, given }) |d| if (sys.kind(sys.ctx, d) != .folder) {
        _ = sys.change(sys.ctx, .make_folder, d, "");
    };
    _ = sys.change(sys.ctx, .set_folder, projects, "");
    return sys;
}
pub fn say(t: []const u8) void {
    std.io.getStdErr().writeAll(t) catch {};
}
pub fn out(t: []const u8) void {
    std.io.getStdOut().writeAll(t) catch {};
}

// A page has one thread: jobs run when the program would wait
pub fn spawn(job: *const fn (*anyopaque) void, arg: *anyopaque) bool {
    jobs.append(.{ .run = job, .arg = arg }) catch return false;
    return true;
}
fn sleep(c: *anyopaque, ms: u32) void {
    if (jobs.len == 0) return plain_sleep(c, ms);
    const job = jobs.orderedRemove(0);
    const was = working;
    working = true;
    next = sys.millis(sys.ctx) + 60;
    job.run(job.arg);
    working = was;
}
export fn cz_tick() void {
    if (!working or showing) return;
    const now = sys.millis(sys.ctx);
    if (now < next) return;
    showing = true;
    defer showing = false;
    (during orelse return)();
    const end = sys.millis(sys.ctx);
    next = end + std.math.clamp(5 * (end - now), 60, 1500);
}

pub fn replace(name: []const u8, data: []const u8) bool {
    return sys.write(sys.ctx, name, data);
}
pub fn ownFolder(a: std.mem.Allocator) ?[]u8 {
    if (sys.kind(sys.ctx, "/cadz") != .folder) _ = sys.change(sys.ctx, .make_folder, "/cadz", "");
    return a.dupe(u8, "/cadz") catch null;
}
pub const FontHead = struct {
    path: []const u8,
    pub fn byte(_: *FontHead, _: usize) u8 {
        return 0;
    }
    pub fn half(_: *FontHead, _: usize) u32 {
        return 0;
    }
    pub fn word(_: *FontHead, _: usize) u32 {
        return 0;
    }
};
pub fn fonts(_: std.mem.Allocator) []const FontHead {
    return &.{};
}
pub const Held = void;
pub fn hold(_: []const u8) ?Held {
    return {};
}
pub fn letGo(_: Held) void {}
pub fn leaveNow() noreturn {
    std.process.exit(0);
}
