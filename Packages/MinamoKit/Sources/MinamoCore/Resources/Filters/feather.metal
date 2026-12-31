// @name "端をなじませる"
// @about "四角い絵の端を、だんだん透明にして背景に溶け込ませる"
// @category "基本"
//
// Makes the edges gradually transparent. For an avatar cut off below the chest, `bottom` alone blends it in naturally.

// @param top    "上" 0.0 400.0 0.0
// @param bottom "下" 0.0 400.0 150.0
// @param left   "左" 0.0 400.0 0.0
// @param right  "右" 0.0 400.0 0.0
// @sample top    90
// @sample bottom 90
// @sample left   90
// @sample right  90

// Gets smoothly more opaque until the distance from the edge reaches width
float fade(float pixels, float width) {
    return width > 0.0 ? smoothstep(0.0, width, pixels) : 1.0;
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    float2 low = uv * in.size, high = (1.0 - uv) * in.size;
    c.a *= fade(low.y, top) * fade(high.y, bottom) * fade(low.x, left) * fade(high.x, right);
    return c;
}
