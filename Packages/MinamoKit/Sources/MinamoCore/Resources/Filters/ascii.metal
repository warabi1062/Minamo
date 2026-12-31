// @name "文字アート"
// @about "映像を、記号の並びで描く"
// @category "色と質感"
//
// Divides the image into cells, and puts denser symbols in brighter ones.
//
// Symbols:
//   Each symbol is 5×5 dots, packed into one number as 25 binary digits. One digit is one dot, starting from the top left.

// @param strength   "強さ"         0.0 1.0  1.0
// @param size       "文字の大きさ" 6.0 40.0 18.0
// @param color      "色を残す"     0.0 1.0  1.0
// @param background "背景の明るさ" 0.0 1.0  0.15
// @sample size 11

float brightness(float3 rgb) {
    return dot(rgb, float3(0.299, 0.587, 0.114));
}

// Premultiply so that colors of transparent areas don't bleed in
float4 read(float2 uv, Input in) {
    float4 c = in.source(uv);
    return float4(c.rgb * c.a, c.a);
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float2 position = uv * in.size / size;
    float2 cell = floor(position);
    float4 sum = float4(0.0);
    for (int y = 0; y < 3; y++) {
        for (int x = 0; x < 3; x++) { sum += read((cell + (float2(float(x), float(y)) + 0.5) / 3.0) * size / in.size, in); }
    }
    sum /= 9.0;
    float3 base = sum.a > 0.0 ? sum.rgb / sum.a : c.rgb;

    // Gets denser in the order . : - + = o % 8 @
    const uint marks[9] = { 131072u, 131200u, 14336u, 145536u, 1016800u, 15254976u, 27070835u, 15252014u, 7264174u };
    float light = saturate(brightness(base));
    uint mark = marks[min(int(light * 9.0), 8)];
    // Leave a gap of one dot between symbols
    int2 dot = int2(floor(fract(position) * 6.0));
    float ink = all(dot < 5) ? float((mark >> uint(dot.x + dot.y * 5)) & 1u) : 0.0;

    float3 letter = mix(float3(0.3, 1.0, 0.45), saturate(base * 1.25 + 0.1), color);
    float3 result = mix(base * background, letter, ink);
    return float4(mix(c.rgb, result, strength), mix(c.a, sum.a, strength));
}
