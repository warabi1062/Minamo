// @name "マスク"
// @about "「マスク」につないだ絵の形で切り抜く"
// @category "基本"
//
// Cuts out the shape of the image connected to the mask input.
//
// The second input:
//   Writing @input name "Label" adds an input to the node, and in.name(uv) reads the color of its image.
//   The images line up as they appear on screen, so moving the mask source moves the cutout as well.
//   While nothing is connected, the whole filter passes the image through.

// @input mask "マスク"
// @param invert     "反転"         0.0 1.0 0.0
// @param brightness "明るさも使う" 0.0 1.0 0.0

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    float4 m = in.mask(uv);
    // Normally keeps the opaque areas. Raising `brightness` keeps the brighter areas
    float amount = m.a * mix(1.0, dot(m.rgb, float3(0.2126, 0.7152, 0.0722)), brightness);
    c.a *= mix(amount, 1.0 - amount, invert);
    return c;
}
