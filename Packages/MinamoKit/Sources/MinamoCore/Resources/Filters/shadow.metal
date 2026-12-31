// @name "影"
// @about "切り抜かれた絵の後ろに影を落とす"
// @category "基本"
//
// 透過された絵の後ろに影を落とす。いくつかのソースを「レイヤー合成」でまとめてからかけると、
// 全体の輪郭に 1 つの影が付く。
//
// ■ ぼかし
//   ぼかしは、まわりの色をたくさん調べて平均するとできる。ここでは不透明度だけを平均している。
//   調べる場所は、うずまき状に散らすと少ない回数でもきれいに見える。

// ■ 後ろに敷く
//   「@behind」と書くと、後ろに敷くものだけを返せばよい。元の絵は、アプリが上に重ねる。
//   ノードの「元の絵も重ねる」をオフにすると、返したものだけが出るので、影だけに別のフィルターをかけられる。

// @behind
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
    const int samples = 48;
    float shadow = 0.0;
    for (int i = 0; i < samples; i++) {
        float radius = sqrt((float(i) + 0.5) / float(samples)) * blur;
        float angle = float(i) * 2.3999632;
        float2 offset = float2(offsetX, offsetY) + float2(cos(angle), sin(angle)) * radius;
        shadow += in.source(uv - offset / in.size).a;
    }
    return float4(red, green, blue, shadow / float(samples) * opacity);
}
