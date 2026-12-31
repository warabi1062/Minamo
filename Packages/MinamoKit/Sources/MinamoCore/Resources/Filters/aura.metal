// @name "オーラ"
// @about "輪郭から、炎のような揺らめきが立ちのぼる"
// @category "光"
//
// Puts a flame-like glow that rises upward behind the cutout.
//
// How it works:
//   Searches for the image downward from each point. The closer it is, the stronger the glow.
//   Bending the path left and right with a cloud pattern that moves up makes it flicker like a flame.

// @behind
// @param opacity "濃さ"       0.0  1.0   0.9
// @param height  "高さ"       10.0 250.0 140.0
// @param sway    "揺れ"       0.0  1.0   0.5
// @param speed   "速さ"       0.0  3.0   1.0
// @param red     "色の赤"     0.0  1.0   0.3
// @param green   "色の緑"     0.0  1.0   0.4
// @param blue    "色の青"     0.0  1.0   1.0
// @padding height
// @sample height 150
// @sample red    1.0
// @sample green  0.2
// @sample blue   0.5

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

float4 filter(float2 uv, Input in) {
    const int samples = 32;
    float2 pixel = uv * in.size;
    float2 flow = float2(pixel.x / (height * 0.35), pixel.y / (height * 0.6) + in.time * speed * 1.6);
    float swirl = noise(flow) + 0.5 * noise(flow * 2.1 + 7.0) - 0.75;
    float tongue = 0.35 + 0.9 * noise(float2(pixel.x / (height * 0.22), pixel.y / (height * 1.2) + in.time * speed * 2.2));

    // Start each point at a different offset to prevent banding
    float start = random(pixel.x, pixel.y);
    float light = 0.0;
    for (int i = 0; i < samples; i++) {
        float t = (float(i) + start) / float(samples);
        float2 offset = float2(swirl * sway * height * 0.8 * t, t * height * tongue);
        // Spread sideways a little, so that the glow also reaches around the shoulders and cheeks
        offset.x += (float(i % 5) - 2.0) * height * 0.05;
        light += in.source(uv + offset / in.size).a * (1.0 - t);
    }
    light = saturate(light / float(samples) * 3.0);
    // White at the base, and the chosen color toward the tips
    float3 color = mix(float3(red, green, blue), float3(1.0), smoothstep(0.55, 1.0, light) * 0.7);
    return float4(color, smoothstep(0.02, 0.7, light) * opacity);
}
