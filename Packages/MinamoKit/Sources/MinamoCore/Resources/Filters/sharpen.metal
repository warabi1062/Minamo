// @name "シャープ"
// @about "輪郭を強めて、くっきり見せる"
// @category "基本"
//
// 通話の画面で小さく映るときに、目鼻立ちをはっきりさせる。
//
// ■ しくみ
//   まわりの平均との差を、元の色に足す。差が大きいのは輪郭なので、そこだけ強まる。

// @param strength "強さ"       0.0 1.0 0.4
// @param width    "輪郭の太さ" 0.5 6.0 1.5
// @sample strength 1.0
// @sample width    3.0

// 透明なところの色が混ざらないように、不透明度を掛けて読む。絵の端の外は、端の色を使う
float4 read(float2 uv, Input in) {
    float4 c = in.source(clamp(uv, 0.5 / in.size, 1.0 - 0.5 / in.size));
    return float4(c.rgb * c.a, c.a);
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0 || c.a <= 0.0) { return c; }

    float4 around = float4(0.0);
    for (int i = 0; i < 8; i++) {
        float angle = float(i) * M_PI_F / 4.0;
        around += read(uv + float2(cos(angle), sin(angle)) * width / in.size, in);
    }
    // 透明なところとの境目で、色が暴れないようにする
    if (around.a > 0.0) { c.rgb = saturate(c.rgb + (c.rgb - around.rgb / around.a) * strength * 2.5 * around.a / 8.0); }
    return c;
}
