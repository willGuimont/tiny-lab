const std = @import("std");

pub const CanFrame = struct {
    id: u32,
    dlc: u8,
    data: [8]u8,
    is_rtr: bool,
};
