const std = @import("std");
const builtin = @import("builtin");
const tiny_lab = @import("tiny_lab");
const drawing = @import("drawing.zig");
const drawing_3d = @import("drawing_3d.zig");
const zgl = @import("zgl.zig");

const rl = @import("raylib");

const images = tiny_lab.images;
const meshes = tiny_lab.meshes;
const zlm = tiny_lab.zlm.as(f32);

const Image = images.Image;
const ImageGray = images.ImageGray;
const ImageF32 = images.ImageF32;
const Pixel = images.Pixel;
const Mesh = meshes.Mesh;

const OutputType = enum {
    Netbmp,
    TGA,
};

const Model = struct {
    const Self = @This();

    mesh: Mesh,
    diffuse: Image,
    specular: Image,
    normal: Image,

    pub fn load(comptime name: []const u8, allocator: std.mem.Allocator, io: std.Io) !Self {
        const model_path = "assets/obj/" ++ name;
        var model = try meshes.loadObj(io, allocator, model_path ++ ".obj");
        errdefer model.deinit(allocator);
        var diffuse = try tiny_lab.tga.loadImage(Image, io, allocator, model_path ++ "_diffuse.tga");
        errdefer diffuse.deinit(allocator);
        var specular = try tiny_lab.tga.loadImage(Image, io, allocator, model_path ++ "_spec.tga");
        errdefer specular.deinit(allocator);
        var normal = try tiny_lab.tga.loadImage(Image, io, allocator, model_path ++ "_nm_tangent.tga");
        errdefer normal.deinit(allocator);

        return .{
            .mesh = model,
            .diffuse = diffuse,
            .specular = specular,
            .normal = normal,
        };
    }

    pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        self.mesh.deinit(allocator);
        self.diffuse.deinit(allocator);
        self.specular.deinit(allocator);
        self.normal.deinit(allocator);
        self.* = undefined;
    }
};

pub fn main(init: std.process.Init) !void {
    // Allocator
    const allocator = init.gpa;

    // Load models
    const model_names = [_][]const u8{
        // "african_head/african_head",
        // "african_head/african_head_eye_inner",
        // "african_head/african_head_eye_outer",
        "diablo3_pose/diablo3_pose",
        "floor",
    };

    var models: [model_names.len]Model = undefined;
    var loaded: usize = 0;
    defer {
        for (models[0..loaded]) |*model| model.deinit(allocator);
    }
    var max_vertices: usize = 0;
    inline for (model_names) |name| {
        models[loaded] = try Model.load(name, allocator, init.io);
        max_vertices = @max(max_vertices, models[loaded].mesh.vertices.len);
        loaded += 1;
    }

    // Image
    const width = 512;
    const height = 512;

    var target = try zgl.RenderTarget.init(width, height, allocator);
    defer target.deinit(allocator);
    var target_light = try zgl.RenderTarget.init(width, height, allocator);
    defer target_light.deinit(allocator);

    const depth_out_buffer = try allocator.alloc(u8, width * height);
    defer allocator.free(depth_out_buffer);
    var depth_out = try ImageGray.init(width, height, depth_out_buffer);

    // Raylib
    const screen_width = width * 3;
    const screen_height = height * 3;
    rl.initWindow(screen_width, screen_height, "tiny_renderer");
    defer rl.closeWindow();
    rl.setTargetFPS(1000);
    var render_times: [if (builtin.os.tag == .emscripten) 30 else 300]f64 = undefined;
    var sample_count: usize = 0;
    var timings: RenderTimings = .{};

    // Setup rendering
    var theta: f32 = 0;

    var model_mat = zlm.Mat4.identity;
    const view_pos = zlm.vec3(0, 0, 3);
    const view_mat = zlm.Mat4.createLookAt(view_pos, zlm.Vec3.zero, zlm.Vec3.unitY);
    const proj_mat = zlm.Mat4.createPerspective(zlm.toRadians(45.0), width / height, 0.5, 5);
    const vp_mat = view_mat.mul(proj_mat);
    const mvp_mat = model_mat.mul(vp_mat);
    const light_pos = zlm.vec3(4, 4, 4);
    const light_view = zlm.Mat4.createLookAt(
        light_pos,
        zlm.Vec3.zero,
        zlm.Vec3.unitY,
    );
    const light_proj = zlm.Mat4.createOrthogonal(
        -2,
        2,
        -2,
        2,
        0.5,
        20,
    );

    var shader_light: zgl.LightShader = .{
        .mvp = model_mat.mul(light_view).mul(light_proj),
    };
    var shader: zgl.PhongShader = .{
        .mvp = mvp_mat,
        .model = model_mat,
        .normal_matrix = model_mat.invert().?.transpose(),
        .object_color = zlm.vec3(1, 1, 1),
        .ambient_str = 0.4,
        .light_color = zlm.vec3(1, 1, 1),
        .light_pos = light_pos,
        .view_pos = view_pos,
        .diffuse_map = &models[0].diffuse,
        .specular_map = &models[0].specular,
        .spec_str = 0.5,
        .normal_map = &models[0].normal,
        .light_mat = shader_light.mvp,
        .light_depth = &target_light.depth,
    };

    var vertex_inputs: [model_names.len][](@TypeOf(shader).VertexInput) = undefined;
    var prepared: usize = 0;
    defer for (vertex_inputs[0..prepared]) |vis| {
        allocator.free(vis);
    };
    inline for (models, 0..) |model, i| {
        vertex_inputs[i] = try model.mesh.prepareVertexInput(@TypeOf(shader), &shader, allocator);
        prepared += 1;
    }

    const vertex_outputs = try allocator.alloc(@TypeOf(shader).VertexOutput, max_vertices);
    defer allocator.free(vertex_outputs);
    const vertex_light_outputs = try allocator.alloc(@TypeOf(shader_light).VertexOutput, max_vertices);
    defer allocator.free(vertex_light_outputs);

    const surface = try rl.loadTextureFromImage(.{
        .data = @ptrCast(target.image.pixels.ptr),
        .width = @intCast(target.image.width),
        .height = @intCast(target.image.height),
        .mipmaps = 1,
        .format = .uncompressed_r8g8b8a8,
    });
    defer rl.unloadTexture(surface);

    while (!rl.windowShouldClose()) {
        theta += rl.getFrameTime();
        shader.light_pos = zlm.vec3(
            light_pos.x * @cos(theta) + light_pos.z * @sin(theta),
            light_pos.y,
            -light_pos.x * @sin(theta) + light_pos.z * @cos(theta),
        );
        shader_light.mvp = shader.model.mul(zlm.Mat4.createLookAt(
            shader.light_pos,
            zlm.Vec3.zero,
            zlm.Vec3.unitY,
        )).mul(light_proj);
        shader.light_mat = shader_light.mvp;

        const start = rl.getTime();
        // Light pass
        target_light.clear(Pixel.transparent);
        for (&models, &vertex_inputs, model_names) |*model, vis, name| {
            const transparent = std.mem.eql(
                u8,
                name,
                "african_head/african_head_eye_outer",
            );
            drawing_3d.drawMesh(
                @TypeOf(shader_light),
                &shader_light,
                &model.mesh,
                &target_light,
                vis,
                vertex_light_outputs[0..model.mesh.vertices.len],
                transparent,
            );
        }

        // Draw meshes
        target.clear(Pixel.transparent);
        for (&models, &vertex_inputs, model_names) |*model, vis, name| {
            shader.diffuse_map = &model.diffuse;
            shader.specular_map = &model.specular;
            shader.normal_map = &model.normal;
            const transparent = std.mem.eql(
                u8,
                name,
                "african_head/african_head_eye_outer",
            );
            drawing_3d.drawMesh(
                @TypeOf(shader),
                &shader,
                &model.mesh,
                &target,
                vis,
                vertex_outputs[0..model.mesh.vertices.len],
                transparent,
            );
        }
        render_times[sample_count] = (rl.getTime() - start);
        sample_count += 1;

        if (sample_count == render_times.len) {
            timings = summarizeRenderTimes(&render_times);
            sample_count = 0;
        }

        rl.updateTexture(surface, @ptrCast(target.image.pixels.ptr));

        // Raylib
        rl.beginDrawing();
        rl.clearBackground(.black);
        rl.drawTexturePro(
            surface,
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

        var timing_text: [256]u8 = undefined;
        const label = try std.mem.printSentinel(
            &timing_text,
            "Time: p05 {d:>7.2} | median {d:>7.2} | p95 {d:>7.2} ms\n" ++
                "FPS:  p05 {d:>7.2} | median {d:>7.2} | p95 {d:>7.2} FPS",
            .{ timings.seconds[0] * 1000, timings.seconds[1] * 1000, timings.seconds[2] * 1000, timings.fps[0], timings.fps[1], timings.fps[2] },
            0,
        );
        rl.drawText(label, 0, 0, 20, .white);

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

const RenderTimings = struct {
    // p05, median, p95.
    seconds: [3]f64 = .{ 0, 0, 0 },
    fps: [3]f64 = .{ 0, 0, 0 },
};

fn summarizeRenderTimes(samples: []f64) RenderTimings {
    std.debug.assert(samples.len > 0);
    std.mem.sort(f64, samples, {}, std.sort.asc(f64));
    const low_rank = (5 * samples.len + 99) / 100;
    const high_rank = (95 * samples.len + 99) / 100;
    const lower_mid = (samples.len - 1) / 2;
    const upper_mid = samples.len / 2;
    const seconds: [3]f64 = .{
        samples[low_rank - 1],
        (samples[lower_mid] + samples[upper_mid]) / 2,
        samples[high_rank - 1],
    };
    // Reciprocals reverse sample order; use nearest ranks in FPS order.
    for (samples) |*sample| sample.* = if (sample.* > 0) 1 / sample.* else std.math.inf(f64);
    return .{
        .seconds = seconds,
        .fps = .{
            samples[samples.len - low_rank],
            (samples[lower_mid] + samples[upper_mid]) / 2,
            samples[samples.len - high_rank],
        },
    };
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

test {
    std.testing.refAllDecls(zgl);
}
