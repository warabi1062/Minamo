// @name "ディゾルブ"
// @about "縁が燃えるように、まだらに消えていく"
// @category "動きと変形"
//
// 「進み具合」を 0 から 1 へ動かすと、まだらに消える。「値」や「数値の周期」をつないで動かせる。
//
// ■ しくみ
//   雲のような模様を重ね、進み具合より値が低いところから消す。消える境目の近くだけを光らせる。

// @param progress "進み具合"   0.0 1.0   0.4
// @param size     "まだらの大きさ" 10.0 300.0 90.0
// @param edge     "縁の太さ"   0.0 1.0   0.6
// @param red      "縁の赤"     0.0 1.0   1.0
// @param green    "縁の緑"     0.0 1.0   0.45
// @param blue     "縁の青"     0.0 1.0   0.1
// @sample progress 0.5
// @sample size     60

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

// でたらめな数の間をなめらかにつないだ、雲のような模様
float noise(float2 p) {
    float2 cell = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float top = mix(random(cell.x, cell.y), random(cell.x + 1.0, cell.y), f.x);
    float bottom = mix(random(cell.x, cell.y + 1.0), random(cell.x + 1.0, cell.y + 1.0), f.x);
    return mix(top, bottom, f.y);
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (progress <= 0.0) { return c; }

    float2 p = uv * in.size / size;
    float pattern = noise(p) * 0.55 + noise(p * 2.3 + 17.0) * 0.28 + noise(p * 5.1 + 31.0) * 0.17;
    // 雲の値は真ん中に集まるので、広げてから使うと、進み具合どおりに消える
    pattern = smoothstep(0.2, 0.8, pattern);

    float width = edge * 0.15;
    float left = pattern - progress * (1.0 + width) + width;
    if (left <= 0.0 || progress >= 1.0) { return float4(0.0); }
    if (left < width) {
        float heat = 1.0 - left / width;
        // 始めたばかりのころは、縁も細くする
        heat *= saturate(progress * 10.0);
        c.rgb = mix(c.rgb, mix(float3(red, green, blue), float3(1.0, 1.0, 0.8), heat * heat), saturate(heat * 2.0));
    }
    return c;
}
