// @name "ズームブラー"
// @about "中心から放射状に流れて、迫ってくるように見せる"
// @category "動きと変形"
//
// How it works:
//   Averages the colors along the path to the center. The path is longer farther out, so the outside streaks more.

// @param strength "強さ"       0.0 1.0 0.4
// @param x        "中心 横"    0.0 1.0 0.5
// @param y        "中心 縦"    0.0 1.0 0.5
// @param colors   "色ずれ"     0.0 1.0 0.3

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

// Undo the premultiplication
float4 straight(float4 c) {
    return c.a > 0.0 ? float4(c.rgb / c.a, c.a) : float4(0.0);
}

float4 filter(float2 uv, Input in) {
    if (strength <= 0.0) { return in.source(uv); }

    const int samples = 40;
    float2 path = (float2(x, y) - uv) * strength * 0.5;
    float2 pixel = uv * in.size;
    float start = random(pixel.x, pixel.y);
    float4 sum = float4(0.0);
    float4 total = float4(0.0);
    for (int i = 0; i < samples; i++) {
        float t = (float(i) + start) / float(samples);
        // Weighting red nearer and blue farther adds a rainbow tint to the streaks
        float3 tint = mix(float3(1.0), float3(2.0 * (1.0 - t), 1.0, 2.0 * t), colors);
        float4 weight = float4(tint, 1.0) * (1.0 - t * 0.6);
        sum += read(uv + path * t, in) * weight;
        total += weight;
    }
    float4 c = straight(sum / total);
    return float4(saturate(c.rgb), c.a);
}
