// @name "切り抜き・角丸"
// @about "端を切り落とし、角を丸める。円にもできる"
// @category "基本"
//
// Cuts off the edges and rounds the corners. With both `square` and `round` at maximum, it becomes a circle.
//
// How it works:
//   The distance from the center of the rectangle decides what is inside. Only near the corners, it is measured from the center of the corner's circle.

// @param left   "左を切る"   0.0 1.0 0.0
// @param right  "右を切る"   0.0 1.0 0.0
// @param top    "上を切る"   0.0 1.0 0.0
// @param bottom "下を切る"   0.0 1.0 0.0
// @param round  "角の丸み"   0.0 1.0 0.2
// @param square "正方形に"   0.0 1.0 0.0
// @sample round  1.0
// @sample square 1.0

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    float2 low = float2(left, top) * in.size;
    float2 high = (1.0 - float2(right, bottom)) * in.size;
    float2 extent = (high - low) * 0.5;
    if (any(extent <= 0.0)) { return float4(0.0); }

    float2 center = (low + high) * 0.5;
    extent = mix(extent, float2(min(extent.x, extent.y)), square);
    float corner = min(extent.x, extent.y) * round;
    float2 q = abs(uv * in.size - center) - extent + corner;
    float outside = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - corner;
    // Smooth the 1-pixel border to avoid jagged edges
    c.a *= saturate(0.5 - outside);
    return c;
}
