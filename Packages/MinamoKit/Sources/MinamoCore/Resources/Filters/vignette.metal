// @name "ビネット"
// @about "四隅を暗くして、中央を目立たせる"
// @category "光"
//
// 四隅を暗くして、中央に目を向けさせる。「最終出力」の直前に挟むのがおすすめ。
//
// ■ 計算を分ける
//   長くなったら、このファイルの中に関数を足してよい。@param の名前は、足した関数でも使える。

// @param strength "強さ"       0.0 1.0 0.5
// @param radius   "明るい範囲" 0.0 1.0 0.5
// @param softness "ぼかし"     0.05 1.0 0.6

// 中央を 0、四隅を 1 とした距離
float distanceFromCenter(float2 uv) {
    return length(uv - 0.5) / length(float2(0.5));
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    // smoothstep(a, b, x) は、x が a から b へ進む間に 0 から 1 へなめらかに変わる
    float shade = smoothstep(radius, radius + softness, distanceFromCenter(uv));
    c.rgb *= 1.0 - shade * strength;
    return c;
}
