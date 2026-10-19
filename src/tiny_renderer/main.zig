const std = @import("std");
const tiny_lab = @import("tiny_lab");
const image = tiny_lab.image;
const Pixel = image.Pixel;

pub fn main(init: std.process.Init) !void {
    const width = 100;
    const height = 100;
    var img_buffer: [width * height]image.Pixel = undefined;
    var img = try image.Image.init(width, height, &img_buffer);

    for (0..100) |x| {
        for (0..100) |y| {
            var c: Pixel = Pixel.black;
            if (x % 2 == 0) {
                c.r = 255;
            }
            if (y % 3 == 0) {
                c.g = 255;
            }
            if (x % 2 == 0 and y % 3 == 0) {
                c.b = 255;
            }
            img.set(x, y, c);
        }
    }

    const cwd = std.Io.Dir.cwd();
    const file = try cwd.createFile(init.io, "data/image.tga", .{});
    defer file.close(init.io);

    var buffer: [1024]u8 = undefined;
    var file_writer = file.writer(init.io, &buffer);
    const writer = &file_writer.interface;

    try tiny_lab.tga.writeImage(writer, &img);
    try writer.flush();

    const ppm_file = try cwd.createFile(init.io, "data/image.ppm", .{});
    defer ppm_file.close(init.io);

    var ppm_buffer: [1024]u8 = undefined;
    var ppm_writer = ppm_file.writer(init.io, &ppm_buffer);
    try tiny_lab.netbmp.writeImage(&ppm_writer.interface, &img);
    try ppm_writer.interface.flush();
}
