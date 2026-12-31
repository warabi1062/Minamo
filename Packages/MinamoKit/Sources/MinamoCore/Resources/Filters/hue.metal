// @name "色相"
// @about "色合いを変える。回し続けることもできる"
// @category "色と質感"
//
// 色合いを回す。赤 → 緑 → 青 → 赤 の順に変わり、明るさはほぼそのまま。
//
// ■ 色を回す
//   赤・緑・青を 3 つの軸と考え、灰色の線（3 つが同じ値）のまわりに回すと、色合いだけが変わる。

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
