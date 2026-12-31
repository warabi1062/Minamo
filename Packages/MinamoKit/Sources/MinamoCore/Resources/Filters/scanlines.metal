// @name "走査線"
// @about "古いテレビのような横線を入れる"
// @category "色と質感"
//
// Adds horizontal lines like those of an old TV.
//
// Stripes:
//   cos goes back and forth between 1 and -1, so giving it the vertical position makes horizontal stripes.

// @param strength "強さ"       0.0  1.0   0.5
// @param count    "線の数"     50.0 500.0 200.0
// @param speed    "流れる速さ" 0.0  10.0  1.0
// @sample count 60

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    // Keeping it within 0 to 1 with fract prevents precision loss after running for a long time
    float wave = cos((uv.y * count - fract(in.time * speed)) * 2.0 * M_PI_F);
    c.rgb *= 1.0 - (0.5 - 0.5 * wave) * strength;
    return c;
}
