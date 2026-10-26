const std = @import("std");
const tiny_lab = @import("tiny_lab");
const drawing = @import("drawing.zig");
const zgl = @import("zgl.zig");

const Image = tiny_lab.image.Image;
const ImageF32 = tiny_lab.image.ImageF32;
const Pixel = tiny_lab.image.Pixel;
const geom = tiny_lab.geometry;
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
        const vi1 = model.vertices[face.vertices[0]];
        const vi2 = model.vertices[face.vertices[1]];
        const vi3 = model.vertices[face.vertices[2]];

        const v1 = project(model.positions[vi1.position], mvp, img.width, img.height);
        const v2 = project(model.positions[vi2.position], mvp, img.width, img.height);
        const v3 = project(model.positions[vi3.position], mvp, img.width, img.height);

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
        const vi1 = model.vertices[face.vertices[0]];
        const vi2 = model.vertices[face.vertices[1]];
        const vi3 = model.vertices[face.vertices[2]];

        const v1 = project(model.positions[vi1.position], mvp, img.width, img.height);
        const v2 = project(model.positions[vi2.position], mvp, img.width, img.height);
        const v3 = project(model.positions[vi3.position], mvp, img.width, img.height);

        const color: Pixel = .{ .r = rand.int(u8), .g = rand.int(u8), .b = rand.int(u8) };

        drawing.triangleBBoxDepth(v1, v2, v3, color, img, depth);
    }
}

pub fn drawMesh(comptime S: type, shader: *const S, model: *const mesh.Mesh, target: *zgl.RenderTarget, outputs: []S.VertexOutput, transparent: bool) void {
    std.debug.assert(outputs.len == model.vertices.len);

    for (model.vertices, outputs) |indices, *output| {
        // TODO cache vi to model
        const vi = shader.vertexFromModel(indices, model);
        output.* = shader.vertex(vi);
    }

    // TODO sort triangles by mean depth (near to far)
    for (model.faces, 0..) |face, face_id| {
        const vertices: [3]S.VertexOutput = .{
            outputs[face.vertices[0]],
            outputs[face.vertices[1]],
            outputs[face.vertices[2]],
        };

        const polygon = zgl.clipTriangle(S, vertices);
        if (polygon.len < 3) continue;

        for (1..polygon.len - 1) |i| {
            const v1 = polygon.vertices[0];
            const v2 = polygon.vertices[i];
            const v3 = polygon.vertices[i + 1];
            rasterizeTriangle(S, shader, .{ v1, v2, v3 }, @intCast(face_id), target, transparent);
        }
    }
}

fn viewport(ndc: zlm.Vec3, width: usize, height: usize) zlm.Vec3 {
    const w: f32 = @floatFromInt(width);
    const h: f32 = @floatFromInt(height);

    return zlm.vec3(
        (ndc.x + 1.0) * 0.5 * w,
        (ndc.y + 1.0) * 0.5 * h,
        (ndc.z + 1.0) * 0.5,
    );
}

fn channel(value: f32) u8 {
    if (!std.math.isFinite(value)) return 0;
    return @intFromFloat(
        @round(std.math.clamp(value, 0, 1) * 255),
    );
}

fn isTopLeft(a: zlm.Vec3, b: zlm.Vec3) bool {
    const dy = b.y - a.y;
    const dx = b.x - a.x;

    return dy < 0 or (dy == 0 and dx < 0);
}

fn edgeCovered(
    value: f32,
    owns_boundary: bool,
) bool {
    return value > 0 or (value == 0 and owns_boundary);
}

fn rasterizeTriangle(
    comptime S: type,
    shader: *const S,
    tri: [3]S.VertexOutput,
    primitive_id: u32,
    target: *zgl.RenderTarget,
    transparent: bool,
) void {
    // Shader can define `cull_back_faces` and `writes_depth` for fast paths
    // cull_back_faces short ciruits back facing triangles without going to the fragment shader
    const cull_back_faces = if (@hasDecl(S, "cull_back_faces"))
        S.cull_back_faces
    else
        false;
    // Assumes that the shader won't modify the depth, so we can check depth before running the fragment shader
    const writes_depth = if (@hasDecl(S, "writes_depth"))
        S.writes_depth
    else
        true;

    // TODO could cache this
    var screen: [3]zlm.Vec3 = undefined;
    var reciprocal_w: [3]f32 = undefined;

    inline for (tri, 0..) |vertex, i| {
        const p = vertex.position;

        if (!std.math.isFinite(p.x) or
            !std.math.isFinite(p.y) or
            !std.math.isFinite(p.z) or
            !std.math.isFinite(p.w) or
            p.w <= 0)
        {
            return;
        }

        reciprocal_w[i] = 1.0 / p.w;
        screen[i] = viewport(
            zgl.perspectiveDivide(p),
            target.image.width,
            target.image.height,
        );
    }

    const a = screen[0];
    const b = screen[1];
    const c = screen[2];

    const area = geom.edge(a, b, c);
    if (area == 0) return;

    const front_facing = area > 0;
    if (cull_back_faces and !front_facing) return;

    const orientation: f32 = if (front_facing) 1 else -1;
    const positive_area = area * orientation;
    const inv_positive_area = 1 / positive_area;

    // Reverse clockwise edges when deciding boundary ownership.
    const owns_bc = if (front_facing)
        isTopLeft(b, c)
    else
        isTopLeft(c, b);

    const owns_ca = if (front_facing)
        isTopLeft(c, a)
    else
        isTopLeft(a, c);

    const owns_ab = if (front_facing)
        isTopLeft(a, b)
    else
        isTopLeft(b, a);

    const width: f32 = @floatFromInt(target.image.width);
    const height: f32 = @floatFromInt(target.image.height);

    const min_x: usize = @intFromFloat(std.math.clamp(
        @ceil(@min(a.x, @min(b.x, c.x)) - 0.5),
        0,
        width,
    ));
    const max_x: usize = @intFromFloat(std.math.clamp(
        @floor(@max(a.x, @max(b.x, c.x)) - 0.5) + 1,
        0,
        width,
    ));
    const min_y: usize = @intFromFloat(std.math.clamp(
        @ceil(@min(a.y, @min(b.y, c.y)) - 0.5),
        0,
        height,
    ));
    const max_y: usize = @intFromFloat(std.math.clamp(
        @floor(@max(a.y, @max(b.y, c.y)) - 0.5) + 1,
        0,
        height,
    ));

    // Instead of computing
    //   const e0 = geom.edge(b, c, sample) * orientation;
    //   const e1 = geom.edge(c, a, sample) * orientation;
    //   const e2 = geom.edge(a, b, sample) * orientation;
    // For each vertex, we instead use the fact that for E(a, b, p) = (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x)
    // if we move up one pixel of p (p.x += 1, or p.y += 1), we get
    //   delta_E(a, b, p + (1, 0, 0)) = -(b.y - a.y)
    //   delta_E(a, b, p + (0, 1, 0)) = (b.x - a.x)
    // Same for E(b, c, p), E(c, a, p) and E(a, b, p). Represented as Vec3
    const first_sample = zlm.vec3(
        @as(f32, @floatFromInt(min_x)) + 0.5,
        @as(f32, @floatFromInt(min_y)) + 0.5,
        0,
    );
    var row_edges = zlm.vec3(
        geom.edge(b, c, first_sample) * orientation,
        geom.edge(c, a, first_sample) * orientation,
        geom.edge(a, b, first_sample) * orientation,
    );
    const step_x = zlm.vec3(
        b.y - c.y,
        c.y - a.y,
        a.y - b.y,
    ).scale(orientation);
    const step_y = zlm.vec3(
        c.x - b.x,
        a.x - c.x,
        b.x - a.x,
    ).scale(orientation);

    var y = min_y;
    while (y < max_y) : ({
        y += 1;
        row_edges = row_edges.add(step_y);
    }) {
        var edges = row_edges;

        var x = min_x;
        while (x < max_x) : ({
            x += 1;
            edges = edges.add(step_x);
        }) {
            const px = @as(f32, @floatFromInt(x)) + 0.5;
            const py = @as(f32, @floatFromInt(y)) + 0.5;

            const e0 = edges.x;
            const e1 = edges.y;
            const e2 = edges.z;

            if (!edgeCovered(e0, owns_bc) or
                !edgeCovered(e1, owns_ca) or
                !edgeCovered(e2, owns_ab))
            {
                continue;
            }

            const weights = zlm.vec3(
                e0 * inv_positive_area,
                e1 * inv_positive_area,
                e2 * inv_positive_area,
            );

            // Depth uses screen-space weights.
            const interpolated_depth =
                weights.x * a.z +
                weights.y * b.z +
                weights.z * c.z;
            const target_depth = target.depth.get(x, y);
            if (!writes_depth and interpolated_depth >= target_depth) continue;

            const inv_w =
                weights.x * reciprocal_w[0] +
                weights.y * reciprocal_w[1] +
                weights.z * reciprocal_w[2];

            // Varyings use perspective-correct weights.
            const w = 1 / inv_w;
            const corrected = zlm.vec3(
                weights.x * reciprocal_w[0] * w,
                weights.y * reciprocal_w[1] * w,
                weights.z * reciprocal_w[2] * w,
            );

            const input: S.FragmentInput = .{
                .frag_coords = zlm.vec4(
                    px,
                    py,
                    interpolated_depth,
                    inv_w,
                ),
                .front_facing = front_facing,
                .primitive_id = primitive_id,
                .barycentric = weights,
                .varyings = zgl.interpolateVaryings(
                    S.Varyings,
                    .{
                        tri[0].varyings,
                        tri[1].varyings,
                        tri[2].varyings,
                    },
                    corrected,
                ),
            };

            const output = shader.fragment(input);
            if (output.discarded) continue;

            const z = output.depth orelse interpolated_depth;
            if (!std.math.isFinite(z) or z < 0 or z > 1)
                continue;
            if (z >= target_depth) continue;

            if (!transparent) target.depth.set(x, y, z);

            if (output.color) |color| {
                var result = color;
                if (transparent) {
                    const alpha = std.math.clamp(color.w, 0, 1);
                    if (alpha == 0) continue;

                    const dst = target.image.get(x, y).asVec4().scale(1.0 / 255.0);
                    const dst_weight = dst.w * (1 - alpha);
                    const out_alpha = alpha + dst_weight;
                    const rgb = color.swizzle("xyz").scale(alpha)
                        .add(dst.swizzle("xyz").scale(dst_weight))
                        .scale(1.0 / out_alpha);
                    result = zlm.vec4(rgb.x, rgb.y, rgb.z, out_alpha);
                } else {
                    result.w = 1;
                }

                target.image.set(x, y, .{
                    .r = channel(result.x),
                    .g = channel(result.y),
                    .b = channel(result.z),
                    .a = channel(result.w),
                });
            }
        }
    }
}
