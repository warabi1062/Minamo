// @name "グリッチ"
// @about "映像が壊れたように乱れる"
// @category "動きと変形"
//
// 映像が壊れたように乱す。スイッチに「オン・オフの周期」をつなぐと、ときどき乱れる。
//
// ■ でたらめな数
//   random は、同じ数を渡すと必ず同じ「でたらめな数」を返す。時間をコマに区切って渡すと、
//   コマが変わるたびに、違う乱れ方になる。
// ■ 強さ 0
//   先に元の色をそのまま返すと、ふだんは何も起きないフィルターになる。

// @param strength "強さ"         0.0 1.0  0.5
// @param colors   "色ずれ"       0.0 1.0  0.5
// @param slices   "横ずれ"       0.0 1.0  0.5
// @param blocks   "ブロック崩れ" 0.0 1.0  0.4
// @param speed    "変化の速さ"   1.0 30.0 12.0

// 0〜1 の、でたらめな数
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

// 絵の外にはみ出したら、反対側から読む
float4 read(float2 uv, Input in) {
    return in.source(fract(uv));
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float frame = floor(in.time * speed);
    float2 position = uv;

    // 横ずれ: 高さの違う帯に分け、一部の帯だけを左右にずらす
    float band = floor(uv.y * mix(8.0, 40.0, random(frame, 1.0)));
    if (random(band, frame + 100.0) < strength * 0.5) {
        position.x += (random(band, frame + 200.0) - 0.5) * slices * strength * 0.4;
    }

    // ブロック崩れ: 四角に分け、一部を別の場所の絵に差し替える
    float2 cell = floor(uv * float2(16.0, 12.0));
    float id = cell.x + cell.y * 64.0;
    if (random(id, frame + 300.0) < blocks * strength * 0.25) {
        position += (float2(random(id, frame + 400.0), random(id, frame + 500.0)) - 0.5) * 0.3 * strength;
    }

    // 色ずれ: 赤と青を、左右の別の場所から読む
    float shift = (0.3 + 0.7 * random(frame, 600.0)) * colors * strength * 0.03;
    float4 center = read(position, in);
    float4 left = read(position - float2(shift, 0.0), in);
    float4 right = read(position + float2(shift, 0.0), in);

    // 透明なところの色が混ざらないように、不透明度を掛けてから合わせ、最後に割って戻す
    float a = max(center.a, max(left.a, right.a));
    if (a <= 0.0) { return float4(0.0); }
    return float4(float3(left.r * left.a, center.g * center.a, right.b * right.a) / a, a);
}
