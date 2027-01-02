// @name "青海波"
// @about "重なった半円の輪が、内から外へ広がり続ける"
//
// How it works:
//   Lays rows of circles over each other from the back to the front, so that only the top of each circle stays visible.

// @source
// @param opacity "濃さ"         0.0  1.0 1.0
// @param count   "縦の数"       2.0  20.0 6.0
// @param rings   "輪の数"       1.0  8.0 4.0
// @param width   "線の太さ"     0.05 0.95 0.5
// @param speed   "速さ"         -2.0 2.0 0.3
// @param hue     "色合い"       0.0  1.0 0.58
// @param colors  "色の幅"       0.0  1.0 0.15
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
    // The radius of a circle is 1, and a row is half as tall
    float2 p = (uv - 0.5) * in.size / in.size.y * count;
    float pixel = count / in.size.y, top = floor(p.y * 2.0) + 2.0;
    float away = 1.0;
    float2 middle = float2(0.0);
    for (int i = 0; i < 5; i++) {
        float row = top - float(i), shift = row - 2.0 * floor(row * 0.5);
        float2 at = float2(round((p.x - shift) * 0.5) * 2.0 + shift, row * 0.5);
        float d = length(p - at);
        if (d < 1.0) {
            away = d;
            middle = at;
            break;
        }
    }
    float wave = 0.5 + 0.5 * sin(middle.x / count * 4.0 + middle.y / count * 3.0 - in.time * speed * 2.0);
    float phase = fract(away * rings - in.time * speed), soft = pixel * rings;
    float line = smoothstep(0.0, soft, phase) * (1.0 - smoothstep(width, width + soft, phase));
    // Always close the outline, so that the circles stay separate
    float rim = smoothstep(1.0 - 0.05 - pixel, 1.0 - 0.05, away);
    float3 color = mix(rainbow(hue + (wave - 0.5) * colors), float3(1.0), 0.25) * (0.6 + 0.4 * wave);
    float3 paper = mix(rainbow(hue), float3(0.5), 0.2) * 0.16;
    float4 result = over(mix(color, float3(1.0), rim * 0.6), max(line, rim), paper, back);
    return float4(result.rgb, result.a * opacity);
}
