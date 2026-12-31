// @name "渦"
// @about "中心に向かって、ぐるりとねじれる"
// @category "動きと変形"
//
// Rotates more toward the center. Raising `speed` makes it twist back and forth.

// @param strength "強さ"         0.0    1.0   1.0
// @param angle    "ねじる角度"   -720.0 720.0 180.0
// @param radius   "広さ"         0.1    1.5   0.5
// @param x        "中心 横"      0.0    1.0   0.5
// @param y        "中心 縦"      0.0    1.0   0.5
// @param speed    "揺れる速さ"   0.0    2.0   0.0

float4 filter(float2 uv, Input in) {
    if (strength <= 0.0) { return in.source(uv); }

    float2 d = (uv - float2(x, y)) * in.size;
    float near = saturate(1.0 - length(d) / (radius * min(in.size.x, in.size.y)));
    float swing = speed > 0.0 ? sin(in.time * speed * M_PI_F) : 1.0;
    float turn = near * near * angle * M_PI_F / 180.0 * strength * swing;
    d = float2(d.x * cos(turn) - d.y * sin(turn), d.x * sin(turn) + d.y * cos(turn));
    return in.source(d / in.size + float2(x, y));
}
