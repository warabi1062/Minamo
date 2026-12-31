// @name "ズームブラー"
// @about "中心から放射状に流れて、迫ってくるように見せる"
// @category "動きと変形"
//
// ■ しくみ
//   中心へ向かう道の上の色を平均する。中心から遠いほど道が長いので、外側ほど大きく流れる。

// @param strength "強さ"       0.0 1.0 0.4
// @param x        "中心 横"    0.0 1.0 0.5
// @param y        "中心 縦"    0.0 1.0 0.5
// @param colors   "色ずれ"     0.0 1.0 0.3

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
    if (strength <= 0.0) { return in.source(uv); }

    const int samples = 40;
    float2 path = (float2(x, y) - uv) * strength * 0.5;
    float2 pixel = uv * in.size;
    float start = random(pixel.x, pixel.y);
    float4 sum = float4(0.0);
    float4 total = float4(0.0);
    for (int i = 0; i < samples; i++) {
        float t = (float(i) + start) / float(samples);
        // 赤は手前、青は奥を重くすると、流れに虹がかかる
        float3 tint = mix(float3(1.0), float3(2.0 * (1.0 - t), 1.0, 2.0 * t), colors);
        float4 weight = float4(tint, 1.0) * (1.0 - t * 0.6);
        sum += read(uv + path * t, in) * weight;
        total += weight;
    }
    float4 c = straight(sum / total);
    return float4(saturate(c.rgb), c.a);
}
