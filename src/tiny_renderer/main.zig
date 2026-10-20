const std = @import("std");
const tiny_lab = @import("tiny_lab");
const drawing = @import("drawing.zig");

const image = tiny_lab.image;
const mesh = tiny_lab.mesh;
const Pixel = image.Pixel;
const Image = image.Image;

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    // Allocator
    const allocator = init.gpa;

    // Random setup
    var seed: u64 = undefined;
    io.random(std.mem.asBytes(&seed));
    var prng = std.Random.DefaultPrng.init(seed);
    const rand = prng.random();

    // Load mesh
    var model = try mesh.loadObj(io, allocator, "assets/obj/diablo3_pose/diablo3_pose.obj");
    defer model.deinit(allocator);

    // Image
    const width = 64;
    const height = 64;
    var img_buffer: [width * height]Pixel = undefined;
    var img = try Image.init(width, height, &img_buffer);
    img.fill(Pixel.black);

    // Random line benchmark
    for (1..(1 << 8)) |_| {
        const x0 = rand.intRangeAtMost(i32, 0, width - 1);
        const x1 = rand.intRangeAtMost(i32, 0, width - 1);
        const y0 = rand.intRangeAtMost(i32, 0, height - 1);
        const y1 = rand.intRangeAtMost(i32, 0, height - 1);
        const r = rand.int(u8);
        const g = rand.int(u8);
        const b = rand.int(u8);

        drawing.lineBresenhamFaster(x0, y0, x1, y1, .{ .r = r, .g = g, .b = b }, &img);
    }

    // Write in image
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
