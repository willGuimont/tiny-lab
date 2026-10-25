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
                .alpha_depth = 8,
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
