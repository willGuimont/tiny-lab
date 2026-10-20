const std = @import("std");
const tiny_lab = @import("tiny_lab");

const image = tiny_lab.image;
const Pixel = image.Pixel;
const Image = image.Image;

pub fn lineBresenham(x0: i32, y0: i32, x1: i32, y1: i32, color: Pixel, img: *Image) void {
    const dx: i32 = @intCast(@abs(x1 - x0));
    const sx: i32 = if (x0 < x1) 1 else -1;
    const dy: i32 = -@as(i32, @intCast(@abs(y1 - y0)));
    const sy: i32 = if (y0 < y1) 1 else -1;
    var err = dx + dy;

    var x = x0;
    var y = y0;
    while (true) {
        img.set(@intCast(x), @intCast(y), color);
        const e2 = 2 * err;
        if (e2 >= dy) {
            if (x == x1) {
                break;
            }
            err += dy;
            x += sx;
        }
        if (e2 <= dx) {
            if (y == y1) {
                break;
            }
            err += dx;
            y += sy;
        }
    }
}

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    const width = 64;
    const height = 64;

    var img_buffer: [width * height]Pixel = undefined;
    var img = try Image.init(width, height, &img_buffer);
    img.fill(Pixel.black);

    var y: usize = 0;
    while (y < 64) : (y += 2) {
        lineBresenham(0, 0, 63, @intCast(y), Pixel.green, &img);
    }

    try writeTGA(io, img);
    try writePPM(io, img);
}

fn writeTGA(io: std.Io, img: Image) !void {
    const cwd = std.Io.Dir.cwd();

    const file = try cwd.createFile(io, "data/image.tga", .{});
    defer file.close(io);

    var buffer: [1024]u8 = undefined;
    var file_writer = file.writer(io, &buffer);

    try tiny_lab.tga.writeImage(&file_writer.interface, &img);
    try file_writer.interface.flush();
}

fn writePPM(io: std.Io, img: Image) !void {
    const cwd = std.Io.Dir.cwd();

    const file = try cwd.createFile(io, "data/image.ppm", .{});
    defer file.close(io);

    var buffer: [1024]u8 = undefined;
    var file_writer = file.writer(io, &buffer);

    try tiny_lab.netbmp.writeImage(&file_writer.interface, &img);
    try file_writer.interface.flush();
}
