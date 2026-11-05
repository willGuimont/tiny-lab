const std = @import("std");

pub const Limits = struct {
    const Self = @This();

    min: f32,
    max: f32,

    pub fn clamp(self: Self, value: f32) f32 {
        return std.math.clamp(value, self.min, self.max);
    }
};

pub const IntegralZoneAction = enum {
    // Reset when |error| exceeds the zone
    reset,
    // Just integrate
    hold,
};

pub const DerivativeMode = enum {
    // Differentiate error
    err,
    // Differentiate -measurement
    measurement,
};

pub const AntiWindup = enum {
    // Always integrate
    none,
    // Suppress integration if it would increase output saturation
    conditional,
};

pub const Config = struct {
    kp: f32 = 0,
    ki: f32 = 0,
    kd: f32 = 0,

    integral_zone: ?f32 = null,
    integral_zone_action: IntegralZoneAction = .reset,
    integral_limit: ?f32 = null,
    anti_windup: AntiWindup = .conditional,
    derivative_mode: DerivativeMode = .measurement,
    /// Low-pass time constant (seconds). Implemented with backward Euler: alpha = dt / (tau + dt).
    derivative_filter_tau: ?f32 = null,
    output_limits: ?Limits = null,
    /// Maximum change in output units per second; null disables slew limiting.
    slew_rate: ?f32 = null,
    /// Period for shortest-path error (e.g., 2*pi for angles in radians).
    wrap_period: ?f32 = null,
    /// Absolute error tolerance used only by atSetpoint().
    tolerance: ?f32 = null,
};

pub const Input = struct {
    setpoint: f32,
    measurement: f32,
    dt: f32,
    /// External model, expressed in exactly the same units as PID output.
    feedforward: f32 = 0,
};

pub const State = struct {
    integral: f32 = 0,
    derivative: f32 = 0,
    err: f32 = 0,
    output: f32 = 0,
    p: f32 = 0,
    i: f32 = 0,
    d: f32 = 0,
    unsaturated_output: f32 = 0,
    previous_error: ?f32 = null,
    previous_measurement: ?f32 = null,
};

pub const PID = struct {
    const Self = @This();

    config: Config,
    state: State = .{},

    pub fn init(config: Config) Self {
        validate(config);
        return .{ .config = config };
    }

    fn validate(c: Config) void {
        std.debug.assert(std.math.isFinite(c.kp));
        std.debug.assert(std.math.isFinite(c.ki));
        std.debug.assert(std.math.isFinite(c.kd));
        if (c.integral_zone) |v| std.debug.assert(std.math.isFinite(v) and v >= 0);
        if (c.integral_limit) |v| std.debug.assert(std.math.isFinite(v) and v >= 0);
        if (c.derivative_filter_tau) |v| std.debug.assert(std.math.isFinite(v) and v >= 0);
        if (c.slew_rate) |v| std.debug.assert(std.math.isFinite(v) and v >= 0);
        if (c.wrap_period) |v| std.debug.assert(std.math.isFinite(v) and v > 0);
        if (c.tolerance) |v| std.debug.assert(std.math.isFinite(v) and v >= 0);
        if (c.output_limits) |limits| {
            std.debug.assert(std.math.isFinite(limits.min));
            std.debug.assert(std.math.isFinite(limits.max));
            std.debug.assert(limits.min <= limits.max);
        }
    }

    pub fn reset(self: *Self, initial_output: f32) void {
        std.debug.assert(std.math.isFinite(initial_output));
        self.state = .{ .output = initial_output };
    }

    pub fn atSetpoint(self: *const Self) bool {
        const tolerance = self.config.tolerance orelse return false;
        return self.state.previous_error != null and
            @abs(self.state.err) <= tolerance;
    }

    fn difference(a: f32, b: f32, period: ?f32) f32 {
        const delta = @as(f64, a) - @as(f64, b);
        if (period) |p| {
            const wide_period: f64 = p;
            return @floatCast(@mod(delta + 0.5 * wide_period, wide_period) - 0.5 * wide_period);
        }
        return @floatCast(delta);
    }

    pub fn update(self: *Self, input: Input) f32 {
        const c = self.config;
        const s = &self.state;
        std.debug.assert(std.math.isFinite(input.dt) and input.dt > 0);
        std.debug.assert(std.math.isFinite(input.setpoint));
        std.debug.assert(std.math.isFinite(input.measurement));
        std.debug.assert(std.math.isFinite(input.feedforward));

        const error_value = difference(input.setpoint, input.measurement, c.wrap_period);

        // Derivative. First sample has no historical observation, so D = 0.
        const raw_derivative: f32 = switch (c.derivative_mode) {
            .err => if (s.previous_error) |prev|
                difference(error_value, prev, c.wrap_period) / input.dt
            else
                0,
            .measurement => if (s.previous_measurement) |prev|
                -difference(input.measurement, prev, c.wrap_period) / input.dt
            else
                0,
        };

        if (c.derivative_filter_tau) |tau| {
            const alpha = input.dt / (tau + input.dt);
            s.derivative += alpha * (raw_derivative - s.derivative);
        } else {
            s.derivative = raw_derivative;
        }

        const p = c.kp * error_value;
        const d = c.kd * s.derivative;

        // Candidate integral, with a zone gate and independent accumulator cap.
        const inside_zone = if (c.integral_zone) |zone|
            @abs(error_value) <= zone
        else
            true;
        var next_integral = s.integral;
        if (inside_zone) {
            next_integral += error_value * input.dt;
        } else if (c.integral_zone_action == .reset) {
            next_integral = 0;
        }

        if (c.integral_limit) |limit| {
            next_integral = std.math.clamp(next_integral, -limit, limit);
        }

        // Conditional integration: reject only increments that push further into output saturation.
        if (inside_zone and c.anti_windup == .conditional) {
            if (c.output_limits) |limits| {
                const trial = p + c.ki * next_integral + d + input.feedforward;
                const change_i_output = c.ki * (next_integral - s.integral);
                if ((trial > limits.max and change_i_output > 0) or
                    (trial < limits.min and change_i_output < 0))
                {
                    next_integral = s.integral;
                }
            }
        }
        s.integral = next_integral;

        const i = c.ki * s.integral;
        const unsaturated = p + i + d + input.feedforward;
        var output = unsaturated;

        if (c.output_limits) |limits| output = limits.clamp(output);
        if (c.slew_rate) |rate| {
            const max_change = rate * input.dt;
            output = std.math.clamp(
                output,
                s.output - max_change,
                s.output + max_change,
            );
        }
        if (c.output_limits) |limits| output = limits.clamp(output);

        s.err = error_value;
        s.previous_error = error_value;
        s.previous_measurement = input.measurement;
        s.p = p;
        s.i = i;
        s.d = d;
        s.unsaturated_output = unsaturated;
        s.output = output;
        return output;
    }
};
