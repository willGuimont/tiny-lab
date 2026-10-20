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

    var index: i64 = @as(i64, y0) * stride + x0;
    const end_index: i64 = @as(i64, y1) * stride + x1;

    const step_x: i64 = sx;
    const step_y: i64 = @as(i64, sy) * stride;

    var err = dx + dy;

    while (true) {
        img.set_idx(@intCast(index), color);

        if (index == end_index) break;
        const e2 = 2 * err;
        if (e2 >= dy) {
            err += dy;
            index += step_x;
        }
        if (e2 <= dx) {
            err += dx;
            index += step_y;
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

    var idx: i64 = @as(i64, y0) * stride + x0;

    if (dx >= dy) {
        // x is the major axis
        var err: i32 = @divTrunc(dx, 2);
        var remaining = dx;

        while (true) {
            img.set_idx(@intCast(idx), color);
            if (remaining == 0) break;

            idx += sx;
            err -= dy;

            if (err < 0) {
                idx += step_y;
                err += dx;
            }

            remaining -= 1;
        }
    } else {
        // y is the major axis
        var err: i32 = @divTrunc(dy, 2);
        var remaining = dy;

        while (true) {
            img.set_idx(@intCast(idx), color);
            if (remaining == 0) break;

            idx += step_y;
            err -= dx;

            if (err < 0) {
                idx += sx;
                err += dy;
            }

            remaining -= 1;
        }
    }
}
