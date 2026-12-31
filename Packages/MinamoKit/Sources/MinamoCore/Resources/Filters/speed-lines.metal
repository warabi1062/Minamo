// @name "集中線"
// @about "漫画のような、中心へ向かう線を絵の後ろに描く"
// @category "背景"
//
// Applied to a cutout, it spreads behind the image. Turn off overlaying the original to get only the pattern.
//
// How it works:
//   Divides the angle around the center finely, and draws a line of random width and length in each.

// @behind
// @param opacity "濃さ"       0.0  1.0   1.0
// @param count   "線の多さ"   20.0 300.0 140.0
// @param inner   "中心のあき" 0.0  1.0   0.45
// @param speed   "動く速さ"   0.0  20.0  8.0
// @param x       "中心 横"    0.0  1.0   0.5
// @param y       "中心 縦"    0.0  1.0   0.5
// @param red     "線の赤"     0.0  1.0   0.05
// @param green   "線の緑"     0.0  1.0   0.05
// @param blue    "線の青"     0.0  1.0   0.1

// A random number from 0 to 1. The same input always returns the same number
float random(float a, float b) {
    uint2 v = uint2(int2(floor(float2(a, b))));
    v = v * 1664525u + 1013904223u;
    v.x += v.y * 1664525u;
    v.y += v.x * 1664525u;
    v ^= v >> 16u;
    v.x += v.y * 1664525u;
    v.x ^= v.x >> 16u;
    return float(v.x >> 8u) / 16777216.0;
}

float4 filter(float2 uv, Input in) {
    float2 d = (uv - float2(x, y)) * in.size / (in.size.y * 0.5);
    // Make the gap wide as well, so that lines are visible on a wide canvas
    d.x *= mix(1.0, in.size.y / in.size.x, 0.6);
    float around = (atan2(d.y, d.x) / (2.0 * M_PI_F) + 0.5) * floor(count);
    float index = floor(around), frame = floor(in.time * speed);

    float start = inner + (random(index, frame) - 0.3) * 0.5;
    float thick = 0.15 + 0.75 * random(index, frame + 500.0);
    // Thicker toward the outside
    float grow = saturate((length(d) - start) / 0.9);
    float half_width = thick * grow * 0.5;
    float side = abs(fract(around) - 0.5);
    float soft = fwidth(uv.y) * floor(count) * 0.3 / max(length(d), 0.1);
    float line = grow > 0.0 ? 1.0 - smoothstep(half_width - soft, half_width + soft, side) : 0.0;
    return float4(red, green, blue, line * opacity);
}
