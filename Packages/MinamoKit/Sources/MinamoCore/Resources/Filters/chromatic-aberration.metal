// @name "色収差"
// @about "輪郭の両側に、水色と赤がずれて見える"
// @category "動きと変形"
//
// 水色と赤が、輪郭の両側にずれて見える。
//
// ■ 絵の中
//   赤だけを片側に、緑と青を反対側にずらして読む。白いところの縁に、水色と赤が出る。
// ■ 透明なところとの境目
//   ずらした形を水色と赤で塗って、元の絵の後ろに敷く。どんな色の絵でも、縁がはっきり色づく。

// @param strength "強さ"       0.0 1.0   1.0
// @param distance "ずれ"       0.0 60.0  12.0
// @param angle    "向き（度）" 0.0 360.0 45.0
// @padding distance

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float direction = angle * M_PI_F / 180.0;
    float2 shift = float2(cos(direction), sin(direction)) * distance * strength / in.size;
    // 水色は向きの反対側、赤は向きの側に出る
    float4 cyan = in.source(uv + shift), red = in.source(uv - shift);

    // 絵の中の色をずらす。ずらした先が透明なら、元の色のままにする
    float3 front = float3(mix(c.r, red.r, red.a), mix(c.gb, cyan.gb, cyan.a));

    // 後ろに敷く色。2 つが重なるところは、光を足したように白に近づく
    float3 back = float3(0.15, 0.96, 0.93) * cyan.a + float3(1.0, 0.17, 0.33) * red.a;
    float backAlpha = max(cyan.a, red.a);
    back = backAlpha > 0.0 ? saturate(back / backAlpha) : float3(0.0);

    // 透明なところの色が混ざらないように、不透明度を掛けてから重ね、最後に割って戻す
    float a = c.a + backAlpha * (1.0 - c.a);
    if (a <= 0.0) { return float4(0.0); }
    return float4((front * c.a + back * backAlpha * (1.0 - c.a)) / a, a);
}
