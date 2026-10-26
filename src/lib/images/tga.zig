const std = @import("std");
const image = @import("image.zig");

// Header
const ColorMapType = enum(u8) {
    none = 0,
    present = 1,
    _,
};

const ImageType = enum(u8) {
    no_image = 0,
    color_mapped = 1,
    true_color = 2,
    grayscale = 3,
    rle_color_mapped = 9,
    rle_true_color = 10,
    rle_grayscale = 11,
    huffman_delta = 32,
    huffman_delta_quadtree = 33,
    _,
};

const ColorMapSpec = struct {
    first_entry_index: u16,
    map_len: u16,
    entry_size: u8,
};

const Interleaving = enum(u2) { none = 0, two_way = 1, four_way = 2, eight_way_reserved = 3 };

const ImageDescriptor = struct {
    alpha_depth: u4,
    right_to_left: bool,
    top_to_bottom: bool,
    interleaving: Interleaving,
};

const ImageSpec = struct {
    x_origin: u16,
    y_origin: u16,
    width: u16,
    height: u16,
    pixel_depth: u8,
    image_desc: ImageDescriptor,
};

const Header = struct {
    id_len: u8,
    color_map: ColorMapType,
    image_type: ImageType,
    color_map_spec: ColorMapSpec,
    image_spec: ImageSpec,
};

// Data
pub const ImageData = struct {
    image_id: []const u8 = &.{},
    color_map: []const u8 = &.{},
    image_data: []const u8,
};

// Full image
pub const Image = struct {
    header: Header,
    data: ImageData,
};

fn writeU16Le(writer: *std.Io.Writer, value: u16) !void {
    const bytes: [2]u8 = .{
        @truncate(value),
        @truncate(value >> 8),
    };
    try writer.writeAll(&bytes);
}

fn writeHeader(writer: *std.Io.Writer, header: Header) !void {
    // Image id
    try writer.writeByte(header.id_len);
    try writer.writeByte(@backingInt(header.color_map));
    try writer.writeByte(@backingInt(header.image_type));

    // Color map
    const cms = header.color_map_spec;
    try writeU16Le(writer, cms.first_entry_index);
    try writeU16Le(writer, cms.map_len);
    try writer.writeByte(cms.entry_size);

    // Image spec
    const is = header.image_spec;
    try writeU16Le(writer, is.x_origin);
    try writeU16Le(writer, is.y_origin);
    try writeU16Le(writer, is.width);
    try writeU16Le(writer, is.height);
    try writer.writeByte(is.pixel_depth);

    // Descriptor in one byte
    const d = is.image_desc;
    const descriptor: u8 =
        @as(u8, d.alpha_depth) |
        (@as(u8, @intFromBool(d.right_to_left)) << 4) |
        (@as(u8, @intFromBool(d.top_to_bottom)) << 5) |
        (@as(u8, @backingInt(d.interleaving)) << 6);
    try writer.writeByte(descriptor);
}

fn writeData(comptime P: type, writer: *std.Io.Writer, pixels: []const P) !void {
    switch (P) {
        u8 => try writer.writeAll(pixels),
        // Write in BGR
        image.Pixel => for (pixels) |pixel| {
            try writer.writeAll(&.{
                pixel.b,
                pixel.g,
                pixel.r,
                pixel.a,
            });
        },
        else => @compileError("Unsupported TGA pixel type"),
    }
}

pub fn write(comptime P: type, writer: *std.Io.Writer, width: u16, height: u16, pixels: []const P) !void {
    if (width == 0 or height == 0)
        return error.InvalidDimensions;

    if (pixels.len != @as(usize, width) * @as(usize, height))
        return error.InvalidPixelCount;

    const header: Header = .{
        .id_len = 0,
        .color_map = .none,
        .image_type = switch (P) {
            u8 => .grayscale,
            image.Pixel => .true_color,
            else => @compileError("Unsupported TGA pixel type"),
        },
        .color_map_spec = .{
            .first_entry_index = 0,
            .map_len = 0,
            .entry_size = 0,
        },
        .image_spec = .{
            .x_origin = 0,
            .y_origin = 0,
            .width = width,
            .height = height,
            .pixel_depth = switch (P) {
                u8 => 8,
                image.Pixel => 32,
                else => @compileError("Unsupported TGA pixel type"),
            },
            .image_desc = .{
                .alpha_depth = switch (P) {
                    u8 => 0,
                    image.Pixel => 8,
                    else => @compileError("Unsupported TGA pixel type"),
                },
                .right_to_left = false,
                .top_to_bottom = false,
                .interleaving = .none,
            },
        },
    };

    try writeHeader(writer, header);
    try writeData(P, writer, pixels);
}

pub fn writeImage(comptime I: type, writer: *std.Io.Writer, img: *const I) !void {
    if (img.width > 65535 or img.height > 65535)
        return error.InvalidDimensions;

    const P = @TypeOf(img.pixels[0]);
    try write(
        P,
        writer,
        @intCast(img.width),
        @intCast(img.height),
        img.pixels,
    );
}

fn readPixel(reader: *std.Io.Reader, depth: u8) !image.Pixel {
    if (depth == 8) {
        const v = try reader.takeByte();
        return .{ .r = v, .g = v, .b = v, .a = 255 };
    }

    var color: [4]u8 = .{ 0, 0, 0, 255 };
    try reader.readSliceAll(color[0 .. depth / 8]);

    // Read BGRA
    return .{
        .r = color[2],
        .g = color[1],
        .b = color[0],
        .a = color[3],
    };
}

fn readRle(
    comptime P: type,
    reader: *std.Io.Reader,
    depth: u8,
    pixels: []P,
    width: usize,
    height: usize,
    right_to_left: bool,
    top_to_bottom: bool,
) !void {
    var i: usize = 0;

    while (i < pixels.len) {
        const packet = try reader.takeByte();
        const count: usize = @as(usize, packet & 0x7F) + 1;
        const is_rle = (packet & 0x80) != 0;

        if (count > pixels.len - i)
            return error.InvalidRlePacket;

        if (is_rle) {
            // Repeated packet:
            const pixel = if (P == u8)
                try reader.takeByte()
            else
                try readPixel(reader, depth);

            for (0..count) |_| {
                const index = pixelIndex(i, width, height, right_to_left, top_to_bottom);
                pixels[index] = pixel;
                i += 1;
            }
        } else {
            for (0..count) |_| {
                const index = pixelIndex(i, width, height, right_to_left, top_to_bottom);
                // Literal packet:
                pixels[index] = if (P == u8)
                    try reader.takeByte()
                else
                    try readPixel(reader, depth);
                i += 1;
            }
        }
    }
}

fn pixelIndex(
    i: usize,
    width: usize,
    height: usize,
    right_to_left: bool,
    top_to_bottom: bool,
) usize {
    const src_x = i % width;
    const src_y = i / width;

    const x = if (right_to_left) width - 1 - src_x else src_x;
    const y = if (top_to_bottom) height - 1 - src_y else src_y;

    return y * width + x;
}

fn parseTga(comptime I: type, allocator: std.mem.Allocator, reader: *std.Io.Reader) !I {
    const Slice = @FieldType(I, "pixels");
    const P = @typeInfo(Slice).pointer.child;

    var header: [18]u8 = undefined;
    try reader.readSliceAll(&header);

    const id_len = header[0];
    const color_map_type = header[1];
    const image_type: ImageType = @fromBackingInt(@intCast(header[2]));

    const width = std.mem.readInt(u16, header[12..14], .little);
    const height = std.mem.readInt(u16, header[14..16], .little);
    const depth = header[16];
    const descriptor = header[17];

    if (width == 0 or height == 0)
        return error.InvalidDimensions;

    if (color_map_type != 0)
        return error.UnsupportedColorMap;

    switch (image_type) {
        .grayscale, .rle_grayscale => {
            if ((P != u8 and P != image.Pixel) or depth != 8)
                return error.UnsupportedPixelFormat;
        },
        .true_color, .rle_true_color => {
            if (P != image.Pixel or (depth != 24 and depth != 32))
                return error.UnsupportedPixelFormat;
        },
        else => return error.UnsupportedImageType,
    }

    if (descriptor & 0xC0 != 0)
        return error.UnsupportedInterleaving;

    const right_to_left = (descriptor & 0x10) != 0;
    const top_to_bottom = (descriptor & 0x20) != 0;

    // Discard image ID
    try reader.discardAll(id_len);

    const w: usize = width;
    const h: usize = height;

    const pixels = try allocator.alloc(P, w * h);
    errdefer allocator.free(pixels);

    if (P == image.Pixel) {
        switch (image_type) {
            .rle_true_color, .rle_grayscale => try readRle(P, reader, depth, pixels, w, h, right_to_left, top_to_bottom),
            .true_color, .grayscale => {
                for (0..pixels.len) |i| {
                    const index = pixelIndex(i, width, height, right_to_left, top_to_bottom);
                    pixels[index] = try readPixel(reader, depth);
                }
            },
            else => unreachable,
        }
    } else if (P == u8) {
        if (image_type == .rle_grayscale) {
            try readRle(P, reader, depth, pixels, w, h, right_to_left, top_to_bottom);
        } else {
            for (0..pixels.len) |i| {
                const index = pixelIndex(
                    i,
                    w,
                    h,
                    right_to_left,
                    top_to_bottom,
                );
                pixels[index] = try reader.takeByte();
            }
        }
    } else {
        return error.UnsupportedPixelFormat;
    }

    return .{
        .width = width,
        .height = height,
        .pixels = pixels,
    };
}

pub fn loadImage(comptime I: type, io: std.Io, allocator: std.mem.Allocator, path: []const u8) !I {
    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);

    var buffer: [2048]u8 = undefined;
    var file_reader = file.reader(io, &buffer);
    const reader = &file_reader.interface;

    return parseTga(I, allocator, reader);
}

test "encode 1x1 true-color TGA" {
    var buffer: [22]u8 = undefined;
    var writer: std.Io.Writer = .fixed(&buffer);

    const pixels = [_]image.Pixel{
        .{ .r = 1, .g = 2, .b = 3 },
    };

    try write(image.Pixel, &writer, 1, 1, &pixels);

    const expected = [_]u8{
        // Header
        0, 0, 2, // ID, color map, image type
        0, 0, 0, 0, 0, // Color map specification
        0, 0, 0, 0, // X and Y origin
        1, 0, 1, 0, // Width and height
        32, 0x08, // 32-bit BGRA, bottom-to-top rows

        // Pixel data
        3, // B
        2, // G
        1, // R
        255, // A
    };

    try std.testing.expectEqualSlices(
        u8,
        &expected,
        buffer[0..writer.end],
    );
}

test "decode grayscale and RLE grayscale into u8 or RGBA" {
    inline for (.{ image.ImageGray, image.Image }) |I| {
        for ([_]u8{ 3, 11 }) |image_type| {
            for ([_]u8{ 0, 0x10, 0x20, 0x30 }) |descriptor| {
                var data = [_]u8{
                    0, 0, image_type, 0, 0, 0,          0, 0, 0, 0, 0, 0,
                    2, 0, 2,          0, 8, descriptor, 0, 0, 0, 0, 0,
                };
                const payload: []const u8 = if (image_type == 11)
                    &.{ 0x81, 10, 0x01, 20, 30 }
                else
                    &.{ 10, 10, 20, 30 };
                @memcpy(data[18..][0..payload.len], payload);
                var reader: std.Io.Reader = .fixed(data[0 .. 18 + payload.len]);
                var img = try parseTga(I, std.testing.allocator, &reader);
                defer img.deinit(std.testing.allocator);

                const expected: [4]u8 = switch (descriptor) {
                    0 => .{ 10, 10, 20, 30 },
                    0x10 => .{ 10, 10, 30, 20 },
                    0x20 => .{ 20, 30, 10, 10 },
                    0x30 => .{ 30, 20, 10, 10 },
                    else => unreachable,
                };
                for (img.pixels, expected) |pixel, v| {
                    if (I == image.ImageGray) {
                        try std.testing.expectEqual(v, pixel);
                    } else {
                        try std.testing.expectEqualDeep(image.Pixel{ .r = v, .g = v, .b = v, .a = 255 }, pixel);
                    }
                }
            }
        }
    }
}

test "reject oversized and truncated grayscale RLE packets" {
    inline for (.{ image.ImageGray, image.Image }) |I| {
        const header = [_]u8{ 0, 0, 11, 0, 0, 0, 0, 0, 0, 0, 0, 0, 2, 0, 1, 0, 8, 0 };
        for ([_]u8{ 0x02, 0x82 }) |packet| {
            const data = header ++ [_]u8{packet};
            var reader: std.Io.Reader = .fixed(&data);
            try std.testing.expectError(error.InvalidRlePacket, parseTga(I, std.testing.allocator, &reader));
        }
        for ([_]u8{ 0x01, 0x81 }) |packet| {
            const data = header ++ [_]u8{packet};
            var reader: std.Io.Reader = .fixed(&data);
            try std.testing.expectError(error.EndOfStream, parseTga(I, std.testing.allocator, &reader));
        }
    }
}
