// @name "色相"
// @about "色合いを変える。回し続けることもできる"
// @category "色と質感"
//
// Rotates the hue from red → green → blue → red, while mostly keeping the brightness.
//
// Rotating colors:
//   With red, green and blue as three axes, rotating around the gray line (where all three are equal) changes only the hue.

// @param strength "強さ"           0.0    1.0   1.0
// @param angle    "回す角度"       -180.0 180.0 90.0
// @param speed    "回り続ける速さ" 0.0    1.0   0.0

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float turn = (angle / 360.0 + fract(in.time * speed)) * 2.0 * M_PI_F;
    float3 axis = float3(0.57735);
    float3 rotated = c.rgb * cos(turn) + cross(axis, c.rgb) * sin(turn) + axis * dot(axis, c.rgb) * (1.0 - cos(turn));
    c.rgb = mix(c.rgb, saturate(rotated), strength);
    return c;
}
