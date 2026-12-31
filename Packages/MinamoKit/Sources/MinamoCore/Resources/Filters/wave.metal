// @name "波打ち"
// @about "水面のように、絵をゆらゆらとゆがめる"
// @category "動きと変形"
//
// 水面のように、絵をゆらゆらとゆがめる。
//
// ■ 絵をゆがめる
//   色を変えるのではなく、「どこの色を読むか」をずらすと、絵の形が変わる。
// ■ 端の処理
//   絵の外を読むと透明になるので、端で折り返して、鏡のように内側を読む。

// @param strength "強さ"     0.0 1.0   0.5
// @param width    "ゆれ幅"   0.0 100.0 30.0
// @param count    "波の数"   0.5 20.0  3.0
// @param speed    "速さ"     0.0 3.0   0.4

float4 filter(float2 uv, Input in) {
    float time = fract(in.time * speed);
    float2 offset;
    offset.x = sin((uv.y * count + time) * 2.0 * M_PI_F);
    offset.y = cos((uv.x * count + time) * 2.0 * M_PI_F) * 0.5;
    float2 position = uv + offset * width * strength / in.size;
    return in.source(1.0 - abs(1.0 - abs(position)));
}
