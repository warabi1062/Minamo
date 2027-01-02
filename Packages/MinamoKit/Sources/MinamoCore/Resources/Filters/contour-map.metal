// @name "等高線"
// @about "明るさを高さに見立て、地図のような線で描く"
// @category "色と質感"
//
// How it works:
//   Takes the brightness as the height of the land, and draws a line wherever it crosses a round number. Steep places get
//   lines close together. Dividing by the steepness keeps every line equally thin. Every fifth line is thicker, and the
//   colors go from lowland green to mountain brown, both as on a real map.

// @param steps "線の数"       4.0 40.0 18.0
// @param width "線の太さ"     0.5 4.0  1.1
// @param soft  "なだらかさ"   2.0 40.0 12.0
// @param speed "高さの動き"   0.0 3.0  1.0
// @param tint  "元の色"       0.0 1.0  0.12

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

float heightAt(float2 uv, Input in) {
    float sum = 0.0, total = 0.0;
    for (int i = 0; i < 20; i++) {
        float turn = float(i) * 2.4, far = sqrt((float(i) + 0.5) / 20.0) * soft, weight = 1.2 - far / soft;
        float4 c = in.source(clamp(uv + float2(cos(turn), sin(turn)) * far / in.size, 0.001, 0.999));
        sum += brightness(c.rgb) * c.a * weight;
        total += weight;
    }
    // Real land is never flat
    float2 p = uv * in.size / 120.0 + in.time * speed * 0.06;
    return sum / total * 0.66 + (noise(p) * 0.8 + noise(p * 2.3 + 20.0) * 0.2) * 0.34;
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (c.a <= 0.0) { return c; }
    float height = heightAt(uv, in);
    float2 step = 1.5 / in.size;
    float2 slope = float2(heightAt(uv + float2(step.x, 0.0), in), heightAt(uv + float2(0.0, step.y), in)) - height;
    float steep = max(length(slope) / 1.5 * steps, 0.0015);

    float level = height * steps, nearest = round(level);
    float bold = fmod(nearest, 5.0) < 0.5 ? 1.9 : 1.0;
    float line = smoothstep(width * bold * 0.5 + 0.6, width * bold * 0.5 - 0.3, abs(level - nearest) / steep);

    float3 low = float3(0.66, 0.80, 0.62), middle = float3(0.95, 0.91, 0.72), high = float3(0.80, 0.62, 0.46), peak = float3(0.97, 0.96, 0.95);
    float h = saturate(floor(level) / steps);
    float3 land = h < 0.35 ? mix(low, middle, h / 0.35) : h < 0.7 ? mix(middle, high, (h - 0.35) / 0.35) : mix(high, peak, (h - 0.7) / 0.3);
    // Hills lit from the upper left
    land *= 1.0 - clamp(dot(slope, float2(-0.7, -0.7)) * 6.0, -0.15, 0.3);
    land = mix(land, c.rgb, tint);
    return float4(saturate(mix(land, float3(0.40, 0.26, 0.16), line * (bold > 1.5 ? 0.95 : 0.7))), c.a);
}
