// @name "流れる線"
// @about "細い光の線が束になり、布のようにうねる"
//
// The background is transparent.
// How it works:
//   Each line follows the same waves as the line next to it, slightly later. The bundle then looks like one sheet that twists.

// @source
// @param opacity "濃さ"       0.0  1.0 1.0
// @param count   "線の数"     4.0  60.0 32.0
// @param width   "線の太さ"   0.3  5.0 1.3
// @param spread  "束の広がり" 0.0  2.0 0.8
// @param wave    "うねり"     0.0  2.0 1.0
// @param speed   "速さ"       -2.0 2.0 0.5
// @param hue     "色合い"     0.0  1.0 0.55
// @param colors  "色の幅"     0.0  1.0 0.35

// Returns the colors of the rainbow in order for 0 to 1
float3 rainbow(float t) {
    return 0.5 + 0.5 * cos(2.0 * M_PI_F * (t + float3(0.0, 0.67, 0.33)));
}

// Light on a transparent background. The brightness becomes the opacity
float4 glow(float3 light) {
    float strength = max(max(light.r, light.g), light.b);
    return float4(light / max(strength, 0.001), saturate(strength));
}

float4 filter(float2 uv, Input in) {
    float x = (uv.x - 0.5) * in.size.x / in.size.y, y = uv.y - 0.5, t = in.time * speed;
    float thick = max(width / 1080.0, 0.7 / in.size.y);
    float3 sum = float3(0.0);
    int lines = int(round(count));
    for (int i = 0; i < lines; i++) {
        float s = float(i) / max(float(lines - 1), 1.0), late = s * 1.9;
        float a = x * 2.3 + t * 0.9 + late, b = x * 4.1 - t * 0.6 + late * 1.6, c = x * 1.1 - t * 0.35 + late * 0.7;
        float twist = sin(x * 1.5 - t * 0.4) * 0.65 + 0.35 * sin(x * 2.9 + t * 0.3);
        float at = (s - 0.5) * spread * twist * 0.7 + wave * (0.13 * sin(a) + 0.045 * sin(b) + 0.09 * sin(c));
        float slope = (s - 0.5) * spread * 0.7 * (cos(x * 1.5 - t * 0.4) * 0.975 + cos(x * 2.9 + t * 0.3) * 1.015)
            + wave * (0.299 * cos(a) + 0.1845 * cos(b) + 0.099 * cos(c));
        // Measure straight across the line, so that steep parts don't get thicker
        float away = abs(y - at) / sqrt(1.0 + slope * slope);
        float core = exp(-away * away / (thick * thick)), halo = exp(-away / (thick * 7.0)) * 0.10;
        float bright = 0.55 + 0.45 * sin(x * 3.0 - t * 2.0 + s * 9.0);
        sum += mix(rainbow(hue + (s - 0.5) * colors), float3(1.0), 0.18) * (core + halo) * bright;
    }
    float4 result = glow(1.0 - exp(-sum * 1.1));
    return float4(result.rgb, result.a * opacity);
}
