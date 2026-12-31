// @name "色収差"
// @about "輪郭の両側に、水色と赤がずれて見える"
// @category "動きと変形"
//
// Shifts cyan and red to opposite sides of the edges.
//
// Inside the image:
//   Reads red shifted to one side, and green and blue to the other. Cyan and red appear at the edges of white areas.
// At the border with transparent areas:
//   Fills shifted copies of the shape with cyan and red, and puts them behind the original. The edges are clearly tinted whatever the colors are.

// @param strength "強さ"       0.0 1.0   1.0
// @param distance "ずれ"       0.0 60.0  12.0
// @param angle    "向き（度）" 0.0 360.0 45.0
// @padding distance

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float direction = angle * M_PI_F / 180.0;
    float2 shift = float2(cos(direction), sin(direction)) * distance * strength / in.size;
    // Cyan appears on the side opposite to the angle, and red on the side of the angle
    float4 cyan = in.source(uv + shift), red = in.source(uv - shift);

    // Shift the colors inside the image. Keep the original color where the shifted point is transparent
    float3 front = float3(mix(c.r, red.r, red.a), mix(c.gb, cyan.gb, cyan.a));

    // The color behind. Where the two overlap it gets closer to white, as if adding light
    float3 back = float3(0.15, 0.96, 0.93) * cyan.a + float3(1.0, 0.17, 0.33) * red.a;
    float backAlpha = max(cyan.a, red.a);
    back = backAlpha > 0.0 ? saturate(back / backAlpha) : float3(0.0);

    // Premultiply before compositing so that colors of transparent areas don't bleed in, and undo it at the end
    float a = c.a + backAlpha * (1.0 - c.a);
    if (a <= 0.0) { return float4(0.0); }
    return float4((front * c.a + back * backAlpha * (1.0 - c.a)) / a, a);
}
