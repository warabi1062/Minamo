// @name "網点"
// @about "漫画や印刷物のような、点の大きさで濃さを表した絵にする"
// @category "色と質感"
//
// 絵を斜めのマス目に分け、暗いところほど大きな点を打つ。「色を残す」を下げると、白黒の漫画になる。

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
    // 透明なマスは、今の点の色で代える
    float3 base = there.a > 0.0 ? there.rgb : c.rgb;

    float radius = sqrt(1.0 - brightness(base)) * size * 0.72;
    float ink = saturate(radius - distance(position, center) + 0.5);
    // 紙は明るく、インクは濃くして、点をはっきりさせる
    float3 paper = mix(float3(1.0), mix(base, float3(1.0), 0.55), color);
    float3 dot = mix(float3(0.08), base * 0.6, color);
    c.rgb = mix(c.rgb, mix(paper, dot, ink), strength);
    return c;
}
