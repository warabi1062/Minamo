// @name "縁取り"
// @about "切り抜かれた絵の外側に線を付ける"
//
// 透過された絵の外側に線を付ける。アバターを背景から浮き立たせたいときに。
//
// ■ 余白
//   フィルターは、ふつうソースの大きさの中にしか描けない。外側にも描きたいときは
//   「@padding ピクセル数」で広げる。数の代わりに @param の名前を書くと、その値と同じだけ広がる。
//   広げたところでは uv が 0 より小さく、または 1 より大きくなり、in.source(uv) は透明を返す。

// @param width "太さ"     0.0 40.0 8.0
// @param red   "線の赤"   0.0 1.0  1.0
// @param green "線の緑"   0.0 1.0  1.0
// @param blue  "線の青"   0.0 1.0  1.0
// @padding width

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (width <= 0.0) { return c; }

    // まわりを輪の形に調べ、いちばん濃い不透明度を線の濃さにする
    // in.size はソースの大きさ（ピクセル）。割ると、ピクセル数を uv の幅に直せる
    const int rings = 4;
    const int directions = 24;
    float line = 0.0;
    for (int ring = 1; ring <= rings; ring++) {
        // 端のピクセルをなめらかにするため、線の外周は少し内側に置く
        float radius = max(width - 0.5, 0.0) * float(ring) / float(rings);
        for (int i = 0; i < directions; i++) {
            float angle = 6.2831853 * float(i) / float(directions);
            float2 offset = float2(cos(angle), sin(angle)) * radius;
            line = max(line, in.source(uv + offset / in.size).a);
        }
    }

    // 線の上に元の絵を重ねる
    float a = c.a + line * (1.0 - c.a);
    if (a <= 0.0) { return float4(0.0); }
    float3 color = (c.rgb * c.a + float3(red, green, blue) * line * (1.0 - c.a)) / a;
    return float4(color, a);
}
