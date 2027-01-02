// @name "六角形"
// @about "六角形が中心から順にふくらみ、輪になって広がる"
//
// How it works:
//   The size of each hexagon follows a wave that spreads from the center.

// @source
// @param opacity "濃さ"         0.0  1.0 1.0
// @param count   "縦の数"       3.0  30.0 9.0
// @param size    "大きさ"       0.1  1.0 0.9
// @param pulse   "ふくらみ"     0.0  1.0 0.7
// @param speed   "速さ"         -2.0 2.0 0.5
// @param hollow  "中抜き"       0.0  1.0 0.0
// @param hue     "色合い"       0.0  1.0 0.48
// @param colors  "色の幅"       0.0  1.0 0.3
// @param back    "背景の濃さ"   0.0  1.0 1.0

// Returns the colors of the rainbow in order for 0 to 1
float3 rainbow(float t) {
    return 0.5 + 0.5 * cos(2.0 * M_PI_F * (t + float3(0.0, 0.67, 0.33)));
}

// Puts a shape on the background. `back` is how opaque the background is
float4 over(float3 shape, float cover, float3 behind, float back) {
    float alpha = cover + back * (1.0 - cover);
    return float4(mix(behind, shape, cover / max(alpha, 0.001)), alpha);
}

// A tiling of hexagons with a width of 1. Returns the position from the middle of the nearest one
float2 hexagon(float2 p, thread float2 &middle) {
    float2 s = float2(1.0, 1.7320508);
    float2 a = p - s * floor(p / s + 0.5), b = p - s * (floor(p / s) + 0.5);
    float2 d = dot(a, a) < dot(b, b) ? a : b;
    middle = p - d;
    return d;
}

// 0 in the middle of a hexagon and 0.5 on its sides
float reach(float2 d) { return max(abs(d.x), dot(abs(d), float2(0.5, 0.8660254))); }

float4 filter(float2 uv, Input in) {
    float2 p = (uv - 0.5) * in.size / in.size.y * count, middle;
    float2 d = hexagon(p, middle);
    float away = reach(d), pixel = count / in.size.y;
    float wave = 0.5 + 0.5 * sin(length(middle) / count * 11.0 - in.time * speed * 3.0);
    float radius = 0.5 * size * (1.0 - pulse * 0.8 * (1.0 - wave));
    float cover = 1.0 - smoothstep(radius - pixel, radius + pixel, away);
    cover *= smoothstep(-pixel, pixel, away - radius * hollow * 0.92 + (hollow > 0.0 ? 0.0 : 1.0));
    float3 tint = rainbow(hue + (wave - 0.5) * colors);
    float3 color = mix(tint, float3(1.0), 0.12) * (0.45 + 0.55 * wave);
    float4 result = over(color, cover, rainbow(hue) * 0.09, back);
    return float4(result.rgb, result.a * opacity);
}
