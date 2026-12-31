// @name "万華鏡"
// @about "鏡で囲んだように、放射状の模様にする"
// @category "動きと変形"
//
// How it works:
//   Divides the angle around the center into sectors, and shows the same part in each. Flipping every other one makes the seams meet.

// @param strength "強さ"       0.0  1.0  1.0
// @param count    "分ける数"   2.0  16.0 6.0
// @param zoom     "拡大"       0.3  3.0  1.0
// @param x        "映す場所 横" 0.0 1.0  0.5
// @param y        "映す場所 縦" 0.0 1.0  0.5
// @param speed    "回る速さ"   -1.0 1.0  0.1

// Premultiply so that colors of transparent areas don't bleed in. Outside the image, use the color at its edge
float4 read(float2 uv, Input in) {
    float4 c = in.source(clamp(uv, 0.5 / in.size, 1.0 - 0.5 / in.size));
    return float4(c.rgb * c.a, c.a);
}

// Undo the premultiplication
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
    // Besides rotating the pattern, slowly move the part being shown
    angle += turn * 0.5;
    float2 position = float2(x, y) + float2(cos(angle), sin(angle)) * length(d) / zoom / in.size;
    // At the edge, fold back like a mirror
    position = abs(fract(position * 0.5 + 0.5) * 2.0 - 1.0);

    float4 now = float4(c.rgb * c.a, c.a);
    return straight(mix(now, read(position, in), strength));
}
