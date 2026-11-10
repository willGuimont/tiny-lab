const std = @import("std");
const rl = @import("raylib");
const gui = @import("raygui");
const pidf = @import("pidf.zig");
const tiny_lab = @import("tiny_lab");

const mathutils = tiny_lab.mathutils;

const State = struct {
    x: f32 = 1,
    v: f32 = 0,
};

const Params = struct {
    m: f32 = 1,
    c: f32 = 2,
    k: f32 = 1,
    dt: f32 = 0.001,
    setpoint: f32 = 5,
};

const Plant = struct {
    const Self = @This();

    state: State = .{},
    params: Params = .{},
    time: f32 = 0,

    pub fn update(self: *Self, pid: *pidf.PID) void {
        const input: pidf.Input = .{
            .dt = self.params.dt,
            .measurement = self.state.x,
            .setpoint = self.params.setpoint,
            .feedforward = 0,
        };
        const f = pid.update(input);
        const a = (f - self.params.c * self.state.v - self.params.k * self.state.x) / self.params.m;

        self.state.v += a * self.params.dt;
        self.state.x += self.state.v * self.params.dt;

        self.time += self.params.dt;
    }
};

pub fn updatePoles(params: Params, config: *pidf.Config) bool {
    const omega_n = @sqrt(params.k / params.m);
    const kp = 2 * params.k;
    const ki = params.k * omega_n;
    const kd = 3 * params.m * omega_n - params.c;

    if (kp < 0 or ki < 0 or kd < 0)
        return false;

    config.kp = kp;
    config.ki = ki;
    config.kd = kd;

    return true;
}

pub fn main(init: std.process.Init) !void {
    _ = init;
    const screen_width = 1400;
    const screen_height = 820;
    rl.initWindow(screen_width, screen_height, "tiny_controller");
    defer rl.closeWindow();
    rl.setTargetFPS(60);
    gui.setStyle(.default, .text_size, 20);

    var config: pidf.Config = .{
        .kp = 1,
        .ki = 1,
        .kd = 0,
    };
    var params: Params = .{};
    var measurements: [10000]f32 = @splat(0);

    var needs_update = true;

    while (!rl.windowShouldClose()) {
        if (needs_update) {
            var pid = pidf.PID.init(config);
            var plant: Plant = .{ .params = params };
            for (0..measurements.len) |i| {
                plant.update(&pid);
                measurements[i] = plant.state.x;
            }
            needs_update = false;
        }

        rl.beginDrawing();
        rl.clearBackground(.black);

        const min = 0;
        const max = 10;
        const sp = mathutils.mapRange(f32, f32, params.setpoint, min, max, screen_height, 0);
        rl.drawLineDashed(.{ .x = 0, .y = sp }, .{ .x = screen_width, .y = sp }, 10, 2, .sky_blue);
        for (0..measurements.len) |i| {
            const x = mathutils.mapRange(usize, i32, i, 0, measurements.len, 0, screen_width);
            const y = mathutils.mapRange(f32, i32, measurements[i], min, max, screen_height, 0);

            rl.drawCircle(x, y, 5, .red);
        }

        const p_changed = gui.slider(.{ .x = 60, .y = 20, .width = 300, .height = 40 }, "Kp", rl.textFormat("%.2f", .{config.kp}), &config.kp, 0, 50) != 0;
        const i_changed = gui.slider(.{ .x = 60, .y = 70, .width = 300, .height = 40 }, "Ki", rl.textFormat("%.2f", .{config.ki}), &config.ki, 0, 50) != 0;
        const d_changed = gui.slider(.{ .x = 60, .y = 120, .width = 300, .height = 40 }, "Kd", rl.textFormat("%.2f", .{config.kd}), &config.kd, 0, 50) != 0;
        const sp_changed = gui.slider(.{ .x = 60, .y = 170, .width = 300, .height = 40 }, "Set", rl.textFormat("%.2f", .{params.setpoint}), &params.setpoint, min, max) != 0;
        const m_changed = gui.slider(.{ .x = 60, .y = 220, .width = 300, .height = 40 }, "m", rl.textFormat("%.2f", .{params.m}), &params.m, 0.1, 20) != 0;
        const c_changed = gui.slider(.{ .x = 60, .y = 270, .width = 300, .height = 40 }, "c", rl.textFormat("%.2f", .{params.c}), &params.c, 0, 20) != 0;
        const k_changed = gui.slider(.{ .x = 60, .y = 320, .width = 300, .height = 40 }, "k", rl.textFormat("%.2f", .{params.k}), &params.k, 0, 20) != 0;

        if (p_changed or i_changed or d_changed or sp_changed or m_changed or c_changed or k_changed) {
            needs_update = true;
        }

        if (gui.button(.{ .x = 60, .y = 380, .width = 200, .height = 40 }, "Auto tune")) {
            if (updatePoles(params, &config)) {
                needs_update = true;
            }
        }

        rl.endDrawing();
    }
}
