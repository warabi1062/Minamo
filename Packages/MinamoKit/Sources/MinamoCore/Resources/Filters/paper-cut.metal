// @name "切り絵"
// @about "明るさごとに色紙を切って、重ねて貼ったように見せる"
// @category "色と質感"
//
// How it works:
//   Sorts the brightness into a few steps, and treats each step as a sheet of paper. Brighter sheets lie on top.
//   A sheet casts a shadow on the ones below it: a point is in the shadow if there is a higher sheet toward the light.
//   The higher that sheet, the further its shadow reaches. The shadow moves slowly, as if someone moved the lamp.

// @param steps  "紙の枚数"   2.0 10.0 6.0
// @param shadow "影の長さ"   0.0 40.0 14.0
// @param soft   "切り口の丸さ" 0.0 20.0 3.0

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

float brightness(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }

// The color of the paper here. Smooths the outline, like scissors do, but never mixes two colors
float4 paper(float2 uv, Input in) {
    float4 low = float4(2.0), high = float4(-1.0);
    float sum = 0.0;
    for (int i = 0; i < 12; i++) {
        float turn = float(i) * 2.4, far = sqrt((float(i) + 0.5) / 12.0) * soft;
        float4 c = in.source(clamp(uv + float2(cos(turn), sin(turn)) * far / in.size, 0.001, 0.999));
        float value = brightness(c.rgb) * c.a;
        sum += value / 12.0;
        if (value < low.a) { low = float4(c.rgb, value); }
        if (value > high.a) { high = float4(c.rgb, value); }
    }
    return sum - low.a < high.a - sum ? low : high;
}

float sheet(float4 c) { return floor(saturate(c.a) * 0.999 * floor(steps)) + 1.0; }

float4 filter(float2 uv, Input in) {
    float4 here = in.source(uv), c = paper(uv, in);
    if (here.a <= 0.0) { return here; }
    float2 pixel = uv * in.size;
    float level = sheet(c);
    float lamp = -2.2 + 0.5 * sin(in.time * 0.8);
    float2 toLight = float2(cos(lamp), sin(lamp));

    float dark = 0.0;
    for (int i = 1; i <= 10; i++) {
        float far = float(i) / 10.0;
        // The smoothed outline is too slow to work out for every step, and makes no difference in a soft shadow
        float4 over = in.source(uv + toLight * far * shadow / in.size);
        float above = sheet(float4(over.rgb, brightness(over.rgb) * over.a)) - level;
        // A higher sheet reaches further. The shadow is softer away from the edge
        if (above > 0.0) { dark = max(dark, saturate(1.15 - far / min(above * 0.5 + 0.25, 1.0))); }
    }
    // The cut edge facing the light shows the white core of the paper
    float cut = saturate(level - sheet(paper(uv + toLight * 1.5 / in.size, in)));

    // One flat color for each sheet
    float value = brightness(c.rgb), wanted = (level - 0.5) / floor(steps);
    float3 color = saturate(c.rgb * mix(1.0, wanted / max(value, 0.02), 0.45));
    color = mix(float3(brightness(color)), color, 1.15);
    float fiber = (noise(pixel / 1.3) - 0.5) * 0.05 + (noise(float2(pixel.x / 9.0, pixel.y / 2.0)) - 0.5) * 0.04;
    color = color * (1.0 - dark * 0.55) + fiber + cut * 0.22;
    return float4(saturate(color), here.a);
}
