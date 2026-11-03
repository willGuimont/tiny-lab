const std = @import("std");
const can = @import("can.zig");

pub fn main(init: std.process.Init) !void {
    // Allocator
    // const allocator = init.gpa;
    _ = init;

    std.debug.print("Hello\n", .{});
}
