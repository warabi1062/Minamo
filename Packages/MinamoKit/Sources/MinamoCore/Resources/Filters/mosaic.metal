// @name "モザイク"
// @about "絵を粗い四角に置き換える"
// @category "色と質感"
//
// 絵を粗い四角に置き換える。「強さ」を上げるほど、四角が大きくなる。
//
// ■ 四角の中の平均
//   1 点だけを読むと、動いたときにちらつく。四角の中の 16 か所を読んで平均する。

// @param strength "強さ"             0.0 1.0   1.0
// @param size     "いちばん粗いとき" 4.0 200.0 40.0

float4 filter(float2 uv, Input in) {
    if (strength <= 0.0) { return in.source(uv); }

    float pixels = mix(1.0, size, strength);
    // 四角の並びを、絵の中央に合わせる
    float2 center = in.size * 0.5;
    float2 corner = floor((uv * in.size - center) / pixels) * pixels + center;

    // 透明なところの色が混ざらないように、不透明度を掛けて足し、最後に割って戻す
    float4 sum = float4(0.0);
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            // 端の四角は絵からはみ出すので、内側に収めて読む
            float2 position = clamp(corner + (float2(x, y) + 0.5) / 4.0 * pixels, float2(0.5), in.size - 0.5);
            float4 c = in.source(position / in.size);
            sum += float4(c.rgb * c.a, c.a);
        }
    }
    return sum.a > 0.0 ? float4(sum.rgb / sum.a, sum.a / 16.0) : float4(0.0);
}
