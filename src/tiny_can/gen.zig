const std = @import("std");

const spec_path = "third_party/REV-Specs/can-frames/spark-frames-2.1.0";
const params_path = "third_party/REV-Specs/parameters/SparkParameters-v0.1.2.md";

const out_path = "src/tiny_can/rev/sparkmax.zig";
const out_params_path = "src/tiny_can/rev/param.zig";

const Spec = struct {
    frcJsonSpecVersion: []const u8,
    framesVersion: []const u8,
    deviceInfo: DeviceInfo,
    periodicFrames: std.json.ArrayHashMap(Frame),
    nonPeriodicFrames: std.json.ArrayHashMap(Frame),
};

const DeviceInfo = struct {
    deviceType: []const u8,
    deviceTypeNumber: u8,
    manufacturer: []const u8,
    manufacturerNumber: u8,
};

const Frame = struct {
    name: []const u8,
    description: ?[]const u8 = null,
    apiClass: u8,
    apiIndex: u8,
    arbId: u32,
    lengthBytes: u8,
    signals: std.json.ArrayHashMap(Signal),
    versionImplemented: []const u8,
    broadcast: bool,
    frameRangeName: ?[]const u8 = null,
    versionDeprecated: ?[]const u8 = null,

    // Periodic frames
    defaultPeriodMs: ?u32 = null,
    enabledByDefault: ?bool = null,

    // Non-periodic frames
    rtr: ?bool = null,
};

const Signal = struct {
    type: []const u8,
    name: []const u8,
    description: ?[]const u8 = null,
    bitPosition: u8,
    isBigEndian: bool,
    lengthBits: u8,
    decodeScaleFactor: f64,
    offset: f64,
    unit: ?[]const u8 = null,
    encodedMin: ?i128 = null,
    encodedMax: ?i128 = null,
    decodedMin: ?f64 = null,
    decodedMax: ?f64 = null,
};

fn generateFrames(
    allocator: std.mem.Allocator,
    writer: *std.Io.Writer,
    frames: std.json.ArrayHashMap(Frame),
) !void {
    var it = frames.map.iterator();
    while (it.next()) |entry| {
        const name = entry.key_ptr.*;
        const frame = entry.value_ptr.*;

        
    }
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;

    const data_spec = try std.Io.Dir.cwd().readFileAlloc(
        io,
        spec_path,
        allocator,
        .unlimited,
    );
    defer allocator.free(data_spec);

    const parsed = try std.json.parseFromSlice(
        Spec,
        allocator,
        data_spec,
        .{},
    );
    defer parsed.deinit();

    const spec = parsed.value;

    const file = try std.Io.Dir.cwd().createFile(io, out_path, .{});
    defer file.close(io);
    
    var buffer: [4096]u8 = undefined;
    var file_writer = file.writerStreaming(init.io, &buffer);
    const writer = &file_writer.interface;
    
    try writer.writeAll(
        "// Generated file. Do not edit.\n\n",
    );
    
    try generateFrames(allocator, writer, spec.periodicFrames);
    try generateFrames(allocator, writer, spec.nonPeriodicFrames);
    
    try writer.flush();
}
