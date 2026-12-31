// @name "光の筋"
// @about "明るいところから、光の筋が伸びる"
// @category "光"
//
// Extends light from bright areas, like sunlight through trees. `x` and `y` are the center that the rays spread from.
//
// How it works:
//   Moves step by step toward the center of the light, adding up the bright areas on the way.

// @param strength  "強さ"           0.0  1.0 0.6
// @param x         "光の位置 横"    -0.5 1.5 0.8
// @param y         "光の位置 縦"    -0.5 1.5 0.0
// @param reach     "長さ"           0.1  1.0 0.7
// @param threshold "光る明るさ"     0.0  1.0 0.6
// @param red       "光の赤"         0.0  1.0 1.0
// @param green     "光の緑"         0.0  1.0 0.9
// @param blue      "光の青"         0.0  1.0 0.7
// @sample threshold 0.8
// @sample y         0.2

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

// Premultiply so that colors of transparent areas don't bleed in. Outside the image, use the color at its edge
float4 read(float2 uv, Input in) {
    float4 c = in.source(clamp(uv, 0.5 / in.size, 1.0 - 0.5 / in.size));
    return float4(c.rgb * c.a, c.a);
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    const int samples = 48;
    float2 path = (float2(x, y) - uv) * reach;
    float2 pixel = uv * in.size;
    // Start each point at a different offset, so that the rays don't look like steps
    float start = random(pixel.x, pixel.y);
    float3 light = float3(0.0);
    float total = 0.0;
    for (int i = 0; i < samples; i++) {
        float t = (float(i) + start) / float(samples);
        float weight = (1.0 - t) * (1.0 - t);
        float4 there = read(uv + path * t, in);
        float bright = dot(there.rgb, float3(0.299, 0.587, 0.114));
        light += there.rgb * smoothstep(threshold, threshold + 0.2, bright) * weight;
        total += weight;
    }
    light = saturate(light / total * strength * 1.4) * float3(red, green, blue);
    // Add opacity for the light in transparent areas too
    float glow = max(light.r, max(light.g, light.b));
    float a = c.a + glow * (1.0 - c.a);
    if (a <= 0.0) { return float4(0.0); }
    float3 lit = 1.0 - (1.0 - c.rgb * c.a) * (1.0 - light);
    return float4(saturate(lit / a), a);
}
