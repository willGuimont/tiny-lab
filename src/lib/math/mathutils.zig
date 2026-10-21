const std = @import("std");

pub fn mapRange(
    comptime T: type,
    comptime U: type,
    value: T,
    in_min: T,
    in_max: T,
    out_min: U,
    out_max: U,
) @TypeOf(out_min) {
    const F = f64;

    const x = toFloat(F, value);
    const a = toFloat(F, in_min);
    const b = toFloat(F, in_max);
    const c = toFloat(F, out_min);
    const d = toFloat(F, out_max);

    std.debug.assert(a != b);

    const result = c + (x - a) * (d - c) / (b - a);

    return switch (@typeInfo(U)) {
        .int => @intFromFloat(@round(result)),
        .float => @floatCast(result),
        else => @compileError("Output must be numeric"),
    };
}

fn toFloat(comptime F: type, value: anytype) F {
    return switch (@typeInfo(@TypeOf(value))) {
        .int, .comptime_int => @floatFromInt(value),
        .float, .comptime_float => @floatCast(value),
        else => @compileError("Expected a numeric type"),
    };
}
