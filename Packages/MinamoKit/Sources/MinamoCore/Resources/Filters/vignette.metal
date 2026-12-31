// @name "ビネット"
// @about "四隅を暗くして、中央を目立たせる"
// @category "光"
//
// Darkens the corners to draw attention to the center. Best placed right before the final output.
//
// Splitting up the code:
//   When it gets long, add functions to this file. @param names can be used in those functions too.

// @param strength "強さ"       0.0 1.0 0.5
// @param radius   "明るい範囲" 0.0 1.0 0.5
// @param softness "ぼかし"     0.05 1.0 0.6

// The distance, with 0 at the center and 1 at the corners
float distanceFromCenter(float2 uv) {
    return length(uv - 0.5) / length(float2(0.5));
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    // smoothstep(a, b, x) goes smoothly from 0 to 1 as x moves from a to b
    float shade = smoothstep(radius, radius + softness, distanceFromCenter(uv));
    c.rgb *= 1.0 - shade * strength;
    return c;
}
