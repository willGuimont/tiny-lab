const std = @import("std");
const tiny_lab = @import("tiny_lab");
const drawing = @import("drawing.zig");

const Image = tiny_lab.image.Image;
const ImageF32 = tiny_lab.image.ImageF32;
const Pixel = tiny_lab.image.Pixel;
const mesh = tiny_lab.mesh;
const zlm = tiny_lab.zlm.as(f32);

fn project(vertex: zlm.Vec3, mvp: zlm.Mat4, width: usize, height: usize) zlm.Vec3 {
    const clip = zlm.Vec4.transform(
        vertex.toAffinePosition(),
        mvp,
    );

    const inv_w = 1.0 / clip.w;
    const ndc = clip.scale(inv_w);

    const w: f32 = @floatFromInt(width - 1);
    const h: f32 = @floatFromInt(height - 1);

    return zlm.vec3(
        (ndc.x + 1.0) * 0.5 * w,
        (ndc.y + 1.0) * 0.5 * h,
        (ndc.z + 1.0) * 0.5,
    );
}

pub fn drawWireframe(model: *const mesh.Mesh, mvp: zlm.Mat4, color: Pixel, img: *Image) void {
    for (model.faces) |face| {
        const vi1, const vi2, const vi3 = face.vertices;

        const v1 = project(model.positions[vi1.position - 1], mvp, img.width, img.height);
        const v2 = project(model.positions[vi2.position - 1], mvp, img.width, img.height);
        const v3 = project(model.positions[vi3.position - 1], mvp, img.width, img.height);

        const v1x: i32 = @intFromFloat(@round(v1.x));
        const v1y: i32 = @intFromFloat(@round(v1.y));
        const v2x: i32 = @intFromFloat(@round(v2.x));
        const v2y: i32 = @intFromFloat(@round(v2.y));
        const v3x: i32 = @intFromFloat(@round(v3.x));
        const v3y: i32 = @intFromFloat(@round(v3.y));

        drawing.lineBresenhamFaster(v1x, v1y, v2x, v2y, color, img);
        drawing.lineBresenhamFaster(v2x, v2y, v3x, v3y, color, img);
        drawing.lineBresenhamFaster(v3x, v3y, v1x, v1y, color, img);
    }
}

pub fn drawRandomColorTriangles(model: *const mesh.Mesh, mvp: zlm.Mat4, img: *Image, depth: *ImageF32, rand: std.Random) void {
    for (model.faces) |face| {
        const vi1, const vi2, const vi3 = face.vertices;

        const v1 = project(model.positions[vi1.position - 1], mvp, img.width, img.height);
        const v2 = project(model.positions[vi2.position - 1], mvp, img.width, img.height);
        const v3 = project(model.positions[vi3.position - 1], mvp, img.width, img.height);

        const v1x: i32 = @intFromFloat(@round(v1.x));
        const v1y: i32 = @intFromFloat(@round(v1.y));
        const v2x: i32 = @intFromFloat(@round(v2.x));
        const v2y: i32 = @intFromFloat(@round(v2.y));
        const v3x: i32 = @intFromFloat(@round(v3.x));
        const v3y: i32 = @intFromFloat(@round(v3.y));

        const color: Pixel = .{ .r = rand.int(u8), .g = rand.int(u8), .b = rand.int(u8) };

        drawing.triangleBBoxDepth(v1x, v1y, v1.z, v2x, v2y, v2.z, v3x, v3y, v3.z, color, img, depth);
    }
}
