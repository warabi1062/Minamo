// @name "スキャン出現"
// @about "光の線が通ったところから、骨組み、実体の順に現れる"
// @category "動きと変形"
//
// How it works:
//   Everything depends on how long ago the line passed a point. First there is a net, drawn as if wrapped around a round
//   body: the lines bend with the distance from the outline. Then the real image condenses out of it in cloudy patches.

// @distance
// @padding 30
// @param interval "くり返す秒数" 2.0 20.0  5.0
// @param net      "網の細かさ"   6.0 60.0  16.0
// @param red      "色の赤"       0.0 1.0   0.3
// @param green    "色の緑"       0.0 1.0   0.95
// @param blue     "色の青"       0.0 1.0   1.0
// @sample net     13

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

// A cloud-like pattern that smoothly connects random numbers
float noise(float2 p) {
    float2 cell = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float top = mix(random(cell.x, cell.y), random(cell.x + 1.0, cell.y), f.x);
    float bottom = mix(random(cell.x, cell.y + 1.0), random(cell.x + 1.0, cell.y + 1.0), f.x);
    return mix(top, bottom, f.y);
}

float clouds(float2 p) {
    return noise(p) * 0.55 + noise(p * 2.1 + 17.0) * 0.3 + noise(p * 4.3 + 31.0) * 0.15;
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    float2 pixel = uv * in.size;
    float3 light = float3(red, green, blue);
    float turn = fract(in.time / interval);
    // Passes in the first part, and the finished image stays until the next turn
    float line = mix(-25.0, in.size.y * 1.75, saturate(turn / 0.72));
    float ago = line - pixel.y, whole = in.size.y;
    float away = in.distance(uv);

    float beam = exp(-abs(ago) / 2.2) + exp(-abs(ago) / 13.0) * 0.4;
    beam *= smoothstep(-32.0, -4.0, away) * step(line, in.size.y + 25.0);

    float4 result = float4(0.0);
    if (ago > 0.0 && c.a > 0.0) {
        // The height of the body, like a cushion
        float bulge = sqrt(saturate(away / 60.0));
        float2 wrapped = float2((uv.x - 0.5) * in.size.x * (1.25 - 0.35 * bulge), pixel.y - bulge * 15.0) / net;
        float2 near = abs(fract(wrapped) - 0.5) * net;
        float mesh = max(smoothstep(net * 0.5 - 1.5, net * 0.5 - 0.3, near.x), smoothstep(net * 0.5 - 1.5, net * 0.5 - 0.3, near.y));
        mesh = max(mesh, smoothstep(2.4, 0.8, away));
        float fresh = exp(-ago / (whole * 0.16));
        float3 color = light * (mesh * (0.75 + fresh) + 0.10 + fresh * 0.25);

        // The real image condenses in patches, which glow where they are still growing
        float pattern = clouds(pixel / 15.0) * 0.75 + noise(pixel / 2.6) * 0.25;
        float grown = (ago / whole - 0.26) / 0.34 - smoothstep(0.2, 0.8, pattern);
        float solid = smoothstep(0.0, 0.03, grown), seam = solid * smoothstep(0.28, 0.0, grown);
        result = float4(mix(color, mix(c.rgb, light, seam * 0.85), solid), c.a * mix(saturate(mesh * 0.9 + 0.22 + fresh * 0.3), 1.0, solid));
    }
    float a = max(result.a, saturate(beam));
    float3 color = result.rgb * result.a * (1.0 - saturate(beam) * 0.6) + mix(light, float3(1.0), saturate(beam - 0.4)) * saturate(beam);
    return float4(saturate(color / max(a, 0.001)), a);
}
