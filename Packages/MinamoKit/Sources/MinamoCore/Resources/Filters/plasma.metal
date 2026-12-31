// @name "プラズマ"
// @about "色がゆっくり混ざり合う模様を、絵の後ろに広げる"
// @category "背景"
//
// 切り抜かれた絵にかけると、絵の後ろに広がる。「元の絵も重ねる」をオフにすると、模様だけが出る。
//
// ■ しくみ
//   向きの違う波を足し合わせ、その値でまた波をゆがめる。最後に、値を虹の色に置き換える。

// @behind
// @param opacity "濃さ"         0.0 1.0 1.0
// @param size    "模様の大きさ" 0.2 3.0 1.0
// @param speed   "速さ"         0.0 2.0 0.4
// @param hue     "色合い"       0.0 1.0 0.72
// @param colors  "色の幅"       0.0 1.0 0.25
// @param light   "明るさ"       0.0 1.0 0.7

// 0〜1 を渡すと、虹の色を順に返す
float3 rainbow(float t) {
    return 0.5 + 0.5 * cos(2.0 * M_PI_F * (t + float3(0.0, 0.67, 0.33)));
}

float4 filter(float2 uv, Input in) {
    float2 p = (uv - 0.5) * in.size / in.size.y * 5.0 / size;
    float t = in.time * speed;
    for (int i = 1; i <= 4; i++) {
        float n = float(i);
        p += float2(sin(p.y * 0.9 + t * 0.7 + n * 1.3), cos(p.x * 1.1 - t * 0.5 + n * 2.1)) * 0.7;
    }
    float value = 0.5 + 0.25 * sin(p.x + t) + 0.25 * sin(p.y * 1.3 - t * 0.8);
    float3 color = rainbow(hue + (value - 0.5) * colors * 1.6);
    // 谷を暗く、山を明るくして、奥行きを出す
    color = mix(color * 0.4, mix(color, float3(1.0), 0.25), smoothstep(0.05, 0.95, value)) * (0.3 + light);
    return float4(saturate(color), opacity);
}
