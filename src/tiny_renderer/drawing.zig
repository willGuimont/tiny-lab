const tiny_lab = @import("tiny_lab");

const image = tiny_lab.image;
const Pixel = image.Pixel;
const Image = image.Image;

pub fn lineBresenham(x0: i32, y0: i32, x1: i32, y1: i32, color: Pixel, img: *Image) void {
    const dx: i32 = @intCast(@abs(x1 - x0));
    const dy: i32 = -@as(i32, @intCast(@abs(y1 - y0)));

    const sx: i32 = if (x0 < x1) 1 else -1;
    const sy: i32 = if (y0 < y1) 1 else -1;

    var err = dx + dy;

    var x = x0;
    var y = y0;
    while (true) {
        if (x >= 0 and y >= 0 and x < img.width and y < img.height)
            img.set(@intCast(x), @intCast(y), color);
        const e2 = 2 * err;
        if (e2 >= dy) {
            if (x == x1) break;
            err += dy;
            x += sx;
        }
        if (e2 <= dx) {
            if (y == y1) break;
            err += dx;
            y += sy;
        }
    }
}

pub fn lineBresenhamFast(x0: i32, y0: i32, x1: i32, y1: i32, color: Pixel, img: *Image) void {
    const dx: i32 = @intCast(@abs(x1 - x0));
    const dy: i32 = -@as(i32, @intCast(@abs(y1 - y0)));

    const sx: i32 = if (x0 < x1) 1 else -1;
    const sy: i32 = if (y0 < y1) 1 else -1;

    const stride: i64 = @intCast(img.width);

    var x = x0;
    var y = y0;
    var index: i64 = @as(i64, y0) * stride + x0;

    const step_x: i64 = sx;
    const step_y: i64 = @as(i64, sy) * stride;

    var err = dx + dy;

    while (true) {
        if (x >= 0 and y >= 0 and x < img.width and y < img.height)
            img.set_idx(@intCast(index), color);

        if (x == x1 and y == y1) break;
        const e2 = 2 * err;
        if (e2 >= dy) {
            err += dy;
            index += step_x;
            x += sx;
        }
        if (e2 <= dx) {
            err += dx;
            index += step_y;
            y += sy;
        }
    }
}

pub fn lineBresenhamFaster(
    x0: i32,
    y0: i32,
    x1: i32,
    y1: i32,
    color: Pixel,
    img: *Image,
) void {
    const dx: i32 = @intCast(@abs(x1 - x0));
    const dy: i32 = @intCast(@abs(y1 - y0));

    const sx: i64 = if (x0 < x1) 1 else -1;
    const sy: i64 = if (y0 < y1) 1 else -1;

    const stride: i64 = @intCast(img.width);
    const step_y = sy * stride;

    var x: i64 = x0;
    var y: i64 = y0;
    var idx: i64 = @as(i64, y0) * stride + x0;

    if (dx >= dy) {
        // x is the major axis
        var err: i32 = @divTrunc(dx, 2);
        var remaining = dx;

        while (true) {
            if (x >= 0 and y >= 0 and x < img.width and y < img.height)
                img.set_idx(@intCast(idx), color);
            if (remaining == 0) break;

            idx += sx;
            x += sx;
            err -= dy;

            if (err < 0) {
                idx += step_y;
                y += sy;
                err += dx;
            }

            remaining -= 1;
        }
    } else {
        // y is the major axis
        var err: i32 = @divTrunc(dy, 2);
        var remaining = dy;

        while (true) {
            if (x >= 0 and y >= 0 and x < img.width and y < img.height)
                img.set_idx(@intCast(idx), color);
            if (remaining == 0) break;

            idx += step_y;
            y += sy;
            err -= dx;

            if (err < 0) {
                idx += sx;
                x += sx;
                err += dy;
            }

            remaining -= 1;
        }
    }
}

test "line drawing skips pixels outside the image" {
    const std = @import("std");
    inline for (.{ lineBresenham, lineBresenhamFast, lineBresenhamFaster }) |draw| {
        // All directions, both major axes, and lines completely outside.
        for ([_][4]i32{
            .{ -2, 1, 5, 1 },  .{ 5, 1, -2, 1 },
            .{ 1, -2, 1, 5 },  .{ 1, 5, 1, -2 },
            .{ -2, -2, 5, 5 }, .{ 5, 5, -2, -2 },
            .{ -1, 0, -1, 3 }, .{ 4, 0, 4, 3 },
            .{ 0, -1, 3, -1 }, .{ 0, 4, 3, 4 },
            .{ -1, 1, -1, 1 }, .{ 2, 2, 2, 2 },
        }) |line| {
            var buffer: [16]Pixel = undefined;
            var img = try Image.init(4, 4, &buffer);
            img.fill(Pixel.black);
            draw(line[0], line[1], line[2], line[3], Pixel.red, &img);
            for (buffer, 0..) |pixel, i| {
                const x: i32 = @intCast(i % 4);
                const y: i32 = @intCast(i / 4);
                const expected = if (line[0] == line[2])
                    x == line[0] and y >= @min(line[1], line[3]) and y <= @max(line[1], line[3])
                else if (line[1] == line[3])
                    y == line[1] and x >= @min(line[0], line[2]) and x <= @max(line[0], line[2])
                else
                    x == y;
                try std.testing.expectEqual(if (expected) Pixel.red else Pixel.black, pixel);
            }
        }
    }
}
