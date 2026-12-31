// @name "光の粒"
// @about "ぼけた丸い光が漂う。雪や花びらのようにもできる"
// @category "背景"
//
// 切り抜かれた絵にかけると、絵の後ろに広がる。「元の絵も重ねる」をオフにすると、模様だけが出る。
//
// ■ 雪・花びら
//   雪: 「上下の動き」を 0.5、「ぼけ」を 0.8、大きさを小さめに、色を白にする。
//   桜: 「上下の動き」を 0.4、「細長さ」を 0.6、「ぼけ」を 0.2、色を薄い桃色にする。
// ■ しくみ
//   画面をマス目に分け、1 マスに 1 粒ずつ置く。大きさと速さの違う 3 枚を重ねると、奥行きが出る。

// @behind
// @param opacity "濃さ"       0.0  1.0 0.8
// @param size    "大きさ"     0.1  1.0 0.5
// @param amount  "多さ"       0.0  1.0 0.6
// @param fall    "上下の動き" -1.0 1.0 -0.15
// @param soft    "ぼけ"       0.0  1.0 0.35
// @param slim    "細長さ"     0.0  0.8 0.0
// @param red     "色の赤"     0.0  1.0 1.0
// @param green   "色の緑"     0.0  1.0 0.75
// @param blue    "色の青"     0.0  1.0 0.45
// @sample opacity 1.0
// @sample amount  0.9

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

float4 filter(float2 uv, Input in) {
    float light = 0.0;
    for (int layer = 0; layer < 3; layer++) {
        float n = float(layer), scale = 3.0 + n * 2.5;
        float2 p = uv * in.size / in.size.y * scale;
        p.y -= in.time * fall * (3.0 - n * 0.6);
        p.x += sin(in.time * 0.4 + n * 2.0) * 0.3;
        float2 cell = floor(p);
        // 粒はとなりのマスへはみ出すので、まわりも調べる
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                float2 at = cell + float2(float(dx), float(dy));
                float id = at.x * 131.0 + n * 7919.0;
                if (random(id, at.y) > amount) { continue; }
                float2 center = at + float2(random(id + 1.0, at.y), random(id + 2.0, at.y));
                center += float2(sin(in.time * 0.8 + random(id + 3.0, at.y) * 6.3), 0.0) * 0.2;
                float2 d = p - center;
                float turn = random(id + 4.0, at.y) * 6.3 + in.time * (random(id + 5.0, at.y) - 0.5) * 2.0;
                d = float2(d.x * cos(turn) - d.y * sin(turn), d.x * sin(turn) + d.y * cos(turn));
                d.x /= 1.0 - slim;

                float radius = size * (0.35 + 0.65 * random(id + 6.0, at.y)) * 0.8;
                float edge = max(radius * soft, 2.0 * scale / in.size.y);
                float disc = 1.0 - smoothstep(radius - edge, radius, length(d));
                float glimmer = 0.65 + 0.35 * sin(in.time * (0.5 + random(id + 7.0, at.y)) + id);
                light = 1.0 - (1.0 - light) * (1.0 - disc * glimmer * (0.3 + 0.2 * n));
            }
        }
    }
    return float4(red, green, blue, saturate(light) * opacity);
}
