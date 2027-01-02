// @name "水玉"
// @about "ふくらんだり縮んだりする水玉が、斜めに流れる"
//
// How it works:
//   Shifts every other row by half, so that each dot has six neighbors at the same distance. A wave of size runs across them.

// @source
// @param opacity "濃さ"         0.0  1.0 1.0
// @param count   "縦の数"       3.0  30.0 9.0
// @param size    "水玉の大きさ" 0.1  1.0 0.6
// @param pulse   "ふくらみ"     0.0  1.0 0.5
// @param speed   "流れる速さ"   -2.0 2.0 0.4
// @param hue     "色合い"       0.0  1.0 0.93
// @param colors  "色の幅"       0.0  1.0 0.15
// @param back    "背景の濃さ"   0.0  1.0 1.0

// Returns the colors of the rainbow in order for 0 to 1
float3 rainbow(float t) {
    return 0.5 + 0.5 * cos(2.0 * M_PI_F * (t + float3(0.0, 0.67, 0.33)));
}

float4 filter(float2 uv, Input in) {
    float2 p = (uv - 0.5) * in.size / in.size.y * count;
    p += float2(0.8, 0.6) * in.time * speed;
    const float tall = 0.8660254;
    float pixel = count / in.size.y, shown = 0.0;
    float3 dot1 = float3(0.0);
    float row = round(p.y / tall);
    for (int i = -1; i <= 1; i++) {
        float r = row + float(i), shift = (r - 2.0 * floor(r * 0.5)) * 0.5, column = round(p.x - shift);
        float2 at = float2(column + shift, r * tall);
        float wave = sin(at.x * 0.55 + at.y * 0.35 - in.time * 1.4);
        float radius = size * 0.5 * (1.0 - pulse * 0.5 * (0.5 - 0.5 * wave));
        float cover = 1.0 - smoothstep(radius - pixel, radius + pixel, length(p - at));
        if (cover > shown) {
            shown = cover;
            dot1 = mix(rainbow(hue + wave * 0.5 * colors), float3(1.0), 0.22);
        }
    }
    float3 paper = mix(rainbow(hue + 0.03), float3(1.0), 0.80);
    float alpha = shown + back * (1.0 - shown);
    return float4(mix(paper, dot1, shown / max(alpha, 0.001)), alpha * opacity);
}
