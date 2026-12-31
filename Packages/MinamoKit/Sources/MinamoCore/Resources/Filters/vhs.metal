// @name "VHS"
// @about "古いビデオテープのような、色のにじみと横揺れ"
// @category "色と質感"
//
// Color bleeding:
//   Video tapes recorded color more coarsely than brightness. Keeps the brightness, and only blurs the color sideways and shifts it right.
// Distortion:
//   Adds horizontal shaking, a band of distortion that slowly moves down, and fine noise.

// @param strength "強さ"       0.0 1.0 0.7
// @param bleed    "色のにじみ" 0.0 1.0 0.6
// @param shake    "横揺れ"     0.0 1.0 0.4
// @param noise    "ざらつき"   0.0 1.0 0.4
// @sample strength 1.0
// @sample bleed    0.8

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

float brightness(float3 rgb) {
    return dot(rgb, float3(0.299, 0.587, 0.114));
}

// Premultiply so that colors of transparent areas don't bleed in. Outside the image, use the color at its edge
float4 read(float2 uv, Input in) {
    float4 c = in.source(clamp(uv, 0.5 / in.size, 1.0 - 0.5 / in.size));
    return float4(c.rgb * c.a, c.a);
}

float4 filter(float2 uv, Input in) {
    float4 original = in.source(uv);
    if (strength <= 0.0) { return original; }

    float frame = floor(in.time * 24.0), line = floor(uv.y * 270.0);
    float2 position = uv;
    position.x += (random(line, frame) - 0.5) * shake * strength * 0.004;
    position.x += sin(uv.y * 9.0 + in.time * 1.7) * shake * strength * 0.002;
    // A distorted band that takes about 6 seconds to move down
    float band = exp(-abs(fract(uv.y - in.time * 0.16) - 0.5) * 60.0);
    position.x += band * (random(line, frame + 50.0) - 0.3) * strength * 0.05;

    float4 c = read(position, in);
    float4 spread = float4(0.0);
    for (int i = 0; i < 12; i++) {
        float offset = (float(i) / 11.0 - 0.75) * bleed * strength * 0.03;
        spread += read(position + float2(offset, 0.0), in);
    }
    spread /= 12.0;
    float a = c.a;
    if (a <= 0.0) { return float4(0.0); }
    float3 now = c.rgb / a, wide = spread.a > 0.0 ? spread.rgb / spread.a : now;
    float light = brightness(now);
    float3 color = light + (wide - brightness(wide)) * (1.0 + 0.2 * strength);

    float2 grain = floor(uv * in.size / 2.0);
    color += (random(grain.x + frame * 7.0, grain.y) - 0.5) * noise * strength * 0.25;
    color += band * strength * 0.12;
    // Raise the blacks slightly for a faded look
    color = mix(color, color * 0.86 + 0.06, strength);
    color *= 1.0 - 0.12 * strength * float(int(line) & 1);
    return float4(saturate(color), a);
}
