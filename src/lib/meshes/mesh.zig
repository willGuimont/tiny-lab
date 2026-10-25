const std = @import("std");
const zlm = @import("../math/zlm.zig").as(f32);

const Vec3 = zlm.Vec3;

pub const VertexIndices = struct {
    position: usize,
    texcoord: usize,
    normal: usize,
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
    faces: []Face,

    pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        allocator.free(self.positions);
        allocator.free(self.textcoords);
        allocator.free(self.normals);
        allocator.free(self.vertices);
        allocator.free(self.faces);
        self.* = undefined;
    }
};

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
            // Texture coordinate (u v w)
            const u = try std.fmt.parseFloat(f32, iter.next().?);
            const v = try std.fmt.parseFloat(f32, iter.next().?);
            const w = try std.fmt.parseFloat(f32, iter.next().?);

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

    const faces_owned = try faces.toOwnedSlice(allocator);
    errdefer allocator.free(faces_owned);

    return Mesh{
        .positions = positions_owned,
        .textcoords = textcoords_owned,
        .normals = normals_owned,
        .vertices = vertices_owned,
        .faces = faces_owned,
    };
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
        .{ .position = 0, .texcoord = 0, .normal = 0 },
        .{ .position = 0, .texcoord = 1, .normal = 0 },
        .{ .position = 0, .texcoord = 0, .normal = 1 },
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
