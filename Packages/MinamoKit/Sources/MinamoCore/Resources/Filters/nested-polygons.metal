// @name "重なる多角形"
// @about "入れ子になった多角形が、ねじれながら広がる"
//
// How it works:
//   Each polygon is larger than the one inside by the same ratio, and turned by the same angle.
//   Growing by one step then looks the same as the start, so the motion never ends.

// @source
// @param opacity "濃さ"         0.0  1.0 1.0
// @param sides   "角の数"       3.0  10.0 3.0
// @param count   "重なりの数"   4.0  30.0 16.0
// @param width   "線の太さ"     0.3  8.0 2.0
// @param twist   "ねじれ"       -1.0 1.0 0.3
// @param speed   "広がる速さ"   -2.0 2.0 0.4
// @param hue     "色合い"       0.0  1.0 0.75
// @param colors  "色の幅"       0.0  1.0 0.45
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

float4 filter(float2 uv, Input in) {
    float2 p = (uv - 0.5) * in.size / in.size.y;
    float corners = round(sides), corner = 2.0 * M_PI_F / corners, total = round(count);
    float angle = atan2(p.y, p.x), away = length(p), pixel = 1.0 / in.size.y;
    // Large enough to leave the picture even where a side is closest to the center
    float ratio = pow(1.25 / cos(corner * 0.5) / 0.012, 1.0 / total), grown = fract(in.time * speed);
    // Turns along with the growth, so that one step leads exactly to the next polygon
    float3 color = float3(0.0);
    float cover = 0.0;
    for (int i = -1; i <= int(total); i++) {
        float n = float(i) + grown, size = 0.012 * pow(ratio, n);
        float a = angle + M_PI_F * 0.5 + n * twist * 0.35 + in.time * speed * (-twist * 0.35 + 0.08);
        float side = cos(a - round(a / corner) * corner) * away;
        float thick = max(width / 1080.0 * (0.35 + size * 1.6), 0.6 * pixel);
        float line = 1.0 - smoothstep(thick - pixel * 0.5, thick + pixel, abs(side - size * cos(corner * 0.5)));
        float s = n / total;
        float3 tint = mix(rainbow(hue + (s - 0.5) * colors), float3(1.0), 0.15);
        color = mix(color, tint, line);
        cover = max(cover, line * smoothstep(0.0, 0.25, s));
    }
    float4 result = over(color, cover, rainbow(hue) * 0.06, back);
    return float4(result.rgb, result.a * opacity);
}
