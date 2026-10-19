const std = @import("std");

const projects = [_][]const u8{
    "tiny_renderer",
};

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const shared = b.addModule("tiny_lab", .{
        .root_source_file = b.path("src/tiny_lab.zig"),
        .target = target,
        .optimize = optimize,
    });

    const test_step = b.step("test", "Run all project and shared library tests");
    const shared_tests = b.addRunArtifact(b.addTest(.{ .root_module = shared }));
    test_step.dependOn(&shared_tests.step);

    for (projects) |name| {
        const exe = b.addExecutable(.{
            .name = name,
            .root_module = b.createModule(.{
                .root_source_file = b.path(b.fmt("src/{s}/main.zig", .{name})),
                .target = target,
                .optimize = optimize,
                .imports = &.{.{ .name = "tiny_lab", .module = shared }},
            }),
        });
        const install = b.addInstallArtifact(exe, .{});
        b.getInstallStep().dependOn(&install.step);
        b.step(name, b.fmt("Build and install {s}", .{name})).dependOn(&install.step);

        const run = b.addRunArtifact(exe);
        run.addPassthruArgs();
        b.step(b.fmt("run-{s}", .{name}), b.fmt("Run {s}", .{name})).dependOn(&run.step);

        const tests = b.addRunArtifact(b.addTest(.{ .root_module = exe.root_module }));
        const project_test_step = b.step(b.fmt("test-{s}", .{name}), b.fmt("Test {s} and the shared library", .{name}));
        project_test_step.dependOn(&tests.step);
        project_test_step.dependOn(&shared_tests.step);
        test_step.dependOn(&tests.step);
    }
}
