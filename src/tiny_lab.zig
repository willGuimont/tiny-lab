const std = @import("std");

// images
pub const image = @import("lib/images/image.zig");
pub const netbmp = @import("lib/images/netpbm.zig");
pub const tga = @import("lib/images/tga.zig");

// math
pub const vector = @import("lib/math/vector.zig");

// meshes
pub const mesh = @import("lib/meshes/mesh.zig");

test {
    std.testing.refAllDecls(@This());
}
