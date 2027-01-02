// @name "稲妻"
// @about "輪郭に沿って電気が走り、ときどき外へ枝分かれする"
// @category "光"
//
// How it works:
//   Electricity takes the easiest way through the air, and that changes many times a second, so the path is jagged and
//   jumps. Here it follows the line at a fixed distance from the outline, pushed in and out by noise. Each path glows
//   brightest in its thin core and lights the air around it. Side branches die out on their way.

// @distance
// @padding reach
// @param reach  "届く距離"   10.0 200.0 70.0
// @param width  "太さ"       0.5  6.0   1.8
// @param speed  "激しさ"     0.0  3.0   1.0
// @param red    "色の赤"     0.0  1.0   0.35
// @param green  "色の緑"     0.0  1.0   0.6
// @param blue   "色の青"     0.0  1.0   1.0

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
    float away = -in.distance(uv);
    if (away < -reach * 0.5) { return c; }
    float light = 0.0;
    for (int i = 0; i < 4; i++) {
        float n = float(i);
        // Each path holds for a moment, then jumps to a new one
        float beat = in.time * speed * (9.0 + n * 2.3) + n * 0.37;
        float seed = floor(beat) * 7.13 + n * 31.0, left = 1.0 - fract(beat);
        float2 p = pixel / (reach * 0.55) + seed;
        float jag = (noise(p) - 0.5) * 0.7 + (noise(p * 2.7) - 0.5) * 0.4 + (noise(p * 7.0) - 0.5) * 0.2;
        // Runs along only a part of the outline at a time
        float part = smoothstep(0.34, 0.52, noise(pixel / (reach * 2.2) + seed * 1.7));
        float off = abs(away - 3.0 - jag * reach * 0.55);
        light += width * 2.2 / (off + width * 0.6) * part * (0.35 + 0.65 * left) * smoothstep(-reach * 0.45, 0.0, away + 6.0);
        // Branches: the thin ridges of a pattern stretched away from the outline
        float ridge = abs(noise(p * 1.9 + jag * 1.6 + 60.0) - 0.5) * reach * 0.5;
        float fade = saturate(1.0 - away / (reach * (0.4 + 0.6 * random(seed, n)))) * step(0.0, away);
        light += width * 1.3 / (ridge + width * 0.6) * part * fade * fade * left * 0.7;
    }
    light *= smoothstep(reach, reach * 0.6, away);
    // Only the core is hot enough to look white
    float glow = 1.0 - exp(-max(light - 0.12, 0.0) * 0.9);
    float3 hot = mix(float3(red, green, blue), float3(1.0), smoothstep(0.5, 0.95, glow));
    float a = max(c.a, glow);
    float3 body = c.rgb * c.a * (1.0 - glow) + hot * glow;
    return float4(saturate(body / max(a, 0.001)), a);
}
