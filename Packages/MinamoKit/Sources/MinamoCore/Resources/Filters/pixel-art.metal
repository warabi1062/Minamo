// @name "ドット絵"
// @about "マス目を粗くして色の数を減らし、昔のゲームのようにする"
// @category "色と質感"
//
// ■ しくみ
//   マス目ごとの平均の色を、決まった段数に丸める。
// ■ 市松模様
//   丸める前に、マスごとに決まった順で少し明るく、暗くしておくと、少ない色でも中間の色に見える。

// @param strength "強さ"     0.0 1.0  1.0
// @param size     "マスの大きさ" 2.0 40.0 8.0
// @param levels   "色の段数" 2.0 12.0 6.0
// @param dither   "市松模様" 0.0 1.0  0.4
// @sample size 5

// 透明なところの色が混ざらないように、不透明度を掛けて読む
float4 read(float2 uv, Input in) {
    float4 c = in.source(uv);
    return float4(c.rgb * c.a, c.a);
}

// 0〜1 の、4×4 で繰り返す順番
float order(float2 cell) {
    uint2 p = uint2(int2(cell)) & 3u;
    uint2 high = p >> 1u, low = p & 1u;
    uint value = 4u * ((low.x ^ low.y) * 2u + low.y) + ((high.x ^ high.y) * 2u + high.y);
    return (float(value) + 0.5) / 16.0;
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float2 cell = floor(uv * in.size / size);
    float4 sum = float4(0.0);
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            sum += read((cell + (float2(float(x), float(y)) + 0.5) / 4.0) * size / in.size, in);
        }
    }
    sum /= 16.0;
    if (sum.a <= 0.0) { return c * float4(1.0, 1.0, 1.0, 1.0 - strength); }

    float count = floor(levels) - 1.0;
    float3 color = floor(sum.rgb / sum.a * count + mix(0.5, order(cell), dither)) / count;
    // ドット絵らしく、輪郭もマス目でぱっきり切る
    float a = step(0.5, sum.a);
    return float4(mix(c.rgb, saturate(color), strength), mix(c.a, a, strength));
}
