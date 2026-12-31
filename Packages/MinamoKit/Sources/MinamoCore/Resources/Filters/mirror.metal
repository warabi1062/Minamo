// @name "ミラー"
// @about "鏡を立てたように、片側をもう片側に映す"
// @category "動きと変形"
//
// With `angle` at 0 left and right are symmetric, and at 90 top and bottom are. Raising `both` folds it into four.

// @param strength "強さ"       0.0    1.0   1.0
// @param angle    "鏡の向き"   -180.0 180.0 0.0
// @param offset   "鏡の位置"   -0.5   0.5   0.0
// @param both     "両方向"     0.0    1.0   0.0
// @sample offset 0.12

// Premultiply so that colors of transparent areas don't bleed in
float4 read(float2 uv, Input in) {
    float4 c = in.source(uv);
    return float4(c.rgb * c.a, c.a);
}

// Undo the premultiplication
float4 straight(float4 c) {
    return c.a > 0.0 ? float4(c.rgb / c.a, c.a) : float4(0.0);
}

// Where there isn't enough image to reflect, fold back again at its edge
float4 look(float2 p, Input in) {
    float2 position = p / in.size + 0.5;
    return read(1.0 - abs(1.0 - fract(position * 0.5) * 2.0), in);
}

// Fold points beyond the mirror back to this side
float2 fold(float2 p, float turn, float edge) {
    float2 direction = float2(cos(turn), sin(turn));
    return p - 2.0 * max(dot(p, direction) - edge, 0.0) * direction;
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float turn = angle * M_PI_F / 180.0;
    float2 p = (uv - 0.5) * in.size;
    float2 reach = abs(float2(cos(turn), sin(turn))) * in.size;
    float2 folded = fold(p, turn, offset * (reach.x + reach.y));
    float4 result = look(folded, in);
    if (both > 0.0) { result = mix(result, look(fold(folded, turn + M_PI_F / 2.0, 0.0), in), both); }

    return straight(mix(float4(c.rgb * c.a, c.a), result, strength));
}
