// @name "リムライト"
// @about "横や後ろから照らされたように、輪郭の内側が光る"
// @category "光"
//
// Brightens the edges of a cutout on the side the light comes from. Matching the angle to the bright side of the background makes it blend in.
//
// How it works:
//   If a point slightly toward the light is transparent, this is an edge that the light hits.
//   `spill` is how far the light leaks outside the edge.

// @param strength "強さ"       0.0    1.0   0.8
// @param angle    "光の向き"   -180.0 180.0 -45.0
// @param width    "幅"         1.0    60.0  16.0
// @param spill    "にじみ"     0.0    40.0  10.0
// @param red      "光の赤"     0.0    1.0   1.0
// @param green    "光の緑"     0.0    1.0   0.9
// @param blue     "光の青"     0.0    1.0   0.7
// @padding spill
// @sample strength 1.0
// @sample width    12.0

// Premultiply so that colors of transparent areas don't bleed in. Outside the image, use the color at its edge
float4 read(float2 uv, Input in) {
    float4 c = in.source(clamp(uv, 0.5 / in.size, 1.0 - 0.5 / in.size));
    return float4(c.rgb * c.a, c.a);
}

// Close to 1 on edges that the light hits
float rim(float2 uv, Input in) {
    if (any(uv < 0.0) || any(uv > 1.0)) { return 0.0; }
    float here = in.source(uv).a;
    if (here <= 0.0) { return 0.0; }
    float direction = angle * M_PI_F / 180.0;
    float open = 0.0;
    for (int i = 1; i <= 6; i++) {
        float2 offset = float2(cos(direction), sin(direction)) * width * float(i) / 6.0;
        open += 1.0 - read(uv + offset / in.size, in).a;
    }
    return here * smoothstep(0.0, 1.0, open / 6.0);
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float3 color = float3(red, green, blue);
    float light = rim(uv, in) * strength;
    c.rgb = 1.0 - (1.0 - c.rgb) * (1.0 - color * light);
    if (spill <= 0.0) { return c; }

    float around = 0.0;
    for (int i = 0; i < 16; i++) {
        float r = sqrt((float(i) + 0.5) / 16.0) * spill, turn = float(i) * 2.3999632;
        around += rim(uv + float2(cos(turn), sin(turn)) * r / in.size, in);
    }
    around = saturate(around / 16.0 * strength);
    float a = c.a + around * (1.0 - c.a);
    if (a <= 0.0) { return float4(0.0); }
    float3 lit = c.rgb * c.a + color * around * (1.0 - c.a) + color * around * c.a * 0.3;
    return float4(saturate(lit / a), a);
}
