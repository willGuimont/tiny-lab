const std = @import("std");

const CanFrame = struct {
    id: u32,
    dlc: u8,
    data: [8]u8,
    is_rtr: bool,
};

pub fn get_bit(bytes: []u8, bit_offset: u32) u8 {
    return std.mem.readPackedInt(u1, bytes, bit_offset, .little);
}

pub fn set_bit(bytes: []u8, bit_offset: u32, bit: u8) void {
    std.mem.writePackedInt(u1, bytes, bit_offset, bit, .little);
}

pub fn unpack_field(comptime T: type, bytes: []u8, bit_offset: u32, endian: std.lang.Endian) T {
    return std.mem.readPackedInt(T, bytes, bit_offset, endian);
}

pub fn pack_field(comptime T: type, bytes: []u8, bit_offset: u32, value: T, endian: std.lang.Endian) void {
    std.mem.writePackedInt(T, bytes, bit_offset, value, endian);
}
