const std = @import("std");
const zlm = @import("../math/zlm.zig").as(f32);

const Vec3 = zlm.Vec3;
const Vec4 = zlm.Vec4;

pub const VertexIndices = struct {
    position: usize,
    texcoord: usize,
    normal: usize,
    tangent: usize,
};

const Face = struct {
    vertices: [3]usize,
};

pub const Mesh = struct {
    const Self = @This();

    positions: []Vec3,
    textcoords: []Vec3,
    normals: []Vec3,
    vertices: []VertexIndices,
    tangents: []Vec4, // xyz = tangent, w = handedness
    faces: []Face,

    pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        allocator.free(self.positions);
        allocator.free(self.textcoords);
        allocator.free(self.normals);
        allocator.free(self.vertices);
        allocator.free(self.tangents);
        allocator.free(self.faces);
        self.* = undefined;
    }

    pub fn prepareVertexInput(self: *const Self, comptime S: type, shader: *S, allocator: std.mem.Allocator) ![]S.VertexInput {
        const inputs = try allocator.alloc(S.VertexInput, self.vertices.len);
        errdefer allocator.free(inputs);
        for (self.vertices, inputs) |indices, *input| {
            const vi = shader.vertexFromModel(indices, self);
            input.* = vi;
        }
        return inputs;
    }
};

fn computeTangents(
    allocator: std.mem.Allocator,
    mesh: *Mesh,
) !void {
    const count = mesh.vertices.len;
    std.debug.assert(mesh.tangents.len == count);

    const tangent_sum = try allocator.alloc(Vec3, count);
    defer allocator.free(tangent_sum);

    const bitangent_sum = try allocator.alloc(Vec3, count);
    defer allocator.free(bitangent_sum);

    @memset(tangent_sum, zlm.vec3(0, 0, 0));
    @memset(bitangent_sum, zlm.vec3(0, 0, 0));

    // Accumulate tangent and bitangent contributions.
    for (mesh.faces) |face| {
        const ids = face.vertices;

        const v0 = mesh.vertices[ids[0]];
        const v1 = mesh.vertices[ids[1]];
        const v2 = mesh.vertices[ids[2]];

        const p0 = mesh.positions[v0.position];
        const p1 = mesh.positions[v1.position];
        const p2 = mesh.positions[v2.position];

        const uv0 = mesh.textcoords[v0.texcoord];
        const uv1 = mesh.textcoords[v1.texcoord];
        const uv2 = mesh.textcoords[v2.texcoord];

        const e1 = p1.sub(p0);
        const e2 = p2.sub(p0);

        const du1 = uv1.x - uv0.x;
        const dv1 = uv1.y - uv0.y;
        const du2 = uv2.x - uv0.x;
        const dv2 = uv2.y - uv0.y;

        const det = du1 * dv2 - du2 * dv1;
        if (@abs(det) < 1e-8) continue;

        const r = 1.0 / det;

        const tangent = e1.scale(dv2)
            .sub(e2.scale(dv1))
            .scale(r);

        const bitangent = e2.scale(du1)
            .sub(e1.scale(du2))
            .scale(r);

        for (ids) |i| {
            tangent_sum[i] = tangent_sum[i].add(tangent);
            bitangent_sum[i] = bitangent_sum[i].add(bitangent);
        }
    }

    // Orthogonalize and compute handedness.
    for (mesh.vertices, 0..) |*vertex, i| {
        vertex.tangent = i;

        const n = mesh.normals[vertex.normal].normalize();

        // Gram-Schmidt orthogonalization.
        var t = tangent_sum[i]
            .sub(n.scale(n.dot(tangent_sum[i])));

        // Fallback for degenerate UV coordinates.
        if (t.dot(t) < 1e-12) {
            const axis = if (@abs(n.z) < 0.999)
                zlm.vec3(0, 0, 1)
            else
                zlm.vec3(0, 1, 0);

            t = axis.cross(n);
        }

        t = t.normalize();

        // Preserve mirrored UV orientation.
        const sign: f32 = if (n.cross(t).dot(bitangent_sum[i]) < 0)
            -1.0
        else
            1.0;

        mesh.tangents[i] = zlm.vec4(t.x, t.y, t.z, sign);
    }
}

pub fn parseObj(allocator: std.mem.Allocator, reader: *std.Io.Reader) !Mesh {
    var positions: std.ArrayList(Vec3) = .empty;
    errdefer positions.deinit(allocator);

    var textcoords: std.ArrayList(Vec3) = .empty;
    errdefer textcoords.deinit(allocator);

    var normals: std.ArrayList(Vec3) = .empty;
    errdefer normals.deinit(allocator);

    var vertices: std.ArrayList(VertexIndices) = .empty;
    errdefer vertices.deinit(allocator);

    var vertex_ids = std.AutoHashMap(VertexIndices, usize).init(allocator);
    defer vertex_ids.deinit();

    var faces: std.ArrayList(Face) = .empty;
    errdefer faces.deinit(allocator);

    while (try reader.takeDelimiter('\n')) |line| {
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (trimmed.len == 0) continue;
        var iter = std.mem.tokenizeAny(u8, trimmed, " \t");
        const kind = iter.next() orelse continue;

        if (std.mem.eql(u8, kind, "v")) {
            // Position (x y z)
            const x = try std.fmt.parseFloat(f32, iter.next().?);
            const y = try std.fmt.parseFloat(f32, iter.next().?);
            const z = try std.fmt.parseFloat(f32, iter.next().?);

            try positions.append(allocator, zlm.vec3(x, y, z));
        } else if (std.mem.eql(u8, kind, "vt")) {
            // Texture coordinate (u v w) or (u v)
            const u = try std.fmt.parseFloat(f32, iter.next().?);
            const v = try std.fmt.parseFloat(f32, iter.next().?);
            const w = if (iter.next()) |token| try std.fmt.parseFloat(f32, token) else 0;

            try textcoords.append(allocator, zlm.vec3(u, v, w));
        } else if (std.mem.eql(u8, kind, "vn")) {
            // Normal (x y z)
            const x = try std.fmt.parseFloat(f32, iter.next().?);
            const y = try std.fmt.parseFloat(f32, iter.next().?);
            const z = try std.fmt.parseFloat(f32, iter.next().?);

            try normals.append(allocator, zlm.vec3(x, y, z));
        } else if (std.mem.eql(u8, kind, "f")) {
            // Face (vi/ti/ni vi/ti/ni vi/ti/ni)
            var face: Face = undefined;
            for (0..3) |i| {
                const face_str = iter.next().?;
                var face_iter = std.mem.tokenizeAny(u8, face_str, "/");

                const vi = try std.fmt.parseInt(usize, face_iter.next().?, 10);
                const ti = try std.fmt.parseInt(usize, face_iter.next().?, 10);
                const ni = try std.fmt.parseInt(usize, face_iter.next().?, 10);

                if (vi == 0 or ti == 0 or ni == 0)
                    return error.InvalidObjIndex;

                // To zero-indexed
                const indices: VertexIndices = .{
                    .position = vi - 1,
                    .texcoord = ti - 1,
                    .normal = ni - 1,
                    .tangent = 0, // init to zero, populate when computed
                };
                const entry = try vertex_ids.getOrPut(indices);
                if (!entry.found_existing) {
                    entry.value_ptr.* = vertices.items.len;
                    try vertices.append(allocator, indices);
                }
                face.vertices[i] = entry.value_ptr.*;
            }
            try faces.append(allocator, face);
        }
    }

    const positions_owned = try positions.toOwnedSlice(allocator);
    errdefer allocator.free(positions_owned);

    const textcoords_owned = try textcoords.toOwnedSlice(allocator);
    errdefer allocator.free(textcoords_owned);

    const normals_owned = try normals.toOwnedSlice(allocator);
    errdefer allocator.free(normals_owned);

    const vertices_owned = try vertices.toOwnedSlice(allocator);
    errdefer allocator.free(vertices_owned);

    const tangents_owned = try allocator.alloc(Vec4, vertices_owned.len);
    errdefer allocator.free(tangents_owned);

    const faces_owned = try faces.toOwnedSlice(allocator);
    errdefer allocator.free(faces_owned);

    @memset(tangents_owned, Vec4.all(0));

    var model = Mesh{
        .positions = positions_owned,
        .textcoords = textcoords_owned,
        .normals = normals_owned,
        .vertices = vertices_owned,
        .tangents = tangents_owned,
        .faces = faces_owned,
    };

    try computeTangents(allocator, &model);
    return model;
}

pub fn loadObj(io: std.Io, allocator: std.mem.Allocator, path: []const u8) !Mesh {
    const file = try std.Io.Dir.cwd().openFile(io, path, .{});
    defer file.close(io);

    var buffer: [4096]u8 = undefined;
    var file_reader = file.reader(io, &buffer);
    const reader = &file_reader.interface;

    return parseObj(allocator, reader);
}

test "OBJ deduplicates complete vertex tuples" {
    var reader: std.Io.Reader = .fixed(
        \\v 0 0 0
        \\vt 0 0 0
        \\vt 1 0 0
        \\vn 0 0 1
        \\vn 0 1 0
        \\f 1/1/1 1/2/1 1/1/2
        \\f 1/1/2 1/1/1 1/2/1
        \\
    );

    var model = try parseObj(std.testing.allocator, &reader);
    defer model.deinit(std.testing.allocator);

    try std.testing.expectEqual(@as(usize, 3), model.vertices.len);
    try std.testing.expectEqual(@as(usize, 2), model.faces.len);

    try std.testing.expectEqualSlices(
        usize,
        &.{ 0, 1, 2 },
        &model.faces[0].vertices,
    );
    try std.testing.expectEqualSlices(
        usize,
        &.{ 2, 0, 1 },
        &model.faces[1].vertices,
    );

    const expected = [_]VertexIndices{
        .{ .position = 0, .texcoord = 0, .normal = 0, .tangent = 0 },
        .{ .position = 0, .texcoord = 1, .normal = 0, .tangent = 1 },
        .{ .position = 0, .texcoord = 0, .normal = 1, .tangent = 2 },
    };
    try std.testing.expectEqualDeep(expected, model.vertices[0..3].*);
}

test "OBJ rejects zero indices" {
    inline for (.{
        "f 0/1/1 1/1/1 1/1/1\n",
        "f 1/0/1 1/1/1 1/1/1\n",
        "f 1/1/0 1/1/1 1/1/1\n",
    }) |source| {
        var reader: std.Io.Reader = .fixed(source);
        try std.testing.expectError(
            error.InvalidObjIndex,
            parseObj(std.testing.allocator, &reader),
        );
    }
}
