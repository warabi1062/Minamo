// @name "タイル"
// @about "同じ絵を、縦横に並べて流す"
// @category "動きと変形"
//
// 縮めた絵を敷き詰める。「交互に裏返す」を 1 にすると、継ぎ目がつながった模様になる。

// @param strength "強さ"         0.0  1.0 1.0
// @param count    "並べる数"     1.0  8.0 3.0
// @param speedX   "横に流れる速さ" -1.0 1.0 0.1
// @param speedY   "縦に流れる速さ" -1.0 1.0 0.0
// @param stagger  "1段ごとにずらす" 0.0 1.0 0.0
// @param flip     "交互に裏返す" 0.0  1.0 0.0

// 透明なところの色が混ざらないように、不透明度を掛けて読む。絵の端の外は、端の色を使う
float4 read(float2 uv, Input in) {
    float4 c = in.source(clamp(uv, 0.5 / in.size, 1.0 - 0.5 / in.size));
    return float4(c.rgb * c.a, c.a);
}

// 掛けた不透明度を、割って戻す
float4 straight(float4 c) {
    return c.a > 0.0 ? float4(c.rgb / c.a, c.a) : float4(0.0);
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float2 position = (uv - 0.5) * count + 0.5 - float2(speedX, speedY) * in.time;
    position.x += floor(position.y) * stagger * 0.5;
    float2 cell = floor(position), inside = position - cell;
    if (flip > 0.5) { inside = mix(inside, 1.0 - inside, abs(cell - 2.0 * floor(cell / 2.0))); }

    // 縮めると細かい線がちらつくので、縮めた分だけまわりと混ぜる
    float4 result = float4(0.0);
    for (int i = 0; i < 4; i++) {
        float2 offset = (float2(float(i & 1), float(i >> 1)) - 0.5) * 0.5 * count / in.size;
        result += read(inside + offset, in) / 4.0;
    }
    return straight(mix(float4(c.rgb * c.a, c.a), result, strength));
}
