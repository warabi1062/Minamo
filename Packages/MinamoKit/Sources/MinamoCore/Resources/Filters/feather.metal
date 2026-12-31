// @name "端をなじませる"
// @about "四角い絵の端を、だんだん透明にして背景に溶け込ませる"
// @category "基本"
//
// 上下左右の端を、だんだん透明にする。胸から下が切れているアバターは、「下」だけ使うと自然になじむ。

// @param top    "上" 0.0 400.0 0.0
// @param bottom "下" 0.0 400.0 150.0
// @param left   "左" 0.0 400.0 0.0
// @param right  "右" 0.0 400.0 0.0
// @sample top    90
// @sample bottom 90
// @sample left   90
// @sample right  90

// 端からの距離が width に届くまで、なめらかに濃くする
float fade(float pixels, float width) {
    return width > 0.0 ? smoothstep(0.0, width, pixels) : 1.0;
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    float2 low = uv * in.size, high = (1.0 - uv) * in.size;
    c.a *= fade(low.y, top) * fade(high.y, bottom) * fade(low.x, left) * fade(high.x, right);
    return c;
}
