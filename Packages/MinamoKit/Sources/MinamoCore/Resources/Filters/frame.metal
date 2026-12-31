// @name "外枠"
// @about "角の丸い枠を付け、透けているところを背景の色で埋める"
// @category "基本"
//
// Adds a frame along the edges of the image. Outside it is transparent, and transparent areas inside are filled with the background color.
//
// Making a picture-in-picture window:
//   Apply it to an avatar source, and drag the edges in the preview while holding Option to keep only the area around the face.
//   The frame follows the area that remains, so all that is left is to shrink it and put it in a corner.
//
// How it works:
//   The distance from the center of the rectangle separates the outside, the frame and the inside. The frame is drawn inside the image, so its size doesn't change.

// @param width     "枠の太さ"   0.0 100.0 20.0
// @param round     "角の丸み"   0.0 1.0   0.2
// @param red       "枠の赤"     0.0 1.0   1.0
// @param green     "枠の緑"     0.0 1.0   1.0
// @param blue      "枠の青"     0.0 1.0   1.0
// @param backRed   "背景の赤"   0.0 1.0   0.55
// @param backGreen "背景の緑"   0.0 1.0   0.75
// @param backBlue  "背景の青"   0.0 1.0   0.95
// @param opacity   "背景の濃さ" 0.0 1.0   1.0

float4 filter(float2 uv, Input in) {
    // The distance to the outer edge of the frame. Negative inside
    float2 extent = in.size * 0.5;
    float corner = min(extent.x, extent.y) * round;
    float2 q = abs(uv * in.size - extent) - extent + corner;
    float edge = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - corner;

    // The more transparent, the more of the background color is mixed in
    float4 c = in.source(uv);
    float back = opacity * (1.0 - c.a);
    float alpha = c.a + back;
    float3 rgb = (c.rgb * c.a + float3(backRed, backGreen, backBlue) * back) / max(alpha, 0.0001);

    // Smooth the 1-pixel border to avoid jagged edges
    float line = saturate(edge + width + 0.5) * saturate(width);
    float covered = line + alpha * (1.0 - line);
    rgb = (float3(red, green, blue) * line + rgb * alpha * (1.0 - line)) / max(covered, 0.0001);
    return float4(rgb, covered * saturate(0.5 - edge));
}
