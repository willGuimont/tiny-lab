const std = @import("std");
const tiny_lab = @import("tiny_lab");

const images = tiny_lab.images;
const geom = tiny_lab.geometry;
const zlm = tiny_lab.zlm.as(f32);

const Pixel = images.Pixel;
const Image = images.Image;
const ImageF32 = images.ImageF32;

pub fn lineBresenham(x0: i32, y0: i32, x1: i32, y1: i32, color: Pixel, img: *Image) void {
    if (x0 == x1) {
        lineVertical(x0, y0, y1, color, img);
        return;
    }
    if (y0 == y1) {
        lineHorizontal(x0, x1, y0, color, img);
        return;
    }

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
    if (x0 == x1) {
        lineVertical(x0, y0, y1, color, img);
        return;
    }
    if (y0 == y1) {
        lineHorizontal(x0, x1, y0, color, img);
        return;
    }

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
    if (x0 == x1) {
        lineVertical(x0, y0, y1, color, img);
        return;
    }
    if (y0 == y1) {
        lineHorizontal(x0, x1, y0, color, img);
        return;
    }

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

pub fn lineHorizontal(
    x0: i32,
    x1: i32,
    y: i32,
    color: Pixel,
    img: *Image,
) void {
    const width: i32 = @intCast(img.width);
    const height: i32 = @intCast(img.height);

    if (y < 0 or y >= height) return;

    const start = @max(@min(x0, x1), 0);
    const end = @min(@max(x0, x1), width - 1);

    if (start > end) return;

    const offset: usize =
        @as(usize, @intCast(y)) * img.width +
        @as(usize, @intCast(start));

    const count: usize = @intCast(end - start + 1);

    @memset(img.pixels[offset .. offset + count], color);
}

pub fn lineVertical(
    x: i32,
    y0: i32,
    y1: i32,
    color: Pixel,
    img: *Image,
) void {
    const width: i32 = @intCast(img.width);
    const height: i32 = @intCast(img.height);

    if (x < 0 or x >= width) return;

    const start = @max(@min(y0, y1), 0);
    const end = @min(@max(y0, y1), height - 1);

    if (start > end) return;

    var idx: usize =
        @as(usize, @intCast(start)) * img.width +
        @as(usize, @intCast(x));

    const count: usize = @intCast(end - start + 1);

    for (0..count) |_| {
        img.set_idx(idx, color);
        idx += img.width;
    }
}

pub fn triangleScanline(x0: i32, y0: i32, x1: i32, y1: i32, x2: i32, y2: i32, color: Pixel, img: *Image) void {
    const total_area = geom.signedTriangleArea(x0, y0, x1, y1, x2, y2);
    if (total_area < 1) return;

    var ax, var ay, var bx, var by, var cx, var cy = .{ x0, y0, x1, y1, x2, y2 };
    // Sort by ascending y order
    if (ay > by) {
        std.mem.swap(i32, &ax, &bx);
        std.mem.swap(i32, &ay, &by);
    }
    if (ay > cy) {
        std.mem.swap(i32, &ax, &cx);
        std.mem.swap(i32, &ay, &cy);
    }
    if (by > cy) {
        std.mem.swap(i32, &bx, &cx);
        std.mem.swap(i32, &by, &cy);
    }
    const total_height = cy - ay;

    // Top half
    if (ay != by) {
        const segment_height = by - ay;
        for (@intCast(ay)..@intCast(by + 1)) |y| {
            const yy: i32 = @intCast(y);
            const x_start = ax + @divTrunc((cx - ax) * (yy - ay), total_height);
            const x_end = ax + @divTrunc((bx - ax) * (yy - ay), segment_height);
            lineHorizontal(x_start, x_end, yy, color, img);
        }
    }

    // Bottom half
    if (by != cy) {
        const segment_height = cy - by;
        for (@intCast(by)..@intCast(cy + 1)) |y| {
            const yy: i32 = @intCast(y);
            const x_start = ax + @divTrunc((cx - ax) * (yy - ay), total_height);
            const x_end = bx + @divTrunc((cx - bx) * (yy - by), segment_height);
            lineHorizontal(x_start, x_end, yy, color, img);
        }
    }
}

pub fn triangleBBox(x0: i32, y0: i32, x1: i32, y1: i32, x2: i32, y2: i32, color: Pixel, img: *Image) void {
    triangleBBoxDepth(
        zlm.vec3(@floatFromInt(x0), @floatFromInt(y0), 0),
        zlm.vec3(@floatFromInt(x1), @floatFromInt(y1), 0),
        zlm.vec3(@floatFromInt(x2), @floatFromInt(y2), 0),
        color,
        img,
        null,
    );
}

pub fn triangleBBoxDepth(a: zlm.Vec3, b: zlm.Vec3, c: zlm.Vec3, color: Pixel, img: *Image, depth: ?*ImageF32) void {
    const x0: i32 = @intFromFloat(@round(a.x));
    const y0: i32 = @intFromFloat(@round(a.y));
    const x1: i32 = @intFromFloat(@round(b.x));
    const y1: i32 = @intFromFloat(@round(b.y));
    const x2: i32 = @intFromFloat(@round(c.x));
    const y2: i32 = @intFromFloat(@round(c.y));
    const total_area = geom.signedTriangleArea(x0, y0, x1, y1, x2, y2);
    if (total_area < 1) return;

    const bbminx = @max(@min(@min(x0, x1), x2), 0);
    const bbminy = @max(@min(@min(y0, y1), y2), 0);
    const bbmaxx = @min(@max(@max(x0, x1), x2), img.width - 1);
    const bbmaxy = @min(@max(@max(y0, y1), y2), img.height - 1);

    if (bbminx > bbmaxx or bbminy > bbmaxy) return;

    for (@intCast(bbminx)..@intCast(bbmaxx + 1)) |x| {
        const xx: i32 = @intCast(x);
        for (@intCast(bbminy)..@intCast(bbmaxy + 1)) |y| {
            const yy: i32 = @intCast(y);

            const alpha = geom.signedTriangleArea(xx, yy, x1, y1, x2, y2) / total_area;
            const beta = geom.signedTriangleArea(xx, yy, x2, y2, x0, y0) / total_area;
            const gamma = geom.signedTriangleArea(xx, yy, x0, y0, x1, y1) / total_area;
            if (alpha < 0 or beta < 0 or gamma < 0) continue; // negative barycentric coordinate => the pixel is outside the triangle

            const z = alpha * a.z + beta * b.z + gamma * c.z;
            if (depth) |d| {
                if (d.get(x, y) > z) {
                    d.set(x, y, z);
                    img.set(x, y, color);
                }
            } else {
                img.set(x, y, color);
            }
        }
    }
}

pub fn triangleBBoxGrayscale(x0: i32, y0: i32, x1: i32, y1: i32, x2: i32, y2: i32, az: u8, bz: u8, cz: u8, img: *Image) void {
    const total_area = geom.signedTriangleArea(x0, y0, x1, y1, x2, y2);
    if (total_area < 1) return;

    const bbminx = @min(@min(x0, x1), x2);
    const bbminy = @min(@min(y0, y1), y2);
    const bbmaxx = @max(@max(x0, x1), x2);
    const bbmaxy = @max(@max(y0, y1), y2);

    for (@intCast(bbminx)..@intCast(bbmaxx + 1)) |x| {
        const xx: i32 = @intCast(x);
        for (@intCast(bbminy)..@intCast(bbmaxy + 1)) |y| {
            const yy: i32 = @intCast(y);

            const alpha = geom.signedTriangleArea(xx, yy, x1, y1, x2, y2) / total_area;
            const beta = geom.signedTriangleArea(xx, yy, x2, y2, x0, y0) / total_area;
            const gamma = geom.signedTriangleArea(xx, yy, x0, y0, x1, y1) / total_area;
            if (alpha < 0 or beta < 0 or gamma < 0) continue; // negative barycentric coordinate => the pixel is outside the triangle

            const c: u8 = @intFromFloat(alpha * az + beta * bz + gamma * cz);
            const color: Pixel = .{ .r = c, .g = c, .b = c };

            img.set(x, y, color);
        }
    }
}

pub fn triangleBBoxColor(x0: i32, y0: i32, x1: i32, y1: i32, x2: i32, y2: i32, ac: Pixel, bc: Pixel, cc: Pixel, img: *Image) void {
    const total_area = geom.signedTriangleArea(x0, y0, x1, y1, x2, y2);
    if (total_area < 1) return;

    const bbminx = @min(@min(x0, x1), x2);
    const bbminy = @min(@min(y0, y1), y2);
    const bbmaxx = @max(@max(x0, x1), x2);
    const bbmaxy = @max(@max(y0, y1), y2);

    for (@intCast(bbminx)..@intCast(bbmaxx + 1)) |x| {
        const xx: i32 = @intCast(x);
        for (@intCast(bbminy)..@intCast(bbmaxy + 1)) |y| {
            const yy: i32 = @intCast(y);

            const alpha = geom.signedTriangleArea(xx, yy, x1, y1, x2, y2) / total_area;
            const beta = geom.signedTriangleArea(xx, yy, x2, y2, x0, y0) / total_area;
            const gamma = geom.signedTriangleArea(xx, yy, x0, y0, x1, y1) / total_area;
            if (alpha < 0 or beta < 0 or gamma < 0) continue; // negative barycentric coordinate => the pixel is outside the triangle

            const r: u8 = @intFromFloat(alpha * ac.r + beta * bc.r + gamma * cc.r);
            const g: u8 = @intFromFloat(alpha * ac.g + beta * bc.g + gamma * cc.g);
            const b: u8 = @intFromFloat(alpha * ac.b + beta * bc.b + gamma * cc.b);
            const color: Pixel = .{ .r = r, .g = g, .b = b };

            img.set(x, y, color);
        }
    }
}
