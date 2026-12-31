// @name "トンネル"
// @about "奥へ吸い込まれていく模様を、絵の後ろに広げる"
// @category "背景"
//
// 切り抜かれた絵にかけると、絵の後ろに広がる。「元の絵も重ねる」をオフにすると、模様だけが出る。
//
// ■ しくみ
//   中心からの距離の逆数を「奥行き」とみなすと、中心に近いほど遠くに見える。
//   奥行きと角度で市松模様を描き、奥行きを時間で動かすと、トンネルを進んで見える。

// @behind
// @param opacity "濃さ"     0.0  1.0 1.0
// @param speed   "進む速さ" -2.0 2.0 0.5
// @param twist   "ねじれ"   -1.0 1.0 0.3
// @param count   "分ける数" 2.0  16.0 8.0
// @param hue     "色合い"   0.0  1.0 0.6
// @param colors  "色の幅"   0.0  1.0 0.4

// 0〜1 を渡すと、虹の色を順に返す
float3 rainbow(float t) {
    return 0.5 + 0.5 * cos(2.0 * M_PI_F * (t + float3(0.0, 0.67, 0.33)));
}

float4 filter(float2 uv, Input in) {
    // 中心をゆっくり動かして、曲がりくねって見せる
    float2 center = float2(sin(in.time * 0.5), cos(in.time * 0.37)) * 0.12;
    float2 d = (uv - 0.5) * in.size / in.size.y - center;
    float radius = max(length(d), 0.001);
    float depth = 0.4 / radius + in.time * speed * 2.0;
    float around = atan2(d.y, d.x) / (2.0 * M_PI_F) + twist * 0.15 / radius * 0.4 + in.time * twist * 0.05;

    // 升目の境目を光らせる。奥は細かすぎてちらつくので、暗くして隠す
    float2 grid = abs(fract(float2(around * floor(count), depth)) - 0.5) * 2.0;
    float line = smoothstep(0.8, 0.98, grid.x) + smoothstep(0.8, 0.98, grid.y);
    float2 cell = floor(float2(around * floor(count), depth));
    float check = fract((cell.x + cell.y) * 0.5) * 2.0;
    float3 color = rainbow(hue + colors * 0.5 * sin(depth * 0.7));
    color = color * (0.12 + 0.28 * check) + color * saturate(line) * 0.9 + pow(saturate(line - 0.9), 2.0) * 0.3;
    color *= smoothstep(0.03, 0.45, radius);
    return float4(saturate(color), opacity);
}
