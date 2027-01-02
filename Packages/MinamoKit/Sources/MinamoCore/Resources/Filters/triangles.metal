// @name "三角形"
// @about "敷き詰めた三角形の明るさと色が、波のように移り変わる"
//
// How it works:
//   Gives each triangle one brightness, taken from slow waves at its middle. Neighbors differ a little, like the faces of a cut gem.

// @source
// @param opacity "濃さ"         0.0  1.0 1.0
// @param count   "縦の数"       2.0  24.0 7.0
// @param speed   "速さ"         0.0  2.0 0.5
// @param contrast "明暗の差"    0.0  1.0 0.6
// @param gap     "すき間"       0.0  1.0 0.0
// @param hue     "色合い"       0.0  1.0 0.60
// @param colors  "色の幅"       0.0  1.0 0.25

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

// A tiling of triangles with sides of 1. Returns the distances to the three sides, as a part of the height
float3 triangle(float2 p, thread float2 &middle) {
    float2 q = float2(p.x - p.y * 0.5773503, p.y * 1.1547005), cell = floor(q), f = q - cell;
    bool isUpper = f.x + f.y > 1.0;
    float2 at = cell + (isUpper ? 2.0 / 3.0 : 1.0 / 3.0);
    middle = float2(at.x + at.y * 0.5, at.y * 0.8660254);
    return isUpper ? float3(1.0 - f.x, 1.0 - f.y, f.x + f.y - 1.0) : float3(f.x, f.y, 1.0 - f.x - f.y);
}

float4 filter(float2 uv, Input in) {
    float2 p = (uv - 0.5) * in.size / in.size.y * count, middle;
    float3 sides = triangle(p, middle);
    float away = min(sides.x, min(sides.y, sides.z)) * 0.8660254, pixel = count / in.size.y;
    float2 m = middle / count * 7.0;
    float t = in.time * speed, own = random(middle.x * 6.0 + 0.5, middle.y * 6.9282 + 0.5);
    float wave = sin(m.x * 0.9 + t) * 0.5 + sin(m.y * 1.3 - m.x * 0.5 - t * 0.8) * 0.3 + sin(t * 1.1 + own * 6.3) * 0.35;
    float level = saturate(0.5 + wave * 0.5);
    float3 color = mix(rainbow(hue + (level - 0.5) * colors), float3(1.0), 0.15);
    color *= mix(1.0, 0.18 + 0.95 * level, contrast);
    float cover = gap <= 0.0 ? 1.0 : smoothstep(0.0, pixel * 1.5, away - gap * 0.2);
    return float4(saturate(color), cover * opacity);
}
