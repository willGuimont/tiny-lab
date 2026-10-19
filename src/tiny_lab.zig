const std = @import("std");

pub const image = @import("lib/images/image.zig");
pub const tga = @import("lib/images/tga.zig");
pub const netbmp = @import("lib/images/netpbm.zig");

test {
    std.testing.refAllDecls(@This());
}
