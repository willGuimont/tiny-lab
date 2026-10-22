const std = @import("std");
const zlm = @import("../math/zlm.zig").as(f32);

const Vec3 = zlm.Vec3;

pub const VertexIndices = struct {
    position: usize,
    texcoord: usize,
    normal: usize,
};

const Face = struct {
    vertices: [3]VertexIndices,
};

pub const Mesh = struct {
    const Self = @This();

    positions: []Vec3,
    textcoords: []Vec3,
    normals: []Vec3,
    faces: []Face,

    pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        allocator.free(self.positions);
        allocator.free(self.textcoords);
        allocator.free(self.normals);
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

                face.vertices[i].position = vi;
                face.vertices[i].texcoord = ti;
                face.vertices[i].normal = ni;
            }
            try faces.append(allocator, face);
        }
    }

    return Mesh{
        .positions = try positions.toOwnedSlice(allocator),
        .textcoords = try textcoords.toOwnedSlice(allocator),
        .normals = try normals.toOwnedSlice(allocator),
        .faces = try faces.toOwnedSlice(allocator),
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
