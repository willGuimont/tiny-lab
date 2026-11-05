const std = @import("std");
const rl = @import("raylib");
const gui = @import("raygui");
const pidf = @import("pidf.zig");

pub fn main(init: std.process.Init) !void {
    _ = init;
    rl.initWindow(1400, 820, "tiny_controller");
    defer rl.closeWindow();
    rl.setTargetFPS(60);

    while (!rl.windowShouldClose()) {
        rl.beginDrawing();
        rl.clearBackground(.black);
        rl.drawText("AAA", 0, 0, 50, .white);
        rl.endDrawing();
    }
}
