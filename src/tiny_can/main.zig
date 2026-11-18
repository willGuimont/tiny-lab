const std = @import("std");
const can = @import("can.zig");
const spark = @import("rev/sparkmax.zig");
const tiny_lab = @import("tiny_lab");

const posix = std.posix;

const period_ms = 20;
const default_baud = "115200";

pub const Mode = enum(u1) {
    duty_cycle = 0,
    position = 1,
};

pub const Setpoint = packed struct(u64) {
    value_bits: u32 = @bitCast(@as(f32, 0)),
    mode: Mode = .duty_cycle,
    _padding: u31 = 0,

    pub fn dutyCycle(speed: f32) Setpoint {
        return .{ .value_bits = @bitCast(speed), .mode = .duty_cycle };
    }

    pub fn position(pos: f32) Setpoint {
        return .{ .value_bits = @bitCast(pos), .mode = .position };
    }

    pub fn value(self: Setpoint) f32 {
        return @bitCast(self.value_bits);
    }

    pub fn encode(self: Setpoint, device_id: u6) can.CanFrame {
        return switch (self.mode) {
            .duty_cycle => (spark.frames.DUTY_CYCLE_SETPOINT{ .SETPOINT = self.value() }).encode(device_id),
            .position => (spark.frames.POSITION_SETPOINT{ .SETPOINT = self.value() }).encode(device_id),
        };
    }
};

pub const Command = union(enum) {
    empty,
    setpoint: Setpoint,
    status,
    help,
    quit,
};

pub fn parseSpeed(line: []const u8) !f32 {
    const value = try std.fmt.parseFloat(f32, std.mem.trim(u8, line, " \t\r\n"));
    if (!std.math.isFinite(value) or value < -1 or value > 1) return error.InvalidSpeed;
    return value;
}

pub fn parsePosition(line: []const u8) !f32 {
    const value = try std.fmt.parseFloat(f32, std.mem.trim(u8, line, " \t\r\n"));
    if (!std.math.isFinite(value)) return error.InvalidPosition;
    return value;
}

pub fn parseCommand(line: []const u8) !Command {
    const text = std.mem.trim(u8, line, " \t\r\n");
    if (text.len == 0) return .empty;
    if (std.mem.eql(u8, text, "q") or std.mem.eql(u8, text, "quit")) return .quit;
    if (std.mem.eql(u8, text, "x") or std.mem.eql(u8, text, "stop")) return .{ .setpoint = .dutyCycle(0) };
    if (std.mem.eql(u8, text, "h") or std.mem.eql(u8, text, "help")) return .help;
    if (std.mem.eql(u8, text, "?") or std.mem.eql(u8, text, "i") or std.mem.eql(u8, text, "status") or std.mem.eql(u8, text, "s"))
        return .status;

    if (text[0] == 's' or text[0] == 'S') return .{ .setpoint = .dutyCycle(try parseSpeed(text[1..])) };
    if (text[0] == 'p' or text[0] == 'P') return .{ .setpoint = .position(try parsePosition(text[1..])) };

    return .{ .setpoint = .dutyCycle(try parseSpeed(text)) };
}

fn printHelp() void {
    std.debug.print(
        \\Commands:
        \\  s<val>   Set duty cycle speed in [-1, 1] (e.g. s0.5, s-0.5)
        \\  p<val>   Set target position (e.g. p10.0, p-2.5)
        \\  x        Stop motor (duty cycle = 0)
        \\  ? / i    Print periodic status frames (also: status, or bare s)
        \\  h        Print this help
        \\  q        Stop and quit
        \\
    , .{});
}

const Shared = struct {
    setpoint_bits: std.atomic.Value(u64) = .init(@bitCast(Setpoint.dutyCycle(0))),
    stop: std.atomic.Value(bool) = .init(false),
    status_mutex: std.atomic.Mutex = .unlocked,
    status: spark.Status = .{},
    failure: ?anyerror = null, // Read by main only after joining the worker.

    fn loadSetpoint(self: *const Shared) Setpoint {
        return @bitCast(self.setpoint_bits.load(.monotonic));
    }

    fn storeSetpoint(self: *Shared, setpoint: Setpoint) void {
        self.setpoint_bits.store(@bitCast(setpoint), .monotonic);
    }

    fn snapshotStatus(self: *Shared) spark.Status {
        while (!self.status_mutex.tryLock()) std.atomic.spinLoopHint();
        defer self.status_mutex.unlock();
        return self.status;
    }

    fn updateStatus(self: *Shared, device_id: u6, frame: can.CanFrame) void {
        while (!self.status_mutex.tryLock()) std.atomic.spinLoopHint();
        defer self.status_mutex.unlock();
        _ = self.status.update(device_id, frame);
    }
};

fn readCommands(reader: *std.Io.Reader, device_id: u6, shared: *Shared) !void {
    while (!shared.stop.load(.monotonic)) {
        const line = (reader.takeDelimiter('\n') catch |err| switch (err) {
            error.StreamTooLong => return error.InputTooLong,
            else => return err,
        }) orelse return;

        const cmd = parseCommand(line) catch {
            std.debug.print("Invalid command. Use s<speed [-1,1]>, p<pos>, x (stop), ? (status), h (help), q (quit).\n", .{});
            continue;
        };

        switch (cmd) {
            .empty => continue,
            .quit => return,
            .help => printHelp(),
            .setpoint => |sp| {
                shared.storeSetpoint(sp);
                std.debug.print("{s}: {d}\n", .{ @tagName(sp.mode), sp.value() });
            },
            .status => {
                const sp = shared.loadSetpoint();
                std.debug.print("Control: mode={s} target={d:.4}\n", .{ @tagName(sp.mode), sp.value() });
                shared.snapshotStatus().print(device_id);
            },
        }
    }
}

fn serialLoop(io: std.Io, serial: std.Io.File, device_id: u6, shared: *Shared) !void {
    try can.initSlcan1mbps(io, serial);

    var next_send = std.Io.Clock.awake.now(io).toMilliseconds();
    var descriptors = [_]posix.pollfd{
        .{ .fd = serial.handle, .events = posix.POLL.IN },
    };
    var parser: can.SlcanParser = .{};

    while (!shared.stop.load(.monotonic)) {
        const now = std.Io.Clock.awake.now(io).toMilliseconds();
        if (now >= next_send) {
            try can.sendFrame(io, serial, spark.heartbeat(true));
            try can.sendFrame(io, serial, spark.secondaryHeartbeat(@as(u64, 1) << device_id));
            try can.sendFrame(io, serial, shared.loadSetpoint().encode(device_id));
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
            for (replies[0..count]) |byte| {
                if (parser.feed(byte)) |frame| shared.updateStatus(device_id, frame);
            }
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
    try can.sendFrame(io, serial, Setpoint.dutyCycle(0).encode(device_id));
    try can.sendFrame(io, serial, spark.heartbeat(false));
    try can.sendFrame(io, serial, spark.secondaryHeartbeat(0));
    try serial.writeStreamingAll(io, can.SLCANCommands.Close.encode());
}

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();

    const path = args.next() orelse return error.MissingSerialPath;
    const arg2 = args.next();
    const arg3 = args.next();
    if (args.next() != null) return error.UnexpectedArgument;

    var baud: []const u8 = default_baud;
    var device_id: u6 = 1;
    if (arg2) |first_opt| {
        if (arg3) |second_opt| {
            baud = first_opt;
            device_id = try std.fmt.parseInt(u6, second_opt, 10);
        } else if (std.fmt.parseInt(u6, first_opt, 10)) |parsed_id| {
            device_id = parsed_id;
        } else |_| {
            baud = first_opt;
        }
    }

    const serial = try tiny_lab.serial.openSerial(init.io, path, baud);
    defer serial.close(init.io);

    var shared: Shared = .{};
    const thread = try std.Thread.spawn(.{}, worker, .{ init.io, serial, device_id, &shared });

    std.debug.print(
        "Device {d}, serial {s} baud, CAN 1 Mbit/s.\nCommands: s<speed [-1,1]>, p<pos>, x (stop), ? (status), h (help), q (quit).\nPrimary heartbeat enables all devices on this bus; secondary heartbeat enables device {d} when not locked (e.g. USB).\n",
        .{ device_id, baud, device_id },
    );

    var buffer: [64]u8 = undefined;
    var stdin = std.Io.File.stdin().readerStreaming(init.io, &buffer);
    const input_result = readCommands(&stdin.interface, device_id, &shared);
    shared.stop.store(true, .monotonic);
    thread.join();

    try input_result;
    if (shared.failure) |err| return err;
}
