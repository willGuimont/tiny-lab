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

fn reserved(name: []const u8) bool {
    return std.mem.startsWith(u8, name, "RESERVED") or std.mem.endsWith(u8, name, "_RESERVED");
}

fn signalType(writer: *std.Io.Writer, signal: Signal) !void {
    if (std.mem.eql(u8, signal.type, "boolean")) {
        try writer.writeAll("bool");
    } else {
        const prefix: u8 = if (std.mem.eql(u8, signal.type, "float")) 'f' else if (std.mem.eql(u8, signal.type, "int")) 'i' else 'u';

        try writer.print("{c}{d}", .{ prefix, signal.lengthBits });
    }
}

fn generateFrames(writer: *std.Io.Writer, frames: std.json.ArrayHashMap(Frame), builders: bool) !void {
    var it = frames.map.iterator();

    while (it.next()) |entry| {
        const name = entry.key_ptr.*;
        const frame = entry.value_ptr.*;
        if (frame.lengthBytes > 8 or frame.arbId > 0x1fffffff or frame.arbId & 0x3f != 0) return error.InvalidFrame;

        try writer.print("\npub const {s} = struct {{\n    const Self = @This();\n\n    pub const arb_id: u32 = 0x{x};\n    pub const length: u8 = {d};\n    pub const is_rtr = {};\n", .{ name, frame.arbId, frame.lengthBytes, frame.rtr orelse false });
        if (frame.defaultPeriodMs) |period| try writer.print("    pub const default_period_ms: u32 = {d};\n", .{period});
        if (frame.enabledByDefault) |enabled| try writer.print("    pub const enabled_by_default = {};\n", .{enabled});
        try writer.print("\n", .{});

        var signals = frame.signals.map.iterator();

        while (signals.next()) |sig| {
            const v = sig.value_ptr.*;

            if (v.lengthBits == 0 or v.lengthBits > 64 or @as(u16, v.bitPosition) + v.lengthBits > @as(u16, frame.lengthBytes) * 8) return error.InvalidSignal;
            if (!std.mem.eql(u8, v.type, "uint") and !std.mem.eql(u8, v.type, "int") and !std.mem.eql(u8, v.type, "boolean") and !std.mem.eql(u8, v.type, "float")) return error.UnknownSignalType;
            if (std.mem.eql(u8, v.type, "float") and v.lengthBits != 32 and v.lengthBits != 64) return error.InvalidFloatWidth;

            // The spec's big-endian offsets are byte offsets; reject ambiguous bit numbering.
            if (v.isBigEndian and (v.bitPosition % 8 != 0 or v.lengthBits % 8 != 0)) return error.UnsupportedBigEndianField;
            if (reserved(sig.key_ptr.*)) continue;

            try writer.print("    {s}: ", .{sig.key_ptr.*});
            try signalType(writer, v);
            try writer.print(" = {s},\n", .{if (std.mem.eql(u8, v.type, "boolean")) "false" else "0"});
        }

        try writer.writeAll("\n    pub const scaling = struct {\n");

        signals = frame.signals.map.iterator();

        while (signals.next()) |sig| {
            if (reserved(sig.key_ptr.*)) continue;

            try writer.print("        pub const {s} = .{{ .factor = @as(f64, {d}), .offset = @as(f64, {d}) }};\n", .{ sig.key_ptr.*, sig.value_ptr.decodeScaleFactor, sig.value_ptr.offset });
        }

        try writer.writeAll("    };\n\n    pub fn matches(id: u32) bool {\n        return (id & ~spark_device_id_mask) == arb_id;\n    }\n\n    pub fn decode(data: []const u8) !Self {\n        if (data.len < length) return error.ShortPayload;\n        return .{\n");

        signals = frame.signals.map.iterator();

        while (signals.next()) |sig| {
            if (reserved(sig.key_ptr.*)) continue;

            const v = sig.value_ptr.*;
            const float = std.mem.eql(u8, v.type, "float");
            const boolean = std.mem.eql(u8, v.type, "boolean");

            try writer.print("            .{s} = {s}std.mem.{s}(", .{ sig.key_ptr.*, if (float) "@bitCast(" else "", if (v.isBigEndian) "readInt" else "readPackedInt" });
            if (float or boolean) try writer.print("u{d}", .{v.lengthBits}) else try signalType(writer, v);
            if (v.isBigEndian) {
                try writer.print(", data[{d}..][0..{d}], .big)", .{ v.bitPosition / 8, v.lengthBits / 8 });
            } else {
                try writer.print(", data, {d}, .little)", .{v.bitPosition});
            }

            try writer.print("{s},\n", .{if (float) ")" else if (boolean) " != 0" else ""});
        }

        try writer.writeAll("        };\n    }\n");

        if (builders) {
            try writer.writeAll("\n    pub fn encode(self: Self, device_id: u6) CanFrame {\n        var frame: CanFrame = .{ .id = arb_id | @as(u32, device_id), .dlc = length, .data = @splat(0), .remote = is_rtr, .extended = true };\n");
            var fields: usize = 0;
            if (!(frame.rtr orelse false)) {
                signals = frame.signals.map.iterator();

                while (signals.next()) |sig| {
                    if (reserved(sig.key_ptr.*)) continue;

                    fields += 1;
                    const v = sig.value_ptr.*;
                    const float = std.mem.eql(u8, v.type, "float");
                    const boolean = std.mem.eql(u8, v.type, "boolean");

                    try writer.print("        std.mem.{s}(", .{if (v.isBigEndian) "writeInt" else "writePackedInt"});
                    if (float or boolean) try writer.print("u{d}", .{v.lengthBits}) else try signalType(writer, v);
                    if (v.isBigEndian) {
                        try writer.print(", frame.data[{d}..][0..{d}], ", .{ v.bitPosition / 8, v.lengthBits / 8 });
                    } else {
                        try writer.print(", &frame.data, {d}, ", .{v.bitPosition});
                    }

                    try writer.print("{s}self.{s}{s}, .{s});\n", .{ if (float) "@bitCast(" else if (boolean) "@intFromBool(" else "", sig.key_ptr.*, if (float or boolean) ")" else "", if (v.isBigEndian) "big" else "little" });
                }
            }

            if (fields == 0) try writer.writeAll("        _ = self;\n        _ = &frame;\n");
            try writer.writeAll("        return frame;\n    }\n");
        }

        try writer.writeAll("};\n");
    }
}

fn identifier(writer: *std.Io.Writer, text: []const u8) !void {
    if (text.len == 0) return error.EmptyIdentifier;

    if (std.ascii.isDigit(text[0])) try writer.writeByte('_');

    for (text) |c| try writer.writeByte(if (std.ascii.isAlphanumeric(c)) c else '_');
}

fn generateParams(writer: *std.Io.Writer, markdown: []const u8) !void {
    try writer.writeAll("// Generated by src/tiny_can/gen.zig. Do not edit.\n\n");
    var lines = std.mem.splitScalar(u8, markdown, '\n');
    var in_enum = false;
    var enum_index: usize = 0;

    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \r\t");

        if (std.mem.endsWith(u8, line, ":") and !std.mem.startsWith(u8, line, "#")) {
            if (in_enum) try writer.writeAll("};\n\n");

            try writer.writeAll("pub const ");
            try identifier(writer, line[0 .. line.len - 1]);
            try writer.writeAll(" = enum(u32) {\n");
            in_enum = true;
            enum_index = 0;
        } else if (in_enum and std.mem.startsWith(u8, line, "* ")) {
            try writer.writeAll("    ");
            try identifier(writer, line[2..]);
            try writer.print(" = {d},\n", .{enum_index});
            enum_index += 1;
        } else if (in_enum and std.mem.startsWith(u8, line, "##")) {
            try writer.writeAll("};\n\n");
            in_enum = false;
        }

        if (!std.mem.startsWith(u8, line, "|")) continue;

        var columns = std.mem.splitScalar(u8, line, '|');
        _ = columns.next();
        const name = std.mem.trim(u8, columns.next() orelse return error.InvalidParameter, " ");
        if (std.mem.eql(u8, name, "Name") or std.mem.startsWith(u8, name, "-") or std.mem.startsWith(u8, name, "Reserved")) continue;

        const id = try std.fmt.parseInt(u8, std.mem.trim(u8, columns.next() orelse return error.InvalidParameter, " "), 10);
        const kind = std.mem.trim(u8, columns.next() orelse return error.InvalidParameter, " ");
        const mode = std.mem.trim(u8, columns.next() orelse return error.InvalidParameter, " ");

        const value_type = if (std.mem.eql(u8, kind, "FLOAT")) "f32" else if (std.mem.eql(u8, kind, "BOOL")) "bool" else if (std.mem.eql(u8, kind, "UINT32")) "u32" else return error.UnknownParameterType;

        try writer.writeAll("pub const ");
        try identifier(writer, name);
        try writer.print(" = struct {{ pub const id: u8 = {d}; pub const Value = {s}; pub const writable = {}; }};\n\n", .{ id, value_type, std.mem.eql(u8, mode, "RW") });
    }

    if (in_enum) try writer.writeAll("};\n");
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;
    const io = init.io;
    const cwd = std.Io.Dir.cwd();

    var args = try std.process.Args.Iterator.initAllocator(init.minimal.args, allocator);
    defer args.deinit();
    _ = args.skip();
    const frames_path = args.next() orelse out_path;
    const parameters_path = args.next() orelse out_params_path;
    if (args.next() != null) return error.UnexpectedArgument;

    const data = try cwd.readFileAlloc(io, spec_path, allocator, .unlimited);
    defer allocator.free(data);

    const parsed = try std.json.parseFromSlice(Spec, allocator, data, .{});
    defer parsed.deinit();

    const markdown = try cwd.readFileAlloc(io, params_path, allocator, .unlimited);
    defer allocator.free(markdown);

    // Validate and render before replacing either generated file.

    var frames: std.Io.Writer.Allocating = .init(allocator);
    defer frames.deinit();
    try frames.writer.writeAll("// Generated by src/tiny_can/gen.zig. Do not edit.\n// Integer signals use raw encoded units; scaling is exposed separately.\nconst std = @import(\"std\");\n\nconst CanFrame = @import(\"../can.zig\").CanFrame;\nconst spark_device_id_mask: u32 = 0x3f;\n");
    try generateFrames(&frames.writer, parsed.value.periodicFrames, false);
    try generateFrames(&frames.writer, parsed.value.nonPeriodicFrames, true);

    var params: std.Io.Writer.Allocating = .init(allocator);
    defer params.deinit();
    try generateParams(&params.writer, markdown);

    try cwd.createDirPath(io, "src/tiny_can/rev");
    try cwd.writeFile(io, .{ .sub_path = frames_path, .data = frames.written() });
    try cwd.writeFile(io, .{ .sub_path = parameters_path, .data = params.written() });
}
