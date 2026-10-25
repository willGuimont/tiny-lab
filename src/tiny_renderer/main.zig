const std = @import("std");
const tiny_lab = @import("tiny_lab");
const drawing = @import("drawing.zig");
const drawing_3d = @import("drawing_3d.zig");
const zgl = @import("zgl.zig");

const Image = image.Image;
const ImageGray = image.ImageGray;
const ImageF32 = image.ImageF32;
const Pixel = image.Pixel;
const image = tiny_lab.image;
const mesh = tiny_lab.mesh;
const zlm = tiny_lab.zlm.as(f32);

const OutputType = enum {
    Netbmp,
    TGA,
};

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
    // var model = try mesh.loadObj(io, allocator, "assets/obj/african_head/african_head.obj");
    defer model.deinit(allocator);

    // Image
    const width = 1024;
    const height = 1024;
    const img_buffer = try allocator.alloc(Pixel, width * height);
    defer allocator.free(img_buffer);
    const depth_buffer = try allocator.alloc(f32, width * height);
    defer allocator.free(depth_buffer);

    var target = try zgl.RenderTarget.init(try Image.init(width, height, img_buffer), try ImageF32.init(width, height, depth_buffer));
    target.clear(Pixel.black);

    const depth_out_buffer = try allocator.alloc(u8, width * height);
    defer allocator.free(depth_out_buffer);
    var depth_out = try ImageGray.init(width, height, depth_out_buffer);

    // Wireframe mesh
    const model_mat = zlm.Mat4.createTranslation(zlm.vec3(0, 0, 0)).mul(zlm.Mat4.createAngleAxis(zlm.vec3(0, 1, 0), 0));
    const view_pos = zlm.vec3(0, 0, 3);
    const view_mat = zlm.Mat4.createLookAt(view_pos, zlm.vec3(0, 0, 0), zlm.vec3(0, 1, 0));
    // const view_mat = zlm.Mat4.createTranslationXYZ(0, -0.05, -2.75);
    const proj_mat = zlm.Mat4.createPerspective(zlm.toRadians(45.0), width / height, 0.5, 5);
    // const proj_mat = zlm.Mat4.createOrthogonal(-1, 1, -1, 1, 1, 5);
    const mvp = model_mat.mul(view_mat.mul(proj_mat));
    // drawing_3d.drawRandomColorTriangles(&model, mvp, &img, &depth, rand);
    const shader: zgl.PhongShader = .{
        .mvp = mvp,
        .model = model_mat,
        .object_color = zlm.vec3(1, 0, 0),
        .light_color = zlm.vec3(1, 1, 1),
        .light_pos = zlm.vec3(4, 4, 4),
        .view_pos = view_pos,
    };
    // const shader: zgl.RandomColorShader = .{ .mvp = mvp };
    drawing_3d.drawMesh(@TypeOf(shader), &shader, &model, &target);

    // Triangle
    // drawing.triangleScanline(100, 100, 400, 900, 200, 900, Pixel.green, &img);
    // drawing.triangleBBox(500, 100, 800, 900, 400, 900, Pixel.green, &img);
    // drawing.triangleBBoxGrayscale(500, 100, 1000, 900, 24, 900, 0, 255, 127, &img);
    // drawing.triangleBBoxColor(500, 100, 1000, 900, 24, 900, Pixel.red, Pixel.green, Pixel.blue, &img);

    // Write in image
    try std.Io.Dir.cwd().createDirPath(io, "data");
    try writeImage(OutputType.TGA, Image, io, "data/image.tga", target.image);
    try writeImage(OutputType.Netbmp, Image, io, "data/image.ppm", target.image);

    // Remove white background
    for (target.depth.pixels, 0..) |p, i| {
        depth_out.set_idx(i, @intFromFloat(
            @round(std.math.clamp(p, 0.0, 1.0) * 255.0),
        ));
    }
    try writeImage(OutputType.TGA, ImageGray, io, "data/depth.tga", depth_out);
    try writeImage(OutputType.Netbmp, ImageGray, io, "data/depth.ppm", depth_out);
}

fn writeImage(comptime T: OutputType, comptime I: type, io: std.Io, path: []const u8, img: I) !void {
    const cwd = std.Io.Dir.cwd();

    const file = try cwd.createFile(io, path, .{});
    defer file.close(io);

    var buffer: [1024]u8 = undefined;
    var file_writer = file.writer(io, &buffer);

    switch (T) {
        OutputType.Netbmp => try tiny_lab.netbmp.writeImage(I, &file_writer.interface, &img),
        OutputType.TGA => try tiny_lab.tga.writeImage(I, &file_writer.interface, &img),
    }

    try file_writer.interface.flush();
}
