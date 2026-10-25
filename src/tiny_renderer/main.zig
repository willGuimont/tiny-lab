const std = @import("std");
const tiny_lab = @import("tiny_lab");
const drawing = @import("drawing.zig");
const drawing_3d = @import("drawing_3d.zig");
const zgl = @import("zgl.zig");

const rl = @import("raylib");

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
    // Allocator
    const allocator = init.gpa;

    // Load mesh
    var model = try mesh.loadObj(init.io, allocator, "assets/obj/diablo3_pose/diablo3_pose.obj");
    // var model = try mesh.loadObj(init.io, allocator, "assets/obj/african_head/african_head.obj");
    defer model.deinit(allocator);

    // Image
    const width = 512;
    const height = 512;
    const img_buffer = try allocator.alloc(Pixel, width * height);
    defer allocator.free(img_buffer);
    const depth_buffer = try allocator.alloc(f32, width * height);
    defer allocator.free(depth_buffer);

    var target = try zgl.RenderTarget.init(try Image.init(width, height, img_buffer), try ImageF32.init(width, height, depth_buffer));
    target.clear(Pixel.black);

    const depth_out_buffer = try allocator.alloc(u8, width * height);
    defer allocator.free(depth_out_buffer);
    var depth_out = try ImageGray.init(width, height, depth_out_buffer);

    // Raylib
    const screen_width = width * 2;
    const screen_height = height * 2;
    rl.initWindow(screen_width, screen_height, "tiny_renderer");
    defer rl.closeWindow();
    rl.setTargetFPS(1000);

    // Setup rendering
    const theta: f32 = 0;
    var model_mat = zlm.Mat4.identity;
    const view_pos = zlm.vec3(0, 0, 3);
    const view_mat = zlm.Mat4.createLookAt(view_pos, zlm.vec3(0, 0, 0), zlm.vec3(0, 1, 0));
    const proj_mat = zlm.Mat4.createPerspective(zlm.toRadians(45.0), width / height, 0.5, 5);
    const vp_mat = view_mat.mul(proj_mat);
    const mvp_mat = model_mat.mul(vp_mat);
    // var shader: zgl.RandomColorShader = .{ .mvp = mvp };
    var shader: zgl.PhongShader = .{
        .mvp = mvp_mat,
        .model = model_mat,
        .normal_matrix = model_mat.invert().?.transpose(),
        .object_color = zlm.vec3(1, 0, 0),
        .light_color = zlm.vec3(1, 1, 1),
        .light_pos = zlm.vec3(4, 4, 4),
        .view_pos = view_pos,
    };

    const texture = try rl.loadTextureFromImage(.{
        .data = @ptrCast(target.image.pixels.ptr),
        .width = @intCast(target.image.width),
        .height = @intCast(target.image.height),
        .mipmaps = 1,
        .format = .uncompressed_r8g8b8a8,
    });
    defer rl.unloadTexture(texture);

    while (!rl.windowShouldClose()) {
        // Update mat
        // theta += 1 * rl.getFrameTime();
        shader.model = zlm.Mat4.createAngleAxis(zlm.vec3(0, 1, 0), theta);
        shader.mvp = shader.model.mul(vp_mat);
        shader.normal_matrix = shader.model.invert().?.transpose();

        // Draw mesh
        target.clear(Pixel.black);
        drawing_3d.drawMesh(@TypeOf(shader), &shader, &model, &target);
        rl.updateTexture(texture, @ptrCast(target.image.pixels.ptr));

        // Raylib
        rl.beginDrawing();
        rl.drawTexturePro(
            texture,
            .{
                .x = 0,
                .y = @floatFromInt(height),
                .width = @floatFromInt(width),
                .height = -@as(f32, @floatFromInt(height)),
            },
            .{
                .x = 0,
                .y = 0,
                .width = @floatFromInt(screen_width),
                .height = @floatFromInt(screen_height),
            },
            .{ .x = 0, .y = 0 },
            0,
            .white,
        );
        rl.drawFPS(0, 0);
        rl.endDrawing();
    }

    // Write in image
    try std.Io.Dir.cwd().createDirPath(init.io, "data");
    try writeImage(OutputType.TGA, Image, init.io, "data/image.tga", target.image);
    try writeImage(OutputType.Netbmp, Image, init.io, "data/image.ppm", target.image);

    // Remove white background
    for (target.depth.pixels, 0..) |p, i| {
        depth_out.set_idx(i, @intFromFloat(
            @round(std.math.clamp(p, 0.0, 1.0) * 255.0),
        ));
    }
    try writeImage(OutputType.TGA, ImageGray, init.io, "data/depth.tga", depth_out);
    try writeImage(OutputType.Netbmp, ImageGray, init.io, "data/depth.ppm", depth_out);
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
