// @name "回る輪"
// @about "切れ目のある輪が、それぞれ違う向きと速さで回る"
//
// How it works:
//   Gives each ring its own number of arcs, lengths and speed. Neighboring rings turn in opposite directions.

// @source
// @param opacity "濃さ"         0.0  1.0 1.0
// @param count   "輪の数"       2.0  24.0 9.0
// @param width   "輪の太さ"     0.05 1.0 0.5
// @param arc_length "弧の長さ"     0.1  1.0 0.65
// @param speed   "速さ"         -2.0 2.0 0.5
// @param hue     "色合い"       0.0  1.0 0.90
// @param colors  "色の幅"       0.0  1.0 0.35
// @param back    "背景の濃さ"   0.0  1.0 1.0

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

// Returns the colors of the rainbow in order for 0 to 1
float3 rainbow(float t) {
    return 0.5 + 0.5 * cos(2.0 * M_PI_F * (t + float3(0.0, 0.67, 0.33)));
}

// Puts a shape on the background. `back` is how opaque the background is
float4 over(float3 shape, float cover, float3 behind, float back) {
    float alpha = cover + back * (1.0 - cover);
    return float4(mix(behind, shape, cover / max(alpha, 0.001)), alpha);
}

float4 filter(float2 uv, Input in) {
    float2 p = (uv - 0.5) * in.size / in.size.y;
    // The rings reach the corners of a wide picture
    float scale = count / 1.05, away = length(p) * scale, pixel = scale / in.size.y;
    float ring = floor(away), middle = ring + 0.5;
    float way = fract(ring * 0.5) > 0.25 ? 1.0 : -1.0;
    float arcs = 1.0 + floor(random(ring, 1.0) * 3.0 + ring * 0.25);
    float around = atan2(p.y, p.x) / (2.0 * M_PI_F) + random(ring, 2.0) + way * in.time * speed * (0.04 + 0.08 * random(ring, 3.0));
    float along = around * arcs, arc = floor(along);
    // The last arc around is also the first
    arc -= floor(arc / arcs) * arcs;
    float part = saturate(arc_length * (0.6 + 0.8 * random(ring * 31.0 + arc, 4.0)));
    // Measure from the line in the middle of the arc, which gives it round ends
    float unit = 2.0 * M_PI_F * middle / arcs, thick = width * 0.5;
    float past = part < 1.0 ? max(abs(fract(along) - 0.5) * unit - max(part * 0.5 * unit - thick, 0.0), 0.0) : 0.0;
    float cover = 1.0 - smoothstep(thick - pixel, thick + pixel, length(float2(past, away - middle)));
    float own = random(ring * 31.0 + arc, 5.0);
    float3 color = mix(rainbow(hue + (own - 0.5) * colors), float3(1.0), 0.12) * (0.55 + 0.45 * random(ring * 31.0 + arc, 6.0));
    float4 result = over(color, cover, rainbow(hue) * 0.07, back);
    return float4(result.rgb, result.a * opacity);
}
