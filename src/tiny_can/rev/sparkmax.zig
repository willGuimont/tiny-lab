const std = @import("std");
const can = @import("../can.zig");

pub const frames = @import("frames.zig");
pub const param = @import("param.zig");

pub const heartbeat_id: u32 = 0x01011840;

pub fn heartbeat(enabled: bool) can.CanFrame {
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

// Enables only the SPARKs whose bit is set. Respected only while the SPARK is not locked to the
// primary heartbeat, which is the case over USB (no roboRIO).
pub fn secondaryHeartbeat(enabled_mask: u64) can.CanFrame {
    return (frames.SECONDARY_HEARTBEAT{ .ENABLED_SPARKS_BITFIELD = enabled_mask }).encode(0);
}

pub const Status = struct {
    received_mask: u16 = 0,
    seen_devices_mask: u64 = 0,
    status_0: frames.STATUS_0 = .{},
    status_1: frames.STATUS_1 = .{},
    status_2: frames.STATUS_2 = .{},
    status_3: frames.STATUS_3 = .{},
    status_4: frames.STATUS_4 = .{},
    status_5: frames.STATUS_5 = .{},
    status_6: frames.STATUS_6 = .{},
    status_7: frames.STATUS_7 = .{},
    status_8: frames.STATUS_8 = .{},
    status_9: frames.STATUS_9 = .{},

    pub fn hasStatus(self: Status, index: u4) bool {
        return (self.received_mask & (@as(u16, 1) << index)) != 0;
    }

    pub fn appliedOutput(self: Status) f64 {
        return @as(f64, @floatFromInt(self.status_0.APPLIED_OUTPUT)) * frames.STATUS_0.scaling.APPLIED_OUTPUT.factor;
    }

    pub fn voltage(self: Status) f64 {
        return @as(f64, @floatFromInt(self.status_0.VOLTAGE)) * frames.STATUS_0.scaling.VOLTAGE.factor;
    }

    pub fn current(self: Status) f64 {
        return @as(f64, @floatFromInt(self.status_0.CURRENT)) * frames.STATUS_0.scaling.CURRENT.factor;
    }

    pub fn analogVoltage(self: Status) f64 {
        return @as(f64, @floatFromInt(self.status_3.ANALOG_VOLTAGE)) * frames.STATUS_3.scaling.ANALOG_VOLTAGE.factor;
    }

    pub fn analogVelocity(self: Status) f64 {
        return @as(f64, @floatFromInt(self.status_3.ANALOG_VELOCITY)) * frames.STATUS_3.scaling.ANALOG_VELOCITY.factor;
    }

    pub fn unadjustedDutyCycle(self: Status) f64 {
        return @as(f64, @floatFromInt(self.status_6.UNADJUSTED_DUTY_CYCLE)) * frames.STATUS_6.scaling.UNADJUSTED_DUTY_CYCLE.factor;
    }

    pub fn update(self: *Status, device_id: u6, frame: can.CanFrame) bool {
        if (!frame.extended or frame.remote) return false;

        inline for (0..10) |i| {
            const suffix = &[1]u8{'0' + i};
            const FrameType = @field(frames, "STATUS_" ++ suffix);
            if (FrameType.matches(frame.id)) {
                const src_id: u6 = @truncate(frame.id);
                self.seen_devices_mask |= (@as(u64, 1) << src_id);
                if (src_id != device_id) return false;

                @field(self, "status_" ++ suffix) = FrameType.decode(frame.data[0..frame.dlc]) catch return false;
                self.received_mask |= (@as(u16, 1) << i);
                return true;
            }
        }

        if (frames.LEGACY_STATUS_0.matches(frame.id) or frames.UNIQUE_ID_BROADCAST.matches(frame.id)) {
            const src_id: u6 = @truncate(frame.id);
            self.seen_devices_mask |= (@as(u64, 1) << src_id);
        }
        return false;
    }

    pub fn print(self: Status, device_id: u6) void {
        std.debug.print("=== SPARK MAX Status (device {d}) ===\n", .{device_id});
        std.debug.print("Received status frames mask: 0x{x:0>3}\n", .{self.received_mask});

        const other_mask = self.seen_devices_mask & ~(@as(u64, 1) << device_id);
        if (other_mask != 0) {
            std.debug.print("Notice: seen SPARK frames from other CAN ID(s):", .{});
            for (0..64) |id| {
                if ((other_mask & (@as(u64, 1) << @intCast(id))) != 0) {
                    std.debug.print(" {d}", .{id});
                }
            }
            std.debug.print(" (configured device_id={d})\n", .{device_id});
        }

        if (self.received_mask == 0) {
            std.debug.print("No periodic status frames received yet for device {d}.\n", .{device_id});
            return;
        }

        if (self.hasStatus(0)) {
            std.debug.print(
                "STATUS_0: output={d:.4} voltage={d:.2}V current={d:.2}A temp={d}C hb_lock={} inv={} limits=[hard_f={} hard_r={} soft_f={} soft_r={}]\n",
                .{
                    self.appliedOutput(),
                    self.voltage(),
                    self.current(),
                    self.status_0.MOTOR_TEMPERATURE,
                    self.status_0.PRIMARY_HEARTBEAT_LOCK,
                    self.status_0.INVERTED,
                    self.status_0.HARD_FORWARD_LIMIT_REACHED,
                    self.status_0.HARD_REVERSE_LIMIT_REACHED,
                    self.status_0.SOFT_FORWARD_LIMIT_REACHED,
                    self.status_0.SOFT_REVERSE_LIMIT_REACHED,
                },
            );
        }
        if (self.hasStatus(1)) {
            std.debug.print(
                "STATUS_1: follower={} faults=[motor_type={} sensor={} can={} temp={} drv={} eeprom={} fw={} other={}] warnings=[brownout={} overcurrent={} stall={} has_reset={}]\n",
                .{
                    self.status_1.IS_FOLLOWER,
                    self.status_1.MOTOR_TYPE_FAULT,
                    self.status_1.SENSOR_FAULT,
                    self.status_1.CAN_FAULT,
                    self.status_1.TEMPERATURE_FAULT,
                    self.status_1.DRV_FAULT,
                    self.status_1.ESC_EEPROM_FAULT,
                    self.status_1.FIRMWARE_FAULT,
                    self.status_1.OTHER_FAULT,
                    self.status_1.BROWNOUT_WARNING,
                    self.status_1.OVERCURRENT_WARNING,
                    self.status_1.STALL_WARNING,
                    self.status_1.HAS_RESET_WARNING,
                },
            );
        }
        if (self.hasStatus(2)) {
            std.debug.print(
                "STATUS_2: primary_vel={d:.4} primary_pos={d:.4}\n",
                .{ self.status_2.PRIMARY_ENCODER_VELOCITY, self.status_2.PRIMARY_ENCODER_POSITION },
            );
        }
        if (self.hasStatus(3)) {
            std.debug.print(
                "STATUS_3: analog_v={d:.3}V analog_vel={d:.4} analog_pos={d:.4}\n",
                .{ self.analogVoltage(), self.analogVelocity(), self.status_3.ANALOG_POSITION },
            );
        }
        if (self.hasStatus(4)) {
            std.debug.print(
                "STATUS_4: alt_vel={d:.4} alt_pos={d:.4}\n",
                .{ self.status_4.EXTERNAL_OR_ALT_ENCODER_VELOCITY, self.status_4.EXTERNAL_OR_ALT_ENCODER_POSITION },
            );
        }
        if (self.hasStatus(5)) {
            std.debug.print(
                "STATUS_5: duty_enc_vel={d:.4} duty_enc_pos={d:.4}\n",
                .{ self.status_5.DUTY_CYCLE_ENCODER_VELOCITY, self.status_5.DUTY_CYCLE_ENCODER_POSITION },
            );
        }
        if (self.hasStatus(6)) {
            std.debug.print(
                "STATUS_6: unadjusted_duty={d:.4} period={d} no_signal={}\n",
                .{ self.unadjustedDutyCycle(), self.status_6.DUTY_CYCLE_PERIOD, self.status_6.DUTY_CYCLE_NO_SIGNAL },
            );
        }
        if (self.hasStatus(7)) {
            std.debug.print("STATUS_7: i_accum={d:.4}\n", .{self.status_7.I_ACCUMULATION});
        }
        if (self.hasStatus(8)) {
            std.debug.print(
                "STATUS_8: setpoint={d:.4} at_setpoint={} pid_slot={d}\n",
                .{ self.status_8.SETPOINT, self.status_8.IS_AT_SETPOINT, self.status_8.SELECTED_PID_SLOT },
            );
        }
        if (self.hasStatus(9)) {
            std.debug.print(
                "STATUS_9: maxmotion_pos={d:.4} maxmotion_vel={d:.4}\n",
                .{ self.status_9.MAXMOTION_POSITION_SETPOINT, self.status_9.MAXMOTION_VELOCITY_SETPOINT },
            );
        }
    }
};

/// STATUS_0..8. Frames 2-8 (encoder position, PID setpoint, I accumulator) are off by default.
pub const default_status_mask: u16 = 0x1ff;

pub fn setStatusesEnabled(device_id: u6, mask: u16) can.CanFrame {
    return (frames.SET_STATUSES_ENABLED{ .MASK = mask, .ENABLED_BITFIELD = mask }).encode(device_id);
}

pub fn clearFaults(device_id: u6) can.CanFrame {
    return (frames.CLEAR_FAULTS{}).encode(device_id);
}

pub fn persistParameters(device_id: u6) can.CanFrame {
    return (frames.PERSIST_PARAMETERS{ .MAGIC_NUMBER = 15011 }).encode(device_id);
}

pub fn resetSafeParameters(device_id: u6) can.CanFrame {
    return (frames.RESET_SAFE_PARAMETERS{ .MAGIC_NUMBER = 36292 }).encode(device_id);
}

pub fn setEncoderPosition(device_id: u6, position: f32) can.CanFrame {
    return (frames.SET_PRIMARY_ENCODER_POSITION{ .POSITION = position, .DATA_TYPE = 3 }).encode(device_id);
}

pub fn writeParameter(device_id: u6, id: u8, bits: u32) can.CanFrame {
    return (frames.PARAMETER_WRITE{ .PARAMETER_ID = id, .VALUE = bits }).encode(device_id);
}

const read_base = frames.READ_PARAMETER_0_AND_1.arb_id;
const read_stride = frames.READ_PARAMETER_2_AND_3.arb_id - read_base;

/// RTR request for the pair of parameters containing `id`; the reply carries both values.
pub fn readParameterRequest(device_id: u6, id: u8) can.CanFrame {
    var frame = (frames.READ_PARAMETER_0_AND_1{}).encode(device_id);
    frame.id += @as(u32, id / 2) * read_stride;
    return frame;
}

/// Last known raw parameter values, learned from read replies and write responses.
pub const Params = struct {
    values: [256]?u32 = @splat(null),

    pub fn get(self: *const Params, comptime P: type) ?P.Value {
        const bits = self.values[P.id] orelse return null;
        return switch (P.Value) {
            f32 => @bitCast(bits),
            bool => bits != 0,
            else => bits,
        };
    }

    pub const Response = union(enum) {
        write: frames.PARAMETER_WRITE_RESPONSE,
        reset: frames.RESET_SAFE_PARAMETERS_RESPONSE,
    };

    /// Returns the parameter response if `frame` is one.
    pub fn update(self: *Params, device_id: u6, frame: can.CanFrame) ?Response {
        if (!frame.extended or frame.remote or @as(u6, @truncate(frame.id)) != device_id) return null;
        const api = frame.id & ~@as(u32, 0x3f);
        const data = frame.data[0..frame.dlc];

        if (frames.PARAMETER_WRITE_RESPONSE.matches(frame.id)) {
            const response = frames.PARAMETER_WRITE_RESPONSE.decode(data) catch return null;
            // VALUE is the current value, even when the write failed.
            if (response.RESULT_CODE != 1) self.values[response.PARAMETER_ID] = response.VALUE;
            return .{ .write = response };
        }
        if (frames.RESET_SAFE_PARAMETERS_RESPONSE.matches(frame.id)) {
            const response = frames.RESET_SAFE_PARAMETERS_RESPONSE.decode(data) catch return null;
            if (response.RESULT_CODE == 0) self.values = @splat(null);
            return .{ .reset = response };
        }
        if (api >= read_base and api < read_base + 128 * read_stride and (api - read_base) % read_stride == 0) {
            const reply = frames.READ_PARAMETER_0_AND_1.decode(data) catch return null;
            const first: u8 = @intCast((api - read_base) / read_stride * 2);
            self.values[first] = reply.FIRST_PARAMETER_VALUE;
            self.values[first + 1] = reply.SECOND_PARAMETER_VALUE;
        }
        return null;
    }
};
