// @name "データモッシュ"
// @about "古い絵のまま動きだけが伝わり、体の模様が引きずられて溶ける"
// @category "動きと変形"
//
// Only shows when something moves. While still, it looks the same as the original.
//
// What happens in real video:
//   Compressed video is a complete picture now and then, and in between only how things moved and what changed. When a
//   complete picture is lost, the movement is applied to the old one, so its texture is dragged along by the new motion.
//   The next complete picture that arrives repairs everything at once.
//
// How it works:
//   Estimates the movement by comparing the current image with the previous output around each point, moves the previous
//   output by that much, and adds a part of the change, which draws faint outlines of the new image over the old one.

// @previous
// @param strength "強さ"                   0.0 1.0  0.8
// @param interval "直るまでの間隔（秒）"   0.3 5.0  1.5
// @param drag     "引きずり"               0.0 1.0  0.7
// @param residue  "新しい絵の輪郭"         0.0 1.0  0.4
// @param size     "動きを見る広さ"         8.0 64.0 24.0
// @sample strength 1.0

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

float brightness(float4 c) {
    return dot(c.rgb, float3(0.299, 0.587, 0.114)) * c.a + c.a;
}

// How far the picture around this point moved since the previous output, in pixels
float2 movement(float2 uv, Input in) {
    float reach = size * 0.25;
    float2 x = float2(reach, 0.0) / in.size, y = float2(0.0, reach) / in.size;
    // Least squares over five points: the slope of the image times the movement explains the change in brightness
    float xx = 0.0, xy = 0.0, yy = 0.0, xt = 0.0, yt = 0.0;
    for (int i = 0; i < 5; i++) {
        float2 p = uv + (i == 0 ? float2(0.0) : i == 1 ? x : i == 2 ? -x : i == 3 ? y : -y) * 1.5;
        float now = brightness(in.source(p));
        float2 slope = float2(brightness(in.source(p + x)) - now, brightness(in.source(p + y)) - now) / reach;
        float change = brightness(in.previous(p)) - now;
        xx += slope.x * slope.x; xy += slope.x * slope.y; yy += slope.y * slope.y;
        xt += slope.x * change; yt += slope.y * change;
    }
    // Keeps flat areas, where the movement can't be known, from jumping
    xx += 0.0004; yy += 0.0004;
    float2 moved = float2(yy * xt - xy * yt, xx * yt - xy * xt) / (xx * yy - xy * xy);
    return clamp(moved, -size * 0.5, size * 0.5);
}

// Compressed video shares one movement among the pixels of an area. Blend between the areas, so that no edges show
float2 sharedMovement(float2 uv, Input in) {
    float2 position = uv * in.size / (size * 0.5) - 0.5;
    float2 corner = floor(position), part = smoothstep(0.0, 1.0, position - corner), step = size * 0.5 / in.size;
    float2 first = (corner + 0.5) * step;
    return mix(mix(movement(first, in), movement(first + float2(step.x, 0.0), in), part.x),
               mix(movement(first + float2(0.0, step.y), in), movement(first + step, in), part.x), part.y);
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    // A complete picture is due at the start of each turn. If it arrives, the whole image is repaired
    float turn = in.time / interval;
    bool isLost = random(floor(turn), 1.0) < strength;
    // Two frames' worth, so that it isn't missed when the frame interval varies a little
    if (!isLost || fract(turn) * interval < 2.0 / 30.0) { return c; }

    // Whole pixels keep the picture from blurring as it is read again and again
    float2 offset = round(sharedMovement(uv, in) * drag * 1.4) / in.size;
    float4 before = in.previous(uv - offset);
    // There is no old picture at first, or outside the shape
    if (before.a < c.a * 0.5) { return c; }
    float4 origin = in.source(uv - offset);
    if (origin.a > 0.0 && c.a > 0.0) { before.rgb = saturate(before.rgb + (c.rgb - origin.rgb) * residue * 0.5); }
    return before;
}
