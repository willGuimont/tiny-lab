const std = @import("std");
const can = @import("can.zig");
const spark = @import("rev/sparkmax.zig");
const tiny_lab = @import("tiny_lab");

const posix = std.posix;

const period_ms = 20;
const default_baud = "115200";

pub const Mode = enum(u2) {
    duty_cycle = 0,
    position = 1,
    velocity = 2,
};

pub const Setpoint = packed struct(u64) {
    value_bits: u32 = @bitCast(@as(f32, 0)),
    mode: Mode = .duty_cycle,
    _padding: u30 = 0,

    pub fn dutyCycle(speed: f32) Setpoint {
        return .{ .value_bits = @bitCast(speed), .mode = .duty_cycle };
    }

    pub fn position(pos: f32) Setpoint {
        return .{ .value_bits = @bitCast(pos), .mode = .position };
    }

    pub fn velocity(vel: f32) Setpoint {
        return .{ .value_bits = @bitCast(vel), .mode = .velocity };
    }

    pub fn value(self: Setpoint) f32 {
        return @bitCast(self.value_bits);
    }

    pub fn encode(self: Setpoint, device_id: u6) can.CanFrame {
        return switch (self.mode) {
            .duty_cycle => (spark.frames.DUTY_CYCLE_SETPOINT{ .SETPOINT = self.value() }).encode(device_id),
            .position => (spark.frames.POSITION_SETPOINT{ .SETPOINT = self.value() }).encode(device_id),
            .velocity => (spark.frames.VELOCITY_SETPOINT{ .SETPOINT = self.value() }).encode(device_id),
        };
    }
};

/// Parameters settable with `<name> <value>`, shown by the status command.
const settings = .{
    .{ "kp", spark.param.P_0 },
    .{ "ki", spark.param.I_0 },
    .{ "kd", spark.param.D_0 },
    .{ "kf", spark.param.F_0 },
    .{ "sensor", spark.param.Closed_Loop_Control_Sensor },
    .{ "motor", spark.param.Motor_Type },
    .{ "cpr", spark.param.Encoder_Counts_Per_Rev },
    .{ "enc_inverted", spark.param.Encoder_Inverted },
};

pub const Command = union(enum) {
    empty,
    setpoint: Setpoint,
    write: struct { id: u8, bits: u32 },
    status,
    raw,
    watch,
    zero,
    clear_faults,
    save,
    reset_params,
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

fn parseBits(comptime T: type, text: []const u8) !u32 {
    return switch (T) {
        f32 => @bitCast(try parsePosition(text)),
        bool => @intFromBool(try std.fmt.parseInt(u1, text, 10) == 1),
        else => std.fmt.parseInt(u32, text, 10),
    };
}

pub fn parseCommand(line: []const u8) !Command {
    const text = std.mem.trim(u8, line, " \t\r\n");
    if (text.len == 0) return .empty;
    const eql = std.mem.eql;
    if (eql(u8, text, "q") or eql(u8, text, "quit")) return .quit;
    if (eql(u8, text, "x") or eql(u8, text, "stop")) return .{ .setpoint = .dutyCycle(0) };
    if (eql(u8, text, "h") or eql(u8, text, "help")) return .help;
    if (eql(u8, text, "?") or eql(u8, text, "i") or eql(u8, text, "status") or eql(u8, text, "s")) return .status;
    if (eql(u8, text, "raw")) return .raw;
    if (eql(u8, text, "w") or eql(u8, text, "watch")) return .watch;
    if (eql(u8, text, "zero")) return .zero;
    if (eql(u8, text, "clear")) return .clear_faults;
    if (eql(u8, text, "save")) return .save;
    if (eql(u8, text, "reset")) return .reset_params;

    const space = std.mem.indexOfAny(u8, text, " \t") orelse text.len;
    inline for (settings) |setting| {
        if (eql(u8, text[0..space], setting[0]))
            return .{ .write = .{ .id = setting[1].id, .bits = try parseBits(setting[1].Value, std.mem.trim(u8, text[space..], " \t")) } };
    }

    if (text[0] == 's' or text[0] == 'S') return .{ .setpoint = .dutyCycle(try parseSpeed(text[1..])) };
    if (text[0] == 'p' or text[0] == 'P') return .{ .setpoint = .position(try parsePosition(text[1..])) };
    if (text[0] == 'v' or text[0] == 'V') return .{ .setpoint = .velocity(try parsePosition(text[1..])) };

    return .{ .setpoint = .dutyCycle(try parseSpeed(text)) };
}

fn printHelp() void {
    std.debug.print(
        \\Commands:
        \\  s<val>          Duty cycle in [-1, 1] (e.g. s0.5, s-0.5)
        \\  p<val>          Position setpoint (e.g. p10.0, p-2.5)
        \\  v<val>          Velocity setpoint (e.g. v500)
        \\  x               Stop motor (duty cycle = 0)
        \\  kp|ki|kd|kf <v> Set PID slot 0 gain (e.g. kp 0.1)
        \\  sensor <n>      Closed loop sensor: 0 none, 1 main encoder, 2 analog, 3 alt encoder, 4 duty cycle
        \\  motor <n>       Motor type: 0 brushed, 1 brushless
        \\  cpr <n>         Main encoder counts per revolution
        \\  enc_inverted <0|1>  Invert the main encoder
        \\  save            Persist parameters to flash
        \\  reset           Reset safe parameters to defaults
        \\  zero            Set the encoder position to 0
        \\  clear           Clear sticky faults
        \\  ? / i           Status: position, output, configuration, faults
        \\  raw             Dump all received status frames
        \\  w               Toggle live position/output line
        \\  h               Print this help
        \\  q               Stop and quit
        \\
    , .{});
}

const Shared = struct {
    setpoint_bits: std.atomic.Value(u64) = .init(@bitCast(Setpoint.dutyCycle(0))),
    stop: std.atomic.Value(bool) = .init(false),
    watch: std.atomic.Value(bool) = .init(false),
    mutex: std.atomic.Mutex = .unlocked,
    // Guarded by `mutex`.
    status: spark.Status = .{},
    params: spark.Params = .{},
    outbox: [32]can.CanFrame = undefined,
    outbox_len: usize = 0,
    failure: ?anyerror = null, // Read by main only after joining the worker.

    fn lock(self: *Shared) void {
        while (!self.mutex.tryLock()) std.atomic.spinLoopHint();
    }

    fn loadSetpoint(self: *const Shared) Setpoint {
        return @bitCast(self.setpoint_bits.load(.monotonic));
    }

    fn storeSetpoint(self: *Shared, setpoint: Setpoint) void {
        self.setpoint_bits.store(@bitCast(setpoint), .monotonic);
    }

    /// Queues a frame for the serial worker.
    fn send(self: *Shared, frame: can.CanFrame) void {
        self.lock();
        defer self.mutex.unlock();
        if (self.outbox_len == self.outbox.len) return std.debug.print("Warning: CAN outbox full, frame dropped\n", .{});
        self.outbox[self.outbox_len] = frame;
        self.outbox_len += 1;
    }

    fn clearParams(self: *Shared) void {
        self.lock();
        defer self.mutex.unlock();
        self.params = .{};
    }

    fn snapshot(self: *Shared) struct { spark.Status, spark.Params } {
        self.lock();
        defer self.mutex.unlock();
        return .{ self.status, self.params };
    }
};

fn requestSettings(shared: *Shared, device_id: u6) void {
    inline for (settings) |setting| shared.send(spark.readParameterRequest(device_id, setting[1].id));
}

fn printSetting(params: *const spark.Params, comptime P: type) void {
    const value = params.get(P) orelse return std.debug.print("?", .{});
    const Enum = switch (P) {
        spark.param.Closed_Loop_Control_Sensor => spark.param.Sensor,
        spark.param.Motor_Type => spark.param.MotorType,
        else => void,
    };
    if (Enum != void) if (std.enums.fromInt(Enum, value)) |e| return std.debug.print("{s}", .{@tagName(e)});
    switch (P.Value) {
        f32 => std.debug.print("{d}", .{value}),
        else => std.debug.print("{any}", .{value}),
    }
}

fn printSummary(setpoint: Setpoint, status: spark.Status, params: *const spark.Params) void {
    const pos = status.status_2.PRIMARY_ENCODER_POSITION;
    const vel = status.status_2.PRIMARY_ENCODER_VELOCITY;
    std.debug.print("Command  {s} {d:.4}  device setpoint={d:.4} at_setpoint={}\n", .{ @tagName(setpoint.mode), setpoint.value(), status.status_8.SETPOINT, status.status_8.IS_AT_SETPOINT });
    std.debug.print("Encoder  pos={d:.4} vel={d:.2}\n", .{ pos, vel });
    std.debug.print("Output   applied={d:.4} current={d:.2}A bus={d:.2}V i_accum={d:.4}\n", .{ status.appliedOutput(), status.current(), status.voltage(), status.status_7.I_ACCUMULATION });
    std.debug.print("Config  ", .{});
    inline for (settings) |setting| {
        std.debug.print(" {s}=", .{setting[0]});
        printSetting(params, setting[1]);
    }
    std.debug.print("\nFaults  ", .{});
    var any = false;
    inline for (@typeInfo(spark.frames.STATUS_1).@"struct".field_names) |name| {
        if (comptime std.mem.endsWith(u8, name, "_FAULT")) if (@field(status.status_1, name)) {
            std.debug.print(" {s}", .{name});
            any = true;
        };
    }
    std.debug.print("{s}\n", .{if (any) "" else " none"});

    if (status.received_mask == 0) std.debug.print("! No status frames received: check wiring, CAN ID and power.\n", .{});
    if (params.get(spark.param.P_0) == null) std.debug.print("! Parameters not read back (firmware may not support it); written values still show.\n", .{});
    if (params.get(spark.param.Closed_Loop_Control_Sensor) == 0) std.debug.print("! Closed loop sensor is none: try `sensor 1`.\n", .{});
    if (params.get(spark.param.P_0) == 0 and params.get(spark.param.I_0) == 0 and params.get(spark.param.D_0) == 0 and params.get(spark.param.F_0) == 0)
        std.debug.print("! All PID gains are 0, so closed-loop output is 0: try `kp 0.1`.\n", .{});
}

fn readCommands(io: std.Io, reader: *std.Io.Reader, device_id: u6, shared: *Shared) !void {
    while (!shared.stop.load(.monotonic)) {
        const line = (reader.takeDelimiter('\n') catch |err| switch (err) {
            error.StreamTooLong => return error.InputTooLong,
            else => return err,
        }) orelse return;

        const cmd = parseCommand(line) catch {
            std.debug.print("Invalid command. Type h for help.\n", .{});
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
            // The worker prints the write response.
            .write => |w| shared.send(spark.writeParameter(device_id, w.id, w.bits)),
            .status => {
                requestSettings(shared, device_id);
                io.sleep(.fromMilliseconds(150), .awake) catch {};
                const status, const params = shared.snapshot();
                printSummary(shared.loadSetpoint(), status, &params);
            },
            .raw => {
                const status, _ = shared.snapshot();
                status.print(device_id);
            },
            .watch => {
                shared.watch.store(!shared.watch.load(.monotonic), .monotonic);
            },
            .zero => shared.send(spark.setEncoderPosition(device_id, 0)),
            .clear_faults => shared.send(spark.clearFaults(device_id)),
            .save => shared.send(spark.persistParameters(device_id)),
            .reset_params => {
                shared.clearParams();
                shared.send(spark.resetSafeParameters(device_id));
            },
        }
    }
}

fn printWriteResponse(response: spark.frames.PARAMETER_WRITE_RESPONSE) void {
    const result = if (response.RESULT_CODE == 0) "ok" else "failed";
    inline for (settings) |setting| {
        if (setting[1].id == response.PARAMETER_ID) {
            var params: spark.Params = .{};
            params.values[response.PARAMETER_ID] = response.VALUE;
            std.debug.print("{s} = ", .{setting[0]});
            printSetting(&params, setting[1]);
            return std.debug.print(" ({s})\n", .{result});
        }
    }
    std.debug.print("parameter {d} = 0x{x} ({s})\n", .{ response.PARAMETER_ID, response.VALUE, result });
}

fn serialLoop(io: std.Io, serial: std.Io.File, device_id: u6, shared: *Shared) !void {
    try can.initSlcan1mbps(io, serial);

    var next_send = std.Io.Clock.awake.now(io).toMilliseconds();
    var tick: u32 = 0;
    var startup_reset_sent = false;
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
            // Every second: re-enable status frames (lost if the SPARK resets).
            if (tick % 50 == 0) try can.sendFrame(io, serial, spark.setStatusesEnabled(device_id, spark.default_status_mask));
            // Every 200 ms: live line.
            if (tick % 10 == 0 and shared.watch.load(.monotonic)) {
                const status, _ = shared.snapshot();
                const sp = shared.loadSetpoint();
                std.debug.print("{s}={d:.3} pos={d:.4} vel={d:.2} out={d:.3} i_accum={d:.4}\n", .{ @tagName(sp.mode), sp.value(), status.status_2.PRIMARY_ENCODER_POSITION, status.status_2.PRIMARY_ENCODER_VELOCITY, status.appliedOutput(), status.status_7.I_ACCUMULATION });
            }
            tick +%= 1;
            next_send = now + period_ms;
        }

        shared.lock();
        const outbox = shared.outbox;
        const outbox_len = shared.outbox_len;
        shared.outbox_len = 0;
        shared.mutex.unlock();
        for (outbox[0..outbox_len]) |frame| try can.sendFrame(io, serial, frame);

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
                const frame = parser.feed(byte) orelse continue;
                shared.lock();
                const got_status = shared.status.update(device_id, frame);
                const response = shared.params.update(device_id, frame);
                shared.mutex.unlock();
                if (got_status and !startup_reset_sent) {
                    startup_reset_sent = true;
                    try can.sendFrame(io, serial, spark.resetSafeParameters(device_id));
                }
                if (response) |r| switch (r) {
                    .write => |w| printWriteResponse(w),
                    .reset => |reset| {
                        const result = if (reset.RESULT_CODE == 0) "ok" else "failed";
                        std.debug.print("reset params ({s})\n", .{result});
                        if (reset.RESULT_CODE == 0) {
                            try can.sendFrame(io, serial, spark.setStatusesEnabled(device_id, spark.default_status_mask));
                            requestSettings(shared, device_id);
                        }
                    },
                };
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
        "Device {d}, serial {s} baud, CAN 1 Mbit/s.\nCommands: s<duty>, p<pos>, v<vel>, kp/ki/kd/kf <gain>, ? (status), w (watch), h (help), q (quit).\nPrimary heartbeat enables all devices on this bus; secondary heartbeat enables device {d} when not locked (e.g. USB).\n",
        .{ device_id, baud, device_id },
    );

    var buffer: [64]u8 = undefined;
    var stdin = std.Io.File.stdin().readerStreaming(init.io, &buffer);
    const input_result = readCommands(init.io, &stdin.interface, device_id, &shared);
    shared.stop.store(true, .monotonic);
    thread.join();

    try input_result;
    if (shared.failure) |err| return err;
}
