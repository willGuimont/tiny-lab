const std = @import("std");
const tiny_lab = @import("tiny_lab");

const Pixel = tiny_lab.image.Pixel;
const mesh = tiny_lab.mesh;
const zlm = tiny_lab.zlm.as(f32);

// Shaders
fn VertexOutput(comptime Varyings: type) type {
    return struct {
        clip_position: zlm.Vec4,
        varyings: Varyings,
    };
}

fn FragmentInput(comptime Varyings: type) type {
    return struct {
        frag_color: zlm.Vec4,
        front_facing: bool,
        varyings: Varyings,
    };
}

const FragmentOutput = struct {
    color: ?zlm.Vec4 = null,
    depth: ?f32 = null,
    discarded: bool = false,
};

pub const RandomProgram = struct {
    const Self = @This();

    pub const VertexInput = struct {
        position: zlm.Vec3,
        uv: zlm.Vec2,
    };

    pub const Varyings = struct {
        uv: zlm.Vec2,
    };

    pub const VertexOut = VertexOutput(Varyings);
    pub const FragIn = FragmentInput(Varyings);

    // Uniforms
    mvp: zlm.Mat4,
    color: zlm.Vec4,

    pub fn vertex(
        self: *const Self,
        input: VertexInput,
    ) VertexOut {
        // Compute clip position and varyings.
        _ = self;
        _ = input;
        @panic("Not implemented");
    }

    pub fn fragment(
        self: *const Self,
        input: FragIn,
    ) FragmentOutput {
        _ = input;

        return .{
            .color = self.color,
        };
    }
};


