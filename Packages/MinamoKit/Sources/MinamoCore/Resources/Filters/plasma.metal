// @name "プラズマ"
// @about "色がゆっくり混ざり合う模様を、絵の後ろに広げる"
// @category "背景"
//
// Applied to a cutout, it spreads behind the image. Turn off overlaying the original to get only the pattern.
//
// How it works:
//   Adds waves in different directions, and distorts more waves with the result. The final value is mapped to rainbow colors.

// @behind
// @param opacity "濃さ"         0.0 1.0 1.0
// @param size    "模様の大きさ" 0.2 3.0 1.0
// @param speed   "速さ"         0.0 2.0 0.4
// @param hue     "色合い"       0.0 1.0 0.72
// @param colors  "色の幅"       0.0 1.0 0.25
// @param light   "明るさ"       0.0 1.0 0.7

// Returns the colors of the rainbow in order for 0 to 1
float3 rainbow(float t) {
    return 0.5 + 0.5 * cos(2.0 * M_PI_F * (t + float3(0.0, 0.67, 0.33)));
}

float4 filter(float2 uv, Input in) {
    float2 p = (uv - 0.5) * in.size / in.size.y * 5.0 / size;
    float t = in.time * speed;
    for (int i = 1; i <= 4; i++) {
        float n = float(i);
        p += float2(sin(p.y * 0.9 + t * 0.7 + n * 1.3), cos(p.x * 1.1 - t * 0.5 + n * 2.1)) * 0.7;
    }
    float value = 0.5 + 0.25 * sin(p.x + t) + 0.25 * sin(p.y * 1.3 - t * 0.8);
    float3 color = rainbow(hue + (value - 0.5) * colors * 1.6);
    // Darken the valleys and brighten the peaks to add depth
    color = mix(color * 0.4, mix(color, float3(1.0), 0.25), smoothstep(0.05, 0.95, value)) * (0.3 + light);
    return float4(saturate(color), opacity);
}
