const std = @import("std");
const images = @import("images.zig");

const Pixel = images.Pixel;
const Image = images.Image;

pub const FileType = enum {
    P1, // ASCII bitmap
    P2, // ASCII grayscale
    P3, // ASCII RGB
    P4, // Binary bitmap
    P5, // Binary grayscale
    P6, // Binary RGB

    pub fn fromString(s: []const u8) ?FileType {
        return std.meta.stringToEnum(FileType, s);
    }

    pub fn toString(self: FileType) []const u8 {
        return @tagName(self);
    }

    pub fn extension(self: FileType) []const u8 {
        return switch (self) {
            .P1, .P4 => ".pbm",
            .P2, .P5 => ".pgm",
            .P3, .P6 => ".ppm",
        };
    }

    pub fn isBinary(self: FileType) bool {
        return switch (self) {
            .P1, .P2, .P3 => false,
            .P4, .P5, .P6 => true,
        };
    }

    pub fn channelCount(self: FileType) u8 {
        return switch (self) {
            .P1, .P2, .P4, .P5 => 1,
            .P3, .P6 => 3,
        };
    }

    pub fn isBitmap(self: FileType) bool {
        return self == .P1 or self == .P4;
    }
};

pub fn writeImage(comptime I: type, writer: *std.Io.Writer, img: *const I) !void {
    const P = @TypeOf(img.pixels[0]);
    const magic = switch (P) {
        u8 => FileType.P5,
        Pixel => FileType.P6,
        else => @compileError("Expected grayscale or RGB pixels"),
    };

    try writer.print("{s}\n{d} {d}\n255\n", .{
        magic.toString(), img.width, img.height,
    });

    for (0..img.height) |row| {
        const y = img.height - 1 - row;
        const start = y * img.width;
        const pixels = img.pixels[start .. start + img.width];

        if (P == u8) {
            try writer.writeAll(pixels);
        } else {
            for (pixels) |pixel| {
                try writer.writeAll(&.{ pixel.r, pixel.g, pixel.b });
            }
        }
    }
}

test "encode 1x1 RGB PPM" {
    var buffer: [14]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);

    var pixels = [_]Pixel{
        .{ .r = 1, .g = 2, .b = 3 },
    };
    const img = try Image.init(1, 1, &pixels);

    try writeImage(Image, &writer, &img);

    try std.testing.expectEqualSlices(
        u8,
        "P6\n1 1\n255\n\x01\x02\x03",
        buffer[0..writer.end],
    );
}
