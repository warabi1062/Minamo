// @name "走査線"
// @about "古いテレビのような横線を入れる"
// @category "色と質感"
//
// 古いテレビのような横線を入れる。
//
// ■ しま模様
//   cos は 1 と -1 の間を行き来するので、縦の位置を渡すと、横線のしま模様になる。

// @param strength "強さ"       0.0  1.0   0.5
// @param count    "線の数"     50.0 500.0 200.0
// @param speed    "流れる速さ" 0.0  10.0  1.0
// @sample count 60

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    // fract で 0〜1 に収めておくと、長く動かしても計算が粗くならない
    float wave = cos((uv.y * count - fract(in.time * speed)) * 2.0 * M_PI_F);
    c.rgb *= 1.0 - (0.5 - 0.5 * wave) * strength;
    return c;
}
