const std = @import("std");

pub const CanFrame = struct {
    id: u32,
    extended: bool,
    remote: bool,
    dlc: u8,
    data: [8]u8,
    timestamp_ms: ?u16 = null,
};

pub const SLCANCommands = enum {
    Close,
    Open,
    OpenListen,
    Set125kbps,
    Set250kbps,
    Set500kbps,
    Set1mbps,
    EnableTimestamp,
    DisableTimestamp,
    ReadControllerStatusFlag,
    QueryVersion,

    pub fn encode(self: @This()) []const u8 {
        return switch (self) {
            .Close => "C\r",
            .Open => "O\r",
            .OpenListen => "L\r",
            .Set125kbps => "S4\r",
            .Set250kbps => "S5\r",
            .Set500kbps => "S6\r",
            .Set1mbps => "S8\r",
            .EnableTimestamp => "Z1\r",
            .DisableTimestamp => "Z0\r",
            .ReadControllerStatusFlag => "F\r",
            .QueryVersion => "V\r",
        };
    }
};

pub fn encodeSlcan(frame: CanFrame, buf: []u8) ![]const u8 {
    if (frame.dlc > 8) return error.InvalidDlc;
    if (frame.id > (if (frame.extended) @as(u32, 0x1FFFFFFF) else 0x7FF))
        return error.InvalidIdentifier;

    const prefix: u8 = if (frame.extended)
        (if (frame.remote) @as(u8, 'R') else 'T')
    else
        (if (frame.remote) @as(u8, 'r') else 't');

    var pos: usize = 0;

    // Header
    const header = if (frame.extended)
        try std.mem.print(buf, "{c}{X:0>8}{X}", .{ prefix, frame.id, frame.dlc })
    else
        try std.mem.print(buf, "{c}{X:0>3}{X}", .{ prefix, frame.id, frame.dlc });
    pos += header.len;

    // Payload
    if (!frame.remote) {
        const payload = try std.mem.print(
            buf[pos..],
            "{X}",
            .{frame.data[0..frame.dlc]},
        );
        pos += payload.len;
    }

    // Optional timestamp
    if (frame.timestamp_ms) |ts| {
        const timestamp = try std.mem.print(buf[pos..], "{X:0>4}", .{ts});
        pos += timestamp.len;
    }

    // Terminator
    if (pos >= buf.len) return error.NoSpaceLeft;
    buf[pos] = '\r';

    return buf[0 .. pos + 1];
}

pub fn decodeSlcan(line: []const u8) !CanFrame {
    const terminator_len: usize = if (std.mem.endsWith(u8, line, "\r\n")) 2 else if (std.mem.endsWith(u8, line, "\r")) 1 else return error.MissingTerminator;

    const s = line[0 .. line.len - terminator_len];
    if (s.len == 0) return error.InvalidLength;

    const extended = switch (s[0]) {
        't', 'r' => false,
        'T', 'R' => true,
        else => return error.InvalidType,
    };
    const remote = s[0] == 'r' or s[0] == 'R';

    const id_end: usize = if (extended) 9 else 4;
    if (s.len <= id_end) return error.InvalidLength;

    const dlc_char = s[id_end];
    if (dlc_char < '0' or dlc_char > '8')
        return error.InvalidDlc;

    const dlc: u8 = dlc_char - '0';
    const data_start = id_end + 1;
    const data_end = data_start + (if (remote) @as(usize, 0) else @as(usize, dlc) * 2);

    if (s.len != data_end and s.len != data_end + 4)
        return error.InvalidLength;

    // SLCAN requires hexadecimal digits only.
    for (s[1..]) |c| {
        switch (c) {
            '0'...'9', 'A'...'F', 'a'...'f' => {},
            else => return error.InvalidHex,
        }
    }

    const id = try std.fmt.parseInt(u32, s[1..id_end], 16);
    if (id > (if (extended) @as(u32, 0x1FFFFFFF) else 0x7FF))
        return error.InvalidIdentifier;

    var frame = CanFrame{
        .id = id,
        .extended = extended,
        .remote = remote,
        .dlc = dlc,
        .data = @splat(0),
    };

    if (!remote) {
        _ = try std.fmt.hexToBytes(
            frame.data[0..dlc],
            s[data_start..data_end],
        );
    }

    if (s.len == data_end + 4) {
        frame.timestamp_ms = try std.fmt.parseInt(
            u16,
            s[data_end..],
            16,
        );
    }

    return frame;
}

pub fn sendFrame(io: std.Io, serial: std.Io.File, frame: CanFrame) !void {
    var buffer: [32]u8 = undefined;
    try serial.writeStreamingAll(io, try encodeSlcan(frame, &buffer));
}

pub fn initSlcan1mbps(io: std.Io, serial: std.Io.File) !void {
    try serial.writeStreamingAll(io, SLCANCommands.Close.encode());
    try io.sleep(.fromMilliseconds(10), .awake);
    try serial.writeStreamingAll(io, SLCANCommands.Set1mbps.encode());
    try io.sleep(.fromMilliseconds(10), .awake);
    try serial.writeStreamingAll(io, SLCANCommands.DisableTimestamp.encode());
    try io.sleep(.fromMilliseconds(10), .awake);
    try serial.writeStreamingAll(io, SLCANCommands.Open.encode());
    try io.sleep(.fromMilliseconds(50), .awake);
}

pub const SlcanParser = struct {
    buf: [64]u8 = undefined,
    len: usize = 0,

    pub fn feed(self: *@This(), byte: u8) ?CanFrame {
        if (byte == '\r' or byte == '\n') {
            defer self.len = 0;
            if (self.len == 0 or self.len >= self.buf.len) return null;
            self.buf[self.len] = '\r';
            return decodeSlcan(self.buf[0 .. self.len + 1]) catch null;
        }
        if (byte == 7 or self.len + 1 >= self.buf.len) {
            self.len = 0;
            return null;
        }
        self.buf[self.len] = byte;
        self.len += 1;
        return null;
    }
};
