const std = @import("std");
const tiny_lab = @import("tiny_lab");
const drawing = @import("drawing.zig");
const drawing_3d = @import("drawing_3d.zig");

const Image = image.Image;
const Pixel = image.Pixel;
const image = tiny_lab.image;
const mesh = tiny_lab.mesh;
const zlm = tiny_lab.zlm.as(f32);

pub fn main(init: std.process.Init) !void {
    const io = init.io;

    // Allocator
    const allocator = init.gpa;

    // Random setup
    // var seed: u64 = undefined;
    // io.random(std.mem.asBytes(&seed));
    // var prng = std.Random.DefaultPrng.init(seed);
    // const rand = prng.random();

    // Load mesh
    var model = try mesh.loadObj(io, allocator, "assets/obj/diablo3_pose/diablo3_pose.obj");
    defer model.deinit(allocator);

    // Image
    const width = 1024;
    const height = 1024;
    var img_buffer: [width * height]Pixel = undefined;
    var img = try Image.init(width, height, &img_buffer);
    img.fill(Pixel.black);

    // Wireframe mesh
    // const model_mat = zlm.Mat4.createTranslation(zlm.vec3(0, 0, 0)).mul(zlm.Mat4.createAngleAxis(zlm.vec3(0, 0, 1), 0.0));
    // const view_mat = zlm.Mat4.createTranslationXYZ(0, -0.05, -2.75);
    // const proj_mat = zlm.Mat4.createPerspective(zlm.toRadians(45.0), width / height, 0.1, 100);
    // const mvp = model_mat.mul(view_mat.mul(proj_mat));
    // drawing_3d.drawRandomColorTriangles(&model, mvp, &img, rand);

    // Triangle
    // drawing.triangleScanline(100, 100, 400, 900, 200, 900, Pixel.green, &img);
    // drawing.triangleBBox(500, 100, 800, 900, 400, 900, Pixel.green, &img);
    // drawing.triangleBBoxGrayscale(500, 100, 1000, 900, 24, 900, 0, 255, 127, &img);
    drawing.triangleBBoxColor(500, 100, 1000, 900, 24, 900, Pixel.red, Pixel.green, Pixel.blue, &img);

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
