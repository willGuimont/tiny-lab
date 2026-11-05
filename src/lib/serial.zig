const std = @import("std");
const builtin = @import("builtin");
const linux = std.os.linux;
const posix = std.posix;

pub fn openSerial(io: std.Io, path: []const u8, baud_arg: []const u8) !std.Io.File {
    const baud: posix.speed_t = switch (try std.fmt.parseInt(u32, baud_arg, 10)) {
        9600 => .B9600,
        19200 => .B19200,
        38400 => .B38400,
        57600 => .B57600,
        115200 => .B115200,
        230400 => .B230400,
        460800 => if (@hasField(posix.speed_t, "B460800")) .B460800 else return error.UnsupportedBaudRate,
        921600 => if (@hasField(posix.speed_t, "B921600")) .B921600 else return error.UnsupportedBaudRate,
        else => return error.UnsupportedBaudRate,
    };

    const serial = try std.Io.Dir.cwd().openFile(io, path, .{ .mode = .read_write });
    errdefer serial.close(io);

    var tty = try posix.tcgetattr(serial.handle);
    tty.iflag = .{};
    tty.oflag = .{};
    tty.lflag = .{};
    tty.cflag = .{ .CSIZE = .CS8, .CREAD = true, .CLOCAL = true };
    if (builtin.os.tag == .linux) {
        tty.cflag = @bitCast(@as(linux.tcflag_t, @bitCast(tty.cflag)) | @backingInt(baud));
    }
    tty.ispeed = baud;
    tty.ospeed = baud;
    tty.cc[@backingInt(posix.V.MIN)] = 1;
    tty.cc[@backingInt(posix.V.TIME)] = 0;
    try posix.tcsetattr(serial.handle, .NOW, tty);

    return serial;
}
