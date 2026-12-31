// @name "ぼかし"
// @about "ピントが外れたように、全体をぼかす"
// @category "基本"
//
// 背景の絵にかけると、手前のものが目立つ。
//
// ■ しくみ
//   まわりの色を、うずまき状に散らした場所から読んで平均する。中心に近いほど重くする。
//   読む場所を 1 点ごとに少し回すと、強くぼかしても輪のような跡が出にくい。

// @param radius "ぼかし" 0.0 80.0 20.0

// 0〜1 の、でたらめな数。同じ数を渡すと、必ず同じ数が返る
float random(float a, float b) {
    uint2 v = uint2(int2(floor(float2(a, b))));
    v = v * 1664525u + 1013904223u;
    v.x += v.y * 1664525u;
    v.y += v.x * 1664525u;
    v ^= v >> 16u;
    v.x += v.y * 1664525u;
    v.x ^= v.x >> 16u;
    return float(v.x >> 8u) / 16777216.0;
}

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
    if (radius <= 0.0) { return in.source(uv); }

    const int samples = 96;
    float2 pixel = uv * in.size;
    float turn = random(pixel.x, pixel.y) * 0.8;
    float4 sum = float4(0.0);
    float total = 0.0;
    for (int i = 0; i < samples; i++) {
        float r = sqrt((float(i) + 0.5) / float(samples));
        float angle = float(i) * 2.3999632 + turn;
        float weight = exp(-2.0 * r * r);
        sum += read(uv + float2(cos(angle), sin(angle)) * r * radius / in.size, in) * weight;
        total += weight;
    }
    return straight(sum / total);
}
