pub fn signedTriangleArea(x0: i32, y0: i32, x1: i32, y1: i32, x2: i32, y2: i32) f32 {
    return 0.5 * @as(f32, @floatFromInt(((y1 - y0) * (x1 + x0) + (y2 - y1) * (x2 + x1) + (y0 - y2) * (x0 + x2))));
}
