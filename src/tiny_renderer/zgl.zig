const std = @import("std");
const tiny_lab = @import("tiny_lab");

const Pixel = tiny_lab.images.Pixel;
const Image = tiny_lab.images.Image;
const ImageF32 = tiny_lab.images.ImageF32;
const meshes = tiny_lab.meshes;
const zlm = tiny_lab.zlm.as(f32);

// Rendering target
pub const RenderTarget = struct {
    const Self = @This();

    image: Image,
    depth: ImageF32,

    pub fn init(img: Image, depth: ImageF32) !Self {
        if (img.width != depth.width or img.height != depth.height)
            return error.InvalidDimensions;
        return .{
            .image = img,
            .depth = depth,
        };
    }

    pub fn clear(self: *Self, color: Pixel) void {
        self.image.fill(color);
        self.depth.fill(1);
    }
};

// Utils
fn interpolateValue(
    comptime T: type,
    a: T,
    b: T,
    c: T,
    w: zlm.Vec3,
) T {
    if (T == zlm.Vec2 or T == zlm.Vec3 or T == zlm.Vec4) {
        return a.scale(w.x)
            .add(b.scale(w.y))
            .add(c.scale(w.z));
    }

    return switch (@typeInfo(T)) {
        .float => a * @as(T, @floatCast(w.x)) +
            b * @as(T, @floatCast(w.y)) +
            c * @as(T, @floatCast(w.z)),

        // Flat interpolation: last vertex is the provoking vertex.
        else => c,
    };
}

pub fn interpolateVaryings(
    comptime T: type,
    values: [3]T,
    weights: zlm.Vec3,
) T {
    var result: T = undefined;

    const info = @typeInfo(T).@"struct";

    inline for (info.field_names, info.field_types) |name, FieldType| {
        @field(result, name) = interpolateValue(
            FieldType,
            @field(values[0], name),
            @field(values[1], name),
            @field(values[2], name),
            weights,
        );
    }

    return result;
}

fn reflect(i: zlm.Vec3, n: zlm.Vec3) zlm.Vec3 {
    return i.sub(n.scale(2.0 * n.dot(i)));
}

// Shaders
fn VertexOutputOf(comptime Varyings: type) type {
    return struct {
        position: zlm.Vec4,
        varyings: Varyings,
    };
}

fn FragmentInputOf(comptime Varyings: type) type {
    return struct {
        frag_coords: zlm.Vec4,
        front_facing: bool,
        primitive_id: u32,
        barycentric: zlm.Vec3,

        varyings: Varyings,
    };
}

const FragmentOutput = struct {
    color: ?zlm.Vec4 = null,
    depth: ?f32 = null,
    discarded: bool = false,
};

// Clipping
fn ClippedPolygonOf(comptime V: type) type {
    return struct {
        vertices: [9]V = undefined,
        len: usize = 0,

        fn append(self: *@This(), vertex: V) void {
            std.debug.assert(self.len < self.vertices.len);
            self.vertices[self.len] = vertex;
            self.len += 1;
        }
    };
}

fn planeDistance(p: zlm.Vec4, plane: usize) f32 {
    return switch (plane) {
        0 => p.w + p.x, // left
        1 => p.w - p.x, // right
        2 => p.w + p.y, // bottom
        3 => p.w - p.y, // top
        4 => p.w + p.z, // near
        5 => p.w - p.z, // far
        else => unreachable,
    };
}

pub fn clipTriangle(
    comptime S: type,
    triangle: [3]S.VertexOutput,
) ClippedPolygonOf(S.VertexOutput) {
    const Polygon = ClippedPolygonOf(S.VertexOutput);

    const fully_inside = inside: {
        for (triangle) |vertex| {
            const p = vertex.position;
            if (!(p.x >= -p.w and p.x <= p.w and
                p.y >= -p.w and p.y <= p.w and
                p.z >= -p.w and p.z <= p.w))
            {
                break :inside false;
            }
        }
        break :inside true;
    };

    var polygon: Polygon = .{};
    for (triangle) |vertex| polygon.append(vertex);

    // Fast path if all points are inside
    if (fully_inside) return polygon;

    for (0..6) |plane| {
        if (polygon.len == 0) break;

        var output: Polygon = .{};
        var a = polygon.vertices[polygon.len - 1];
        var da = planeDistance(a.position, plane);

        for (polygon.vertices[0..polygon.len]) |b| {
            const db = planeDistance(b.position, plane);
            const a_inside = da >= 0;
            const b_inside = db >= 0;

            if (a_inside != b_inside) {
                const t = da / (da - db);

                // Reuse the original provoking vertex for flat fields.
                output.append(.{
                    .position = a.position.scale(1 - t)
                        .add(b.position.scale(t)),
                    .varyings = interpolateVaryings(
                        S.Varyings,
                        .{ a.varyings, b.varyings, triangle[2].varyings },
                        zlm.vec3(1 - t, t, 0),
                    ),
                });
            }

            if (b_inside) output.append(b);

            a = b;
            da = db;
        }

        polygon = output;
    }

    // Surviving vertices must also retain the original flat fields.
    for (polygon.vertices[0..polygon.len]) |*vertex| {
        vertex.varyings = interpolateVaryings(
            S.Varyings,
            .{ vertex.varyings, vertex.varyings, triangle[2].varyings },
            zlm.vec3(1, 0, 0),
        );
    }

    return polygon;
}

pub fn perspectiveDivide(clip: zlm.Vec4) zlm.Vec3 {
    std.debug.assert(clip.w > 0);
    const inv_w = 1.0 / clip.w;

    return clip.swizzle("xyz").scale(inv_w);
}

// Shaders impl
pub const RandomColorShader = struct {
    const Self = @This();

    pub const VertexInput = struct {
        position: zlm.Vec3,
    };

    pub const Varyings = struct {};

    pub const VertexOutput = VertexOutputOf(Varyings);
    pub const FragmentInput = FragmentInputOf(Varyings);
    pub const writes_depth = false;
    pub const cull_back_faces = true;

    // Uniforms
    mvp: zlm.Mat4,

    pub fn vertexFromModel(self: *const Self, vi: meshes.VertexIndices, model: *const meshes.Mesh) VertexInput {
        _ = self;
        return .{
            .position = model.positions[vi.position],
        };
    }

    pub fn vertex(
        self: *const Self,
        input: VertexInput,
    ) VertexOutput {
        return .{
            .position = input.position.toAffinePosition().transform(self.mvp),
            .varyings = .{},
        };
    }

    pub fn fragment(
        self: *const Self,
        input: FragmentInput,
    ) FragmentOutput {
        _ = self;
        var hash = input.primitive_id +% 0x9e3779b9;
        hash = (hash ^ (hash >> 16)) *% 0x85ebca6b;
        hash = (hash ^ (hash >> 13)) *% 0xc2b2ae35;
        hash ^= hash >> 16;

        return .{
            .color = zlm.vec4(
                @as(f32, @floatFromInt(hash & 255)) / 255.0,
                @as(f32, @floatFromInt((hash >> 8) & 255)) / 255.0,
                @as(f32, @floatFromInt((hash >> 16) & 255)) / 255.0,
                1,
            ),
        };
    }
};

pub const PhongShader = struct {
    const Self = @This();

    pub const VertexInput = struct {
        position: zlm.Vec3,
        normal: zlm.Vec3,
        tangent: zlm.Vec4,
        uv: zlm.Vec3,
    };

    pub const Varyings = struct {
        position: zlm.Vec3,
        normal: zlm.Vec3,
        tangent: zlm.Vec4,
        uv: zlm.Vec3,
    };

    pub const VertexOutput = VertexOutputOf(Varyings);
    pub const FragmentInput = FragmentInputOf(Varyings);
    pub const writes_depth = false;
    pub const cull_back_faces = true;

    // Uniforms
    mvp: zlm.Mat4,
    model: zlm.Mat4,
    normal_matrix: zlm.Mat4,
    object_color: zlm.Vec3,
    light_color: zlm.Vec3,
    light_pos: zlm.Vec3,
    view_pos: zlm.Vec3,
    diffuse_map: *const Image,
    specular_map: *const Image,
    normal_map: *const Image,

    pub fn vertexFromModel(self: *const Self, vi: meshes.VertexIndices, model: *const meshes.Mesh) VertexInput {
        _ = self;
        return .{
            .position = model.positions[vi.position],
            .normal = model.normals[vi.normal],
            .tangent = model.tangents[vi.tangent],
            .uv = model.textcoords[vi.texcoord],
        };
    }

    pub fn vertex(
        self: *const Self,
        input: VertexInput,
    ) VertexOutput {
        const world_normal = input.normal
            .transformDirection(self.normal_matrix)
            .normalize();
        const world_tangent = input.tangent
            .swizzle("xyz")
            .transformDirection(self.model)
            .normalize();
        const position = input.position
            .toAffinePosition()
            .transform(self.mvp);
        return .{
            .position = position,
            .varyings = .{
                .normal = world_normal,
                .tangent = zlm.vec4(
                    world_tangent.x,
                    world_tangent.y,
                    world_tangent.z,
                    input.tangent.w,
                ),
                .position = input.position.transformPosition(self.model),
                .uv = input.uv,
            },
        };
    }

    pub fn fragment(
        self: *const Self,
        input: FragmentInput,
    ) FragmentOutput {
        const map_w = @as(f32, @floatFromInt(self.diffuse_map.width));
        const map_h = @as(f32, @floatFromInt(self.diffuse_map.height));
        const uv = input.varyings.uv.swizzle("xy");
        const ux: usize = @intFromFloat(std.math.clamp(
            uv.x * map_w,
            0,
            map_w - 1,
        ));
        const uy: usize = @intFromFloat(std.math.clamp(
            uv.y * map_h,
            0,
            map_h - 1,
        ));
        const texel_index = uy * self.diffuse_map.width + ux;

        const sampleRgba = struct {
            fn sample(map: anytype, index: usize) zlm.Vec4 {
                return map.get_idx(index)
                    .asVec4()
                    .scale(1.0 / 255.0);
            }
        }.sample;

        const diffuse_sample = sampleRgba(self.diffuse_map, texel_index);
        const albedo = diffuse_sample.swizzle("xyz").mul(self.object_color);

        // Reconstruct world-space TBN frame
        const n = input.varyings.normal.normalize();
        const tangent = input.varyings.tangent;

        // Gram-Schmidt ortho
        const t0 = tangent.swizzle("xyz");
        const t = t0.sub(n.scale(n.dot(t0))).normalize();

        // Reconstruct bitangent using handedness.
        const sign: f32 = if (tangent.w < 0) -1.0 else 1.0;
        const b = n.cross(t).scale(sign);

        const sampled_normal = sampleRgba(self.normal_map, texel_index)
            .swizzle("xyz")
            .scale(2.0)
            .sub(zlm.Vec3.all(1.0));

        const norm = t.scale(sampled_normal.x)
            .add(b.scale(sampled_normal.y))
            .add(n.scale(sampled_normal.z))
            .normalize();

        const light_dir = self.light_pos
            .sub(input.varyings.position)
            .normalize();

        const ambient_str: f32 = 0.1;
        const ambient = self.light_color.scale(ambient_str);

        const diff = @max(norm.dot(light_dir), 0.0);
        const diffuse = self.light_color.scale(diff);

        const spec_str: f32 = 0.5;
        const reflected_dir = reflect(light_dir.neg(), norm);

        var spec: f32 = 0.0;
        var specular_color = zlm.Vec3.all(0.0);
        if (diff > 0) {
            specular_color = sampleRgba(self.specular_map, texel_index).swizzle("xyz");
            const view_dir = self.view_pos
                .sub(input.varyings.position)
                .normalize();
            // Same as:
            //   std.math.pow(f32, @max(view_dir.dot(reflected_dir), 0.0), 32)
            const x = @max(view_dir.dot(reflected_dir), 0.0);
            const x2 = x * x;
            const x4 = x2 * x2;
            const x8 = x4 * x4;
            const x16 = x8 * x8;
            spec = x16 * x16;
        }
        const specular = self.light_color
            .mul(specular_color)
            .scale(spec_str * spec);

        const color = ambient
            .add(diffuse)
            .mul(albedo)
            .add(specular);

        return .{ .color = zlm.vec4(color.x, color.y, color.z, diffuse_sample.w) };
    }
};
