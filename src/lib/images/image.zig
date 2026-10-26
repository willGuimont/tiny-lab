const std = @import("std");
const zlm = @import("../math/zlm.zig").as(f32);

pub const Pixel = extern struct {
    pub const Self = @This();

    r: u8,
    g: u8,
    b: u8,
    a: u8 = 255,

    pub const black: Pixel = .{ .r = 0, .g = 0, .b = 0 };
    pub const white: Pixel = .{ .r = 255, .g = 255, .b = 255 };
    pub const red: Pixel = .{ .r = 255, .g = 0, .b = 0 };
    pub const green: Pixel = .{ .r = 0, .g = 255, .b = 0 };
    pub const blue: Pixel = .{ .r = 0, .g = 0, .b = 255 };
    pub const yellow: Pixel = .{ .r = 255, .g = 200, .b = 0 };
    pub const transparent: Pixel = .{ .r = 0, .g = 0, .b = 0, .a = 0 };

    pub fn asVec3(self: *const Self) zlm.Vec3 {
        return zlm.vec3(@floatFromInt(self.r), @floatFromInt(self.g), @floatFromInt(self.b));
    }

    pub fn asVec4(self: *const Self) zlm.Vec4 {
        return zlm.vec4(@floatFromInt(self.r), @floatFromInt(self.g), @floatFromInt(self.b), @floatFromInt(self.a));
    }
};

pub const Image = ImageOf(Pixel);
pub const ImageGray = ImageOf(u8);
pub const ImageF32 = ImageOf(f32);

pub fn ImageOf(comptime P: type) type {
    return struct {
        const Self = @This();

        width: usize,
        height: usize,
        pixels: []P,

        pub fn init(
            width: usize,
            height: usize,
            pixels: []P,
        ) !Self {
            if (width == 0 or height == 0)
                return error.InvalidDimensions;

            const count = try std.math.mul(usize, width, height);

            if (pixels.len != count)
                return error.InvalidPixelCount;

            return .{
                .width = width,
                .height = height,
                .pixels = pixels,
            };
        }

        pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
            allocator.free(self.pixels);
            self.* = undefined;
        }

        pub fn index(self: *const Self, x: usize, y: usize) usize {
            std.debug.assert(x < self.width);
            std.debug.assert(y < self.height);

            return y * self.width + x;
        }

        pub fn get(self: *const Self, x: usize, y: usize) P {
            return self.pixels[self.index(x, y)];
        }

        pub fn get_idx(self: *const Self, idx: usize) P {
            return self.pixels[idx];
        }

        pub fn set(self: *Self, x: usize, y: usize, pixel: P) void {
            self.pixels[self.index(x, y)] = pixel;
        }

        pub fn set_idx(self: *Self, idx: usize, pixel: P) void {
            self.pixels[idx] = pixel;
        }

        pub fn at(self: *Self, x: usize, y: usize) *P {
            return &self.pixels[self.index(x, y)];
        }

        pub fn at_idx(self: *Self, idx: usize) *P {
            return &self.pixels[idx];
        }

        pub fn row(self: *Self, y: usize) []P {
            std.debug.assert(y < self.height);

            const start = y * self.width;
            return self.pixels[start .. start + self.width];
        }

        pub fn fill(self: *Self, pixel: P) void {
            @memset(self.pixels, pixel);
        }
    };
}

test "image indexing" {
    var buffer: [12]Pixel = undefined;
    var img = try Image.init(4, 3, &buffer);

    img.fill(Pixel.black);
    img.set(2, 1, .{ .r = 255, .g = 0, .b = 0 });

    try std.testing.expectEqual(@as(usize, 6), img.index(2, 1));
    try std.testing.expectEqual(@as(u8, 255), buffer[6].r);
    try std.testing.expectEqual(@as(u8, 255), img.get(2, 1).r);
}
