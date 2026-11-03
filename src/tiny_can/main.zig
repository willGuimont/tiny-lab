const std = @import("std");
const can = @import("can.zig");
const spark = @import("rev/sparkmax.zig");
const linux = std.os.linux;
const posix = std.posix;

const period_ms = 20;
const heartbeat_id = 0x01011840;

fn openSerial(io: std.Io, path: []const u8, baud_arg: []const u8) !std.Io.File {
    const baud: linux.speed_t = switch (try std.fmt.parseInt(u32, baud_arg, 10)) {
        9600 => .B9600,
        19200 => .B19200,
        38400 => .B38400,
        57600 => .B57600,
        115200 => .B115200,
        230400 => .B230400,
        460800 => .B460800,
        921600 => .B921600,
        else => return error.UnsupportedBaudRate,
    };

    const serial = try std.Io.Dir.cwd().openFile(io, path, .{ .mode = .read_write });
    errdefer serial.close(io);

    var tty = try posix.tcgetattr(serial.handle);
    tty.iflag = .{};
    tty.oflag = .{};
    tty.lflag = .{};
    tty.cflag = .{ .CSIZE = .CS8, .CREAD = true, .CLOCAL = true };
    tty.cflag = @bitCast(@as(linux.tcflag_t, @bitCast(tty.cflag)) | @backingInt(baud));
    tty.ispeed = baud;
    tty.ospeed = baud;
    tty.cc[@backingInt(linux.V.MIN)] = 1;
    tty.cc[@backingInt(linux.V.TIME)] = 0;
    try posix.tcsetattr(serial.handle, .NOW, tty);

    return serial;
}

fn heartbeat(enabled: bool) can.CanFrame {
    var frame: can.CanFrame = .{
        .id = heartbeat_id,
        .extended = true,
        .remote = false,
        .dlc = 8,
        .data = @splat(0),
    };
    // FRC primary heartbeat: enabled at bit 25, system watchdog at bit 28.
    std.mem.writePackedInt(u1, &frame.data, 25, @intFromBool(enabled), .little);
    std.mem.writePackedInt(u1, &frame.data, 28, 1, .little);
    return frame;
}

fn sendFrame(io: std.Io, serial: std.Io.File, frame: can.CanFrame) !void {
    var buffer: [32]u8 = undefined;
    try serial.writeStreamingAll(io, try can.encodeSlcan(frame, &buffer));
}

fn parseSpeed(line: []const u8) !f32 {
    const value = try std.fmt.parseFloat(f32, std.mem.trim(u8, line, " \t\r"));
    if (!std.math.isFinite(value) or value < -1 or value > 1) return error.InvalidSpeed;
    return value;
}

const Shared = struct {
    speed_bits: std.atomic.Value(u32) = .init(@bitCast(@as(f32, 0))),
    stop: std.atomic.Value(bool) = .init(false),
    failure: ?anyerror = null, // Read by main only after joining the worker.
};

fn readSpeeds(reader: *std.Io.Reader, shared: *Shared) !void {
    while (!shared.stop.load(.monotonic)) {
        const line = (reader.takeDelimiter('\n') catch |err| switch (err) {
            error.StreamTooLong => return error.InputTooLong,
            else => return err,
        }) orelse return;
        const text = std.mem.trim(u8, line, " \t\r");
        if (std.mem.eql(u8, text, "q")) return;
        if (text.len == 0) continue;

        const speed = parseSpeed(text) catch {
            std.debug.print("Enter a finite speed between -1 and 1.\n", .{});
            continue;
        };
        shared.speed_bits.store(@bitCast(speed), .monotonic);
        std.debug.print("Speed: {d}\n", .{speed});
    }
}

fn serialLoop(io: std.Io, serial: std.Io.File, device_id: u6, shared: *Shared) !void {
    try serial.writeStreamingAll(io, can.SLCANCommands.Close.encode());
    try serial.writeStreamingAll(io, can.SLCANCommands.Set1mbps.encode());
    try serial.writeStreamingAll(io, can.SLCANCommands.DisableTimestamp.encode());
    try serial.writeStreamingAll(io, can.SLCANCommands.Open.encode());

    var next_send = std.Io.Clock.awake.now(io).toMilliseconds();
    var descriptors = [_]posix.pollfd{
        .{ .fd = serial.handle, .events = posix.POLL.IN },
    };

    while (!shared.stop.load(.monotonic)) {
        const now = std.Io.Clock.awake.now(io).toMilliseconds();
        if (now >= next_send) {
            const speed: f32 = @bitCast(shared.speed_bits.load(.monotonic));
            try sendFrame(io, serial, heartbeat(true));
            try sendFrame(io, serial, (spark.DUTY_CYCLE_SETPOINT{ .SETPOINT = speed }).encode(device_id));
            next_send = now + period_ms;
        }

        const remaining = next_send - std.Io.Clock.awake.now(io).toMilliseconds();
        _ = try posix.poll(&descriptors, @intCast(@max(0, remaining)));
        const events = descriptors[0].revents;
        if (events & (posix.POLL.ERR | posix.POLL.HUP | posix.POLL.NVAL) != 0)
            return error.SerialDisconnected;
        if (events & posix.POLL.IN != 0) {
            var replies: [256]u8 = undefined;
            const count = try posix.read(serial.handle, &replies);
            if (count == 0) return error.SerialDisconnected;
            if (std.mem.indexOfScalar(u8, replies[0..count], 7) != null)
                return error.AdapterRejectedCommand;
        }
    }
}

fn worker(io: std.Io, serial: std.Io.File, device_id: u6, shared: *Shared) void {
    defer shared.stop.store(true, .monotonic);

    serialLoop(io, serial, device_id, shared) catch |err| {
        shared.failure = err;
        std.debug.print("Serial worker failed: {s}. Press Enter to exit.\n", .{@errorName(err)});
    };

    shutdown(io, serial, device_id) catch |err| {
        shared.failure = shared.failure orelse err;
        std.debug.print("Failed to send stop/close: {s}\n", .{@errorName(err)});
    };
}

fn shutdown(io: std.Io, serial: std.Io.File, device_id: u6) !void {
    try sendFrame(io, serial, (spark.DUTY_CYCLE_SETPOINT{}).encode(device_id));
    try sendFrame(io, serial, heartbeat(false));
    try serial.writeStreamingAll(io, can.SLCANCommands.Close.encode());
}

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();

    const path = args.next() orelse return error.MissingSerialPath;
    const baud = args.next() orelse return error.MissingBaudRate;
    const device_id = if (args.next()) |id| try std.fmt.parseInt(u6, id, 10) else 1;
    if (args.next() != null) return error.UnexpectedArgument;

    const serial = try openSerial(init.io, path, baud);
    defer serial.close(init.io);

    var shared: Shared = .{};
    const thread = try std.Thread.spawn(.{}, worker, .{ init.io, serial, device_id, &shared });

    std.debug.print("Device {d}, CAN 1 Mbit/s. Enter speed [-1, 1] then Enter; q or EOF stops.\nPrimary heartbeat enables all devices on this bus.\n", .{device_id});

    var buffer: [64]u8 = undefined;
    var stdin = std.Io.File.stdin().readerStreaming(init.io, &buffer);
    const input_result = readSpeeds(&stdin.interface, &shared);
    shared.stop.store(true, .monotonic);
    thread.join();

    try input_result;
    if (shared.failure) |err| return err;
}

test "line input updates atomic speed and rejects invalid values" {
    var shared: Shared = .{};
    var reader = std.Io.Reader.fixed("-0.5\nnan\n2\nq\n1\n");
    try readSpeeds(&reader, &shared);
    try std.testing.expectEqual(@as(f32, -0.5), @as(f32, @bitCast(shared.speed_bits.load(.monotonic))));

    var eof = std.Io.Reader.fixed("+1");
    try readSpeeds(&eof, &shared);
    try std.testing.expectEqual(@as(f32, 1), @as(f32, @bitCast(shared.speed_bits.load(.monotonic))));
    try std.testing.expectError(error.InvalidSpeed, parseSpeed("-1.1"));
    try std.testing.expectError(error.InvalidSpeed, parseSpeed("inf"));
}
