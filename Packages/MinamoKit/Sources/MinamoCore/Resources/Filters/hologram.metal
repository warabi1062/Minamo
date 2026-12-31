// @name "ホログラム"
// @about "空中に投影したような、青く透ける絵にする"
// @category "色と質感"
//
// Turns everything into one color, adds moving lines and makes it slightly transparent. Brighter edges make it look like an image made of light.

// @param strength "強さ"       0.0 1.0  1.0
// @param clear    "透け具合"   0.0 1.0  0.25
// @param lines    "横線の間隔" 2.0 30.0 6.0
// @param shake    "乱れ"       0.0 1.0  0.3
// @param red      "色の赤"     0.0 1.0  0.2
// @param green    "色の緑"     0.0 1.0  0.7
// @param blue     "色の青"     0.0 1.0  1.0
// @padding 40
// @sample lines 5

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

float4 filter(float2 uv, Input in) {
    float4 original = in.source(uv);
    if (strength <= 0.0) { return original; }

    // Now and then, horizontal bands shift sideways
    float frame = floor(in.time * 10.0), band = floor(uv.y * 24.0);
    float2 position = uv;
    if (random(band, frame) < shake * 0.12) { position.x += (random(band, frame + 90.0) - 0.5) * 60.0 / in.size.x * strength; }

    float4 c = in.source(position);
    float2 pixel = 2.0 / in.size;
    float edge = 0.0;
    for (int i = 0; i < 4; i++) {
        float2 side = float2(i < 2 ? (i == 0 ? 1.0 : -1.0) : 0.0, i < 2 ? 0.0 : (i == 2 ? 1.0 : -1.0));
        edge += abs(in.source(position + side * pixel).a - c.a);
    }
    float y = uv.y * in.size.y;
    float line = 0.5 + 0.5 * sin((y / lines - in.time * 2.0) * 2.0 * M_PI_F);
    float sweep = exp(-abs(fract(uv.y + in.time * 0.25) - 0.5) * 18.0);

    float light = brightness(c.rgb);
    // Widen differences in the middle tones, so that the face stays visible even with bright clothes or backgrounds
    light = smoothstep(0.1, 1.0, light);
    float3 color = float3(red, green, blue) * (0.12 + light * 0.8) + pow(light, 4.0) * 0.2;
    color += sweep * 0.25 + saturate(edge) * 0.5;
    float a = c.a * (1.0 - clear * (1.0 - 0.5 * light)) * mix(0.55, 1.0, line);
    return float4(mix(original.rgb, saturate(color), strength), mix(original.a, saturate(a), strength));
}
