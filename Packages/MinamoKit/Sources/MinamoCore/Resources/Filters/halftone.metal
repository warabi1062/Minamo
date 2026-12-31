// @name "網点"
// @about "漫画や印刷物のような、点の大きさで濃さを表した絵にする"
// @category "色と質感"
//
// Divides the image into a slanted grid, with larger dots in darker areas. Lowering `color` turns it into a black and white comic.

// @param strength "強さ"     0.0  1.0  1.0
// @param size     "点の間隔" 4.0  40.0 12.0
// @param angle    "点の角度" 0.0  90.0 45.0
// @param color    "色を残す" 0.0  1.0  1.0
// @sample size 9

float brightness(float3 rgb) {
    return dot(rgb, float3(0.299, 0.587, 0.114));
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float turn = angle * M_PI_F / 180.0;
    float2x2 rotate = float2x2(cos(turn), sin(turn), -sin(turn), cos(turn));
    float2 position = (uv * in.size) * rotate;
    float2 center = (floor(position / size) + 0.5) * size;
    float4 there = in.source((rotate * center) / in.size);
    // For transparent cells, use the color of the current point instead
    float3 base = there.a > 0.0 ? there.rgb : c.rgb;

    float radius = sqrt(1.0 - brightness(base)) * size * 0.72;
    float ink = saturate(radius - distance(position, center) + 0.5);
    // Make the paper lighter and the ink darker, so that the dots stand out
    float3 paper = mix(float3(1.0), mix(base, float3(1.0), 0.55), color);
    float3 dot = mix(float3(0.08), base * 0.6, color);
    c.rgb = mix(c.rgb, mix(paper, dot, ink), strength);
    return c;
}
