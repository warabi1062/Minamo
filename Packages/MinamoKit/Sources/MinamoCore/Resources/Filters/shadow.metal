// @name "影"
// @about "切り抜かれた絵の後ろに影を落とす"
//
// 透過された絵の後ろに影を落とす。いくつかのソースを「レイヤー合成」でまとめてからかけると、
// 全体の輪郭に 1 つの影が付く。
//
// ■ ぼかし
//   ぼかしは、まわりの色をたくさん調べて平均するとできる。ここでは不透明度だけを平均している。
//   調べる場所は、うずまき状に散らすと少ない回数でもきれいに見える。

// @param offsetX "横のずれ" -60.0 60.0 12.0
// @param offsetY "縦のずれ" -60.0 60.0 12.0
// @param blur    "ぼかし"    0.0 40.0 14.0
// @param opacity "濃さ"      0.0 1.0  0.5
// @param red     "影の赤"    0.0 1.0  0.0
// @param green   "影の緑"    0.0 1.0  0.0
// @param blue    "影の青"    0.0 1.0  0.0
// ずれとぼかしの最大を足した大きさまで、外側に描けるようにする
// @padding 100

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (c.a >= 1.0) { return c; }

    const int samples = 48;
    float shadow = 0.0;
    for (int i = 0; i < samples; i++) {
        float radius = sqrt((float(i) + 0.5) / float(samples)) * blur;
        float angle = float(i) * 2.3999632;
        float2 offset = float2(offsetX, offsetY) + float2(cos(angle), sin(angle)) * radius;
        shadow += in.source(uv - offset / in.size).a;
    }
    shadow = shadow / float(samples) * opacity;

    // 影の上に元の絵を重ねる
    float a = c.a + shadow * (1.0 - c.a);
    if (a <= 0.0) { return float4(0.0); }
    float3 color = (c.rgb * c.a + float3(red, green, blue) * shadow * (1.0 - c.a)) / a;
    return float4(color, a);
}
