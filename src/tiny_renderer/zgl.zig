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

    pub fn init(width: usize, height: usize, allocator: std.mem.Allocator) !Self {
        const img_buffer = try allocator.alloc(Pixel, width * height);
        errdefer allocator.free(img_buffer);
        const depth_buffer = try allocator.alloc(f32, width * height);
        errdefer allocator.free(depth_buffer);

        return .{
            .image = try Image.init(width, height, img_buffer),
            .depth = try ImageF32.init(width, height, depth_buffer),
        };
    }

    pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        self.image.deinit(allocator);
        self.depth.deinit(allocator);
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

fn sampleTexture(map: *const Image, uv: zlm.Vec2) zlm.Vec4 {
    const width: f32 = @floatFromInt(map.width);
    const height: f32 = @floatFromInt(map.height);
    const x: usize = @intFromFloat(std.math.clamp(uv.x * width, 0, width - 1));
    const y: usize = @intFromFloat(std.math.clamp(uv.y * height, 0, height - 1));
    return map.get(x, y).asVec4().scale(1.0 / 255.0);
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
    ambient_str: f32,
    light_color: zlm.Vec3,
    light_pos: zlm.Vec3,
    view_pos: zlm.Vec3,
    diffuse_map: *const Image,
    spec_str: f32,
    specular_map: *const Image,
    normal_map: *const Image,
    light_mat: zlm.Mat4,
    light_depth: *const ImageF32,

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
        const position = input.varyings.position;
        const uv = input.varyings.uv.swizzle("xy");
        const n = input.varyings.normal.normalize();

        const light_dir = self.light_pos
            .sub(position)
            .normalize();

        const diffuse_sample = sampleTexture(self.diffuse_map, uv);
        const albedo = diffuse_sample.swizzle("xyz").mul(self.object_color);
        // TODO add ambient occlusion (SSAO)
        const ambient = self.light_color.scale(self.ambient_str);

        // Shadow test before expensive lighting computations.
        const visibility = self.shadowVisibility(position, n, light_dir);

        if (visibility == 0.0) {
            const color = ambient.mul(albedo);
            return .{
                .color = zlm.vec4(
                    color.x,
                    color.y,
                    color.z,
                    diffuse_sample.w,
                ),
            };
        }

        // Reconstruct world-space TBN frame.
        const tangent = input.varyings.tangent;
        const t0 = tangent.swizzle("xyz");
        const t = t0.sub(n.scale(n.dot(t0))).normalize();

        // Reconstruct bitangent using handedness.
        const sign: f32 = if (tangent.w < 0) -1.0 else 1.0;
        const b = n.cross(t).scale(sign);

        const sampled_normal = sampleTexture(self.normal_map, uv)
            .swizzle("xyz")
            .scale(2.0)
            .sub(zlm.Vec3.all(1.0));

        const norm = t.scale(sampled_normal.x)
            .add(b.scale(sampled_normal.y))
            .add(n.scale(sampled_normal.z))
            .normalize();

        // Diffuse lighting.
        const diff = @max(norm.dot(light_dir), 0.0);
        const diffuse = self.light_color.scale(diff);

        // Specular lighting.
        var specular = zlm.Vec3.all(0.0);

        if (diff > 0.0) {
            const reflected_dir = reflect(light_dir.neg(), norm);
            const view_dir = self.view_pos.sub(position).normalize();

            const x = @max(view_dir.dot(reflected_dir), 0.0);
            const x2 = x * x;
            const x4 = x2 * x2;
            const x8 = x4 * x4;
            const x16 = x8 * x8;
            const spec = x16 * x16;

            const specular_color = sampleTexture(self.specular_map, uv)
                .swizzle("xyz");

            specular = self.light_color
                .mul(specular_color)
                .scale(self.spec_str * spec);
        }

        // Shadows affect direct illumination, not ambient.
        const color = ambient.mul(albedo)
            .add(
            diffuse.mul(albedo)
                .add(specular)
                .scale(visibility),
        );

        return .{
            .color = zlm.vec4(
                color.x,
                color.y,
                color.z,
                diffuse_sample.w,
            ),
        };
    }

    fn shadowVisibility(self: *const Self, world_pos: zlm.Vec3, normal: zlm.Vec3, light_dir: zlm.Vec3) f32 {
        // World space -> light clip space
        const clip = world_pos
            .toAffinePosition()
            .transform(self.light_mat);

        if (clip.w <= 0.0) return 1.0;

        // Perspective divide
        const ndc = clip.swizzle("xyz").scale(1.0 / clip.w);

        // Outside light frustum
        if (@abs(ndc.x) > 1.0 or
            @abs(ndc.y) > 1.0 or
            @abs(ndc.z) > 1.0)
        {
            return 1.0;
        }

        // NDC [-1, 1] -> image UV [0, 1]
        const u = ndc.x * 0.5 + 0.5;
        const v = ndc.y * 0.5 + 0.5;

        const width: usize = @intCast(self.light_depth.width);
        const height: usize = @intCast(self.light_depth.height);

        const x = @min(
            @as(usize, @intFromFloat(u * @as(f32, @floatFromInt(width)))),
            width - 1,
        );
        const y = @min(
            @as(usize, @intFromFloat(v * @as(f32, @floatFromInt(height)))),
            height - 1,
        );

        const closest_depth = self.light_depth.get(x, y);
        const current_depth = ndc.z * 0.5 + 0.5;

        // Slope-dependent bias
        const bias = @max(
            0.0005,
            0.005 * (1.0 - @max(normal.dot(light_dir), 0.0)),
        );

        return if (current_depth - bias > closest_depth)
            0.0
        else
            1.0;
    }
};

pub const LightShader = struct {
    const Self = @This();

    pub const VertexInput = PhongShader.VertexInput;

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
            .normal = model.normals[vi.normal],
            .tangent = model.tangents[vi.tangent],
            .uv = model.textcoords[vi.texcoord],
        };
    }

    pub fn vertex(
        self: *const Self,
        input: VertexInput,
    ) VertexOutput {
        const position = input.position
            .toAffinePosition()
            .transform(self.mvp);
        return .{
            .position = position,
            .varyings = .{},
        };
    }

    pub fn fragment(
        self: *const Self,
        input: FragmentInput,
    ) FragmentOutput {
        _ = self;
        _ = input;
        return .{ .color = zlm.Vec4.all(1.0) };
    }
};
