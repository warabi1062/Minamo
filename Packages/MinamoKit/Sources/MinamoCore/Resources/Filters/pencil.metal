// @name "鉛筆画"
// @about "輪郭と斜めの線だけの、手描き風の絵にする"
// @category "色と質感"
//
// ■ しくみ
//   明るさの差が大きいところに輪郭を引き、暗いところには斜めの線を重ねる。暗いほど、線の向きを増やす。
// ■ 手描きらしさ
//   読む場所を少しゆがめて、線を揺らす。1 秒に数回だけ描き直すと、手描きのアニメのように動く。

// @param strength "強さ"         0.0 1.0 1.0
// @param outline  "輪郭の濃さ"   0.0 1.0 0.8
// @param hatch    "斜線の濃さ"   0.0 1.0 0.5
// @param size     "線の間隔"     3.0 20.0 7.0
// @param color    "色を残す"     0.0 1.0 0.0
// @param wobble   "線の揺れ"     0.0 1.0 0.4
// @sample size 5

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

float brightness(float3 rgb) {
    return dot(rgb, float3(0.299, 0.587, 0.114));
}

// 透明なところは、白い紙とみなす
float paper(float2 uv, Input in) {
    float4 c = in.source(clamp(uv, 0.5 / in.size, 1.0 - 0.5 / in.size));
    return mix(1.0, brightness(c.rgb), c.a);
}

float stroke(float2 pixel, float angle) {
    float across = pixel.x * cos(angle) + pixel.y * sin(angle);
    float along = pixel.y * cos(angle) - pixel.x * sin(angle);
    float line = abs(fract(across / size + noise(float2(along * 0.02, across * 0.05)) * 0.3) - 0.5) * 2.0;
    return smoothstep(0.45, 0.8, line) * (0.6 + 0.4 * noise(float2(along * 0.15, across * 0.4)));
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float redraw = floor(in.time * 5.0) * 13.0;
    float2 pixel = uv * in.size;
    float2 shift = float2(noise(pixel * 0.03 + redraw), noise(pixel * 0.03 + redraw + 40.0)) - 0.5;
    pixel += shift * wobble * 8.0;
    float2 position = pixel / in.size, step = 1.5 / in.size;

    float x = paper(position + float2(step.x, 0.0), in) - paper(position - float2(step.x, 0.0), in);
    float y = paper(position + float2(0.0, step.y), in) - paper(position - float2(0.0, step.y), in);
    float line = smoothstep(0.04, 0.3, length(float2(x, y))) * outline;

    float dark = 1.0 - paper(position, in);
    line += stroke(pixel, 0.7) * smoothstep(0.15, 0.5, dark) * hatch;
    line += stroke(pixel, 2.2) * smoothstep(0.45, 0.8, dark) * hatch;
    line = saturate(line);

    float3 sheet = mix(float3(0.97, 0.96, 0.93), mix(float3(1.0), c.rgb, 0.6), color);
    float3 lead = mix(float3(0.18, 0.18, 0.2), c.rgb * 0.35, color);
    c.rgb = mix(c.rgb, mix(sheet, lead, line), strength);
    return c;
}
