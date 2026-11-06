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

    // Open with O_NOCTTY | O_NONBLOCK so macOS /dev/tty.* devices do not hang waiting for DCD
    // before CLOCAL is configured.
    const fd = try posix.openat(posix.AT.FDCWD, path, .{
        .ACCMODE = .RDWR,
        .NOCTTY = true,
        .NONBLOCK = true,
        .CLOEXEC = true,
    }, 0);
    const serial: std.Io.File = .{ .handle = fd, .flags = .{ .nonblocking = false } };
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
    try posix.tcsetattr(serial.handle, .FLUSH, tty);

    try clearNonblock(serial.handle);
    assertModemLines(serial.handle);

    return serial;
}

fn clearNonblock(fd: posix.fd_t) !void {
    if (builtin.os.tag == .linux and !builtin.link_libc) {
        const flags = linux.fcntl(fd, posix.F.GETFL, 0);
        switch (posix.errno(flags)) {
            .SUCCESS => {},
            else => |err| return posix.unexpectedErrno(err),
        }
        var open_flags: posix.O = @bitCast(@as(u32, @truncate(flags)));
        open_flags.NONBLOCK = false;
        const rc = linux.fcntl(fd, posix.F.SETFL, @as(u32, @bitCast(open_flags)));
        switch (posix.errno(rc)) {
            .SUCCESS => {},
            else => |err| return posix.unexpectedErrno(err),
        }
    } else {
        const flags = posix.system.fcntl(fd, posix.F.GETFL, @as(c_int, 0));
        switch (posix.errno(flags)) {
            .SUCCESS => {},
            else => |err| return posix.unexpectedErrno(err),
        }
        var open_flags: posix.O = @bitCast(flags);
        open_flags.NONBLOCK = false;
        const rc = posix.system.fcntl(fd, posix.F.SETFL, @as(c_int, @bitCast(open_flags)));
        switch (posix.errno(rc)) {
            .SUCCESS => {},
            else => |err| return posix.unexpectedErrno(err),
        }
    }
}

fn assertModemLines(fd: posix.fd_t) void {
    // Assert DTR and RTS for USB CDC ACM devices (e.g. SPARK MAX / CANable).
    const tiocmbis: u32 = if (builtin.os.tag.isDarwin()) 0x8004746c else if (builtin.os.tag == .linux) posix.T.IOCMBIS else return;
    var bits: c_int = 0x002 | 0x004; // TIOCM_DTR | TIOCM_RTS
    if (builtin.os.tag == .linux and !builtin.link_libc) {
        _ = linux.ioctl(fd, tiocmbis, @intFromPtr(&bits));
    } else {
        _ = posix.system.ioctl(fd, @bitCast(tiocmbis), &bits);
    }
}
