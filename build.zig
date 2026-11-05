const std = @import("std");

const projects = [_][]const u8{
    "tiny_renderer",
    "tiny_can",
    "tiny_controller",
};

pub fn build(b: *std.Build) !void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const can_gen = b.addExecutable(.{
        .name = "gen-tiny_can",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/tiny_can/gen.zig"),
            .target = b.graph.host,
        }),
    });
    const run_can_gen = b.addRunArtifact(can_gen);
    run_can_gen.setCwd(b.path("."));
    run_can_gen.addFileInput(b.path("third_party/REV-Specs/can-frames/spark-frames-2.1.0"));
    run_can_gen.addFileInput(b.path("third_party/REV-Specs/parameters/SparkParameters-v0.1.2.md"));
    const generated_frames = run_can_gen.addOutputFileArg("sparkmax.zig");
    const generated_params = run_can_gen.addOutputFileArg("param.zig");
    const update_can_gen = b.addUpdateSourceFiles();
    update_can_gen.addCopyFileToSource(generated_frames, "src/tiny_can/rev/sparkmax.zig");
    update_can_gen.addCopyFileToSource(generated_params, "src/tiny_can/rev/param.zig");
    const fmt_can_gen = b.addFmt(.{ .paths = &.{
        b.path("src/tiny_can/rev/sparkmax.zig"),
        b.path("src/tiny_can/rev/param.zig"),
    } });
    fmt_can_gen.step.dependOn(&update_can_gen.step);
    b.step("gen-tiny_can", "Generate tiny_can Zig source").dependOn(&fmt_can_gen.step);
    if (target.result.os.tag == .emscripten) {
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.path("web/index.html"), .{ .custom = "web" }, "index.html").step);
        b.getInstallStep().dependOn(&b.addInstallFileWithDir(b.path("web/fonts.css"), .{ .custom = "web" }, "fonts.css").step);
        b.getInstallStep().dependOn(&b.addInstallDirectory(.{
            .source_dir = b.path("web/fonts"),
            .install_dir = .{ .custom = "web" },
            .install_subdir = "fonts",
        }).step);
    }
    const shared = b.addModule("tiny_lab", .{
        .root_source_file = b.path("src/tiny_lab.zig"),
        .target = target,
        .optimize = optimize,
    });

    const test_step = b.step("test", "Run all project and shared library tests");
    const codec_tests = b.addTest(.{ .root_module = b.createModule(.{
        .root_source_file = b.path("src/tiny_can/gen_test.zig"),
        .target = b.graph.host,
    }) });
    codec_tests.step.dependOn(&fmt_can_gen.step);
    const run_codec_tests = b.addRunArtifact(codec_tests);
    b.step("test-gen-tiny_can", "Generate and test CAN codecs").dependOn(&run_codec_tests.step);
    test_step.dependOn(&run_codec_tests.step);
    const shared_tests = b.addRunArtifact(b.addTest(.{ .root_module = shared }));
    test_step.dependOn(&shared_tests.step);

    const raylib_dep = b.dependency("raylib_zig", .{
        .target = target,
        .optimize = optimize,
    });
    const raylib = raylib_dep.module("raylib");
    const raygui = raylib_dep.module("raygui");
    const raylib_artifact = raylib_dep.artifact("raylib");

    for (projects) |name| {
        // The serial CLI uses POSIX terminal APIs and cannot run in a browser.
        if (target.result.os.tag == .emscripten and std.mem.eql(u8, name, "tiny_can")) continue;

        const root_module = b.createModule(.{
            .root_source_file = b.path(b.fmt("src/{s}/main.zig", .{name})),
            .target = target,
            .optimize = optimize,
            .imports = &.{.{ .name = "tiny_lab", .module = shared }},
        });
        root_module.linkLibrary(raylib_artifact);
        root_module.addImport("raylib", raylib);
        root_module.addImport("raygui", raygui);

        if (target.result.os.tag == .emscripten) {
            const emsdk = try b.dependencyLazy("emsdk", .{});
            const wasm = b.addLibrary(.{
                .name = b.fmt("{s}.html", .{name}),
                .root_module = root_module,
            });
            const emcc = b.addRunFile(emsdk.path("upstream/emscripten/emcc.py"));
            switch (optimize) {
                .Debug => emcc.addArg("-O0"),
                .ReleaseSafe, .ReleaseFast => emcc.addArg("-O3"),
                .ReleaseSmall => emcc.addArg("-Oz"),
            }
            emcc.addArg("-sUSE_GLFW=3");
            emcc.addArg("-sFORCE_FILESYSTEM=1");
            emcc.addArg("-sALLOW_MEMORY_GROWTH=1");
            emcc.addArg("-sASYNCIFY");
            emcc.addArg("--shell-file");
            emcc.addFileArg(b.path("web/tiny_renderer.html"));
            emcc.addArg("--preload-file");
            emcc.addArg("assets@assets");
            emcc.addArtifactArg(raylib_artifact);
            emcc.addArtifactArg(wasm);
            emcc.addArg("-o");
            const output = emcc.addOutputFileArg(wasm.name);
            const install_web = b.addInstallDirectory(.{
                .source_dir = output.dirname(),
                .install_dir = .{ .custom = "web" },
                .install_subdir = "",
            });
            install_web.step.dependOn(&emcc.step);
            b.getInstallStep().dependOn(&install_web.step);

            b.step(name, b.fmt("Build {s} for web", .{name})).dependOn(&install_web.step);
        } else {
            const exe = b.addExecutable(.{ .name = name, .root_module = root_module });
            if (std.mem.eql(u8, name, "tiny_can")) exe.step.dependOn(&fmt_can_gen.step);
            const install = b.addInstallArtifact(exe, .{});
            b.getInstallStep().dependOn(&install.step);
            b.step(name, b.fmt("Build and install {s}", .{name})).dependOn(&install.step);

            const run = b.addRunArtifact(exe);
            run.addPassthruArgs();
            b.step(b.fmt("run-{s}", .{name}), b.fmt("Run {s}", .{name})).dependOn(&run.step);

            const test_artifact = b.addTest(.{ .root_module = root_module });
            if (std.mem.eql(u8, name, "tiny_can")) test_artifact.step.dependOn(&fmt_can_gen.step);
            const tests = b.addRunArtifact(test_artifact);
            const project_test_step = b.step(b.fmt("test-{s}", .{name}), b.fmt("Test {s} and the shared library", .{name}));
            project_test_step.dependOn(&tests.step);
            project_test_step.dependOn(&shared_tests.step);
            test_step.dependOn(&tests.step);
        }
    }
}
