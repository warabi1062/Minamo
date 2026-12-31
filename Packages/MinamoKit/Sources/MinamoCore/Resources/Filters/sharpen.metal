// @name "シャープ"
// @about "輪郭を強めて、くっきり見せる"
// @category "基本"
//
// Keeps facial features clear when shown small in a call.
//
// How it works:
//   Adds the difference from the surrounding average to the original color. The difference is large at edges, so only those get stronger.

// @param strength "強さ"       0.0 1.0 0.4
// @param width    "輪郭の太さ" 0.5 6.0 1.5
// @sample strength 1.0
// @sample width    3.0

// Premultiply so that colors of transparent areas don't bleed in. Outside the image, use the color at its edge
float4 read(float2 uv, Input in) {
    float4 c = in.source(clamp(uv, 0.5 / in.size, 1.0 - 0.5 / in.size));
    return float4(c.rgb * c.a, c.a);
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0 || c.a <= 0.0) { return c; }

    float4 around = float4(0.0);
    for (int i = 0; i < 8; i++) {
        float angle = float(i) * M_PI_F / 4.0;
        around += read(uv + float2(cos(angle), sin(angle)) * width / in.size, in);
    }
    // Keep colors stable at the border with transparent areas
    if (around.a > 0.0) { c.rgb = saturate(c.rgb + (c.rgb - around.rgb / around.a) * strength * 2.5 * around.a / 8.0); }
    return c;
}
