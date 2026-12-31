// @name "発光"
// @about "切り抜かれた絵の外側が、ふわっと光る"
// @category "光"
//
// 影と同じしくみで、ずらさずに明るい色を敷く。「絵の色を使う」を上げると、近くの絵の色で光る。

// @behind
// @param opacity "強さ"         0.0 1.0  0.8
// @param radius  "広がり"       2.0 120.0 50.0
// @param red     "光の赤"       0.0 1.0  0.5
// @param green   "光の緑"       0.0 1.0  0.8
// @param blue    "光の青"       0.0 1.0  1.0
// @param tint    "絵の色を使う" 0.0 1.0  0.0
// @param breath  "ゆっくり明滅" 0.0 1.0  0.0
// @padding radius
// @sample red   1.0
// @sample green 1.0
// @sample blue  0.6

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

// 透明なところの色が混ざらないように、不透明度を掛けて読む
float4 read(float2 uv, Input in) {
    float4 c = in.source(uv);
    return float4(c.rgb * c.a, c.a);
}

float4 filter(float2 uv, Input in) {
    const int samples = 48;
    float2 pixel = uv * in.size;
    float turn = random(pixel.x, pixel.y) * 0.8;
    float4 sum = float4(0.0);
    float total = 0.0;
    for (int i = 0; i < samples; i++) {
        float r = (float(i) + 0.5) / float(samples);
        float angle = float(i) * 2.3999632 + turn;
        float weight = 1.0 - r * r;
        sum += read(uv + float2(cos(angle), sin(angle)) * r * radius / in.size, in) * weight;
        total += weight;
    }
    sum /= total;
    float3 color = float3(red, green, blue);
    if (sum.a > 0.0) {
        // 絵の色は、いちばん明るい成分が 1 になるまで持ち上げて、光らしくする
        float3 near = sum.rgb / sum.a;
        color = mix(color, near / max(max(near.r, max(near.g, near.b)), 0.2), tint);
    }
    float pulse = 1.0 - breath * (0.5 + 0.5 * sin(in.time * 2.0)) * 0.7;
    return float4(color, saturate(sum.a * 1.8) * opacity * pulse);
}
