// @name "万華鏡"
// @about "鏡で囲んだように、放射状の模様にする"
// @category "動きと変形"
//
// ■ しくみ
//   中心からの角度を扇形に分け、どの扇にも同じところを映す。1 つおきに裏返すと、継ぎ目がつながる。

// @param strength "強さ"       0.0  1.0  1.0
// @param count    "分ける数"   2.0  16.0 6.0
// @param zoom     "拡大"       0.3  3.0  1.0
// @param x        "映す場所 横" 0.0 1.0  0.5
// @param y        "映す場所 縦" 0.0 1.0  0.5
// @param speed    "回る速さ"   -1.0 1.0  0.1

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

    float2 d = (uv - 0.5) * in.size;
    float slice = M_PI_F / floor(count + 0.5);
    float turn = in.time * speed;
    float angle = atan2(d.y, d.x) + turn;
    angle = abs(angle - 2.0 * slice * floor(angle / (2.0 * slice) + 0.5));
    // 模様が回るだけでなく、映すところも少しずつ変える
    angle += turn * 0.5;
    float2 position = float2(x, y) + float2(cos(angle), sin(angle)) * length(d) / zoom / in.size;
    // 端まで来たら、鏡のように折り返す
    position = abs(fract(position * 0.5 + 0.5) * 2.0 - 1.0);

    float4 now = float4(c.rgb * c.a, c.a);
    return straight(mix(now, read(position, in), strength));
}
