// @name "フリーズ"
// @about "データが届かなかった帯だけ前の絵で止まり、一斉に直る"
// @category "動きと変形"
//
// Only shows when something moves.
//
// What happens in real video:
//   A frame is sent in pieces, in reading order: left to right, then the next row. A lost piece is filled with the previous
//   frame, so the part that stops starts in the middle of a row, runs to the right edge and goes on in the rows below.
//   Losses come in bursts. What is lost stays until the next complete picture, which repairs every piece at once.
//
// Color:
//   Brightness and color are stored apart, and errors in the color add up while the piece waits. Where the stopped picture
//   differs from the current one, the color drifts and the brightness stays. Anime colors held drawings in the same way.

// @previous
// @param strength "強さ"                 0.0 1.0  0.7
// @param interval "直るまでの間隔（秒）" 0.2 3.0  0.8
// @param size     "失われる量"           0.0 1.0  0.5
// @param colors   "色の狂い"             0.0 1.0  0.6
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

// A vivid color from a position on the color wheel
float3 vivid(float hue) {
    return saturate(abs(fract(hue + float3(0.0, 0.6667, 0.3333)) * 6.0 - 3.0) - 1.0);
}

float brightness(float3 rgb) {
    return dot(rgb, float3(0.299, 0.587, 0.114));
}

// Replaces the color and keeps the brightness
float3 tint(float3 rgb, float3 color) {
    float light = brightness(rgb), own = brightness(color);
    return light < own ? color * light / own : mix(color, float3(1.0), (light - own) / max(1.0 - own, 0.001));
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float turn = in.time / interval, number = floor(turn);
    // The place in the data, counted in rows. Rows are 1/68 of the height, as 16 pixels are in 1080
    float place = floor(uv.y * 68.0) + clamp(uv.x, 0.0, 0.9999);
    // Divide the data into pieces of uneven lengths, differently each time
    float position = place / mix(0.8, 9.0, size * size);
    float piece = floor(position);
    if (fract(position) < random(piece, number + 10.0) * 0.9) { piece -= 1.0; }

    // Some turns lose much more than others
    float chance = strength * mix(0.25, 0.9, random(number, 20.0));
    if (random(piece, number + 100.0) >= chance) { return c; }
    // Each piece is lost at some point in the turn. Until then it shows the current image, which is what stays
    float start = max(random(piece, number + 200.0) * 0.5, 2.0 / 30.0 / interval);
    if (fract(turn) < start) { return c; }

    float4 before = in.previous(uv);
    // There is no stopped picture at first, or outside the shape
    if (before.a < c.a * 0.5) { return c; }
    float4 d = abs(float4(before.rgb * before.a, before.a) - float4(c.rgb * c.a, c.a));
    if (max(max(d.r, d.g), max(d.b, d.a)) < 0.06) { return before; }
    float3 drifted = tint(before.rgb, vivid(random(piece, number + 300.0)));
    return float4(mix(before.rgb, drifted, colors * colors * 0.5), before.a);
}
