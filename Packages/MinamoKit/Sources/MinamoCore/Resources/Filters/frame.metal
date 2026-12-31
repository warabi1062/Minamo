// @name "外枠"
// @about "角の丸い枠を付け、透けているところを背景の色で埋める"
// @category "基本"
//
// 絵の端に沿って枠を付ける。枠の外は透明になり、枠の中の透けているところには背景の色が付く。
//
// ■ ワイプを作る
//   アバターのソースにかけ、プレビューで Option を押しながら辺をドラッグして顔のまわりだけを残す。
//   枠は残した形に付くので、あとは縮めて画面の隅に置く。
//
// ■ しくみ
//   四角の中心からの距離で、枠の外・枠・枠の中を分ける。枠は絵の内側に描くので、置いた大きさは変わらない。

// @param width     "枠の太さ"   0.0 100.0 20.0
// @param round     "角の丸み"   0.0 1.0   0.2
// @param red       "枠の赤"     0.0 1.0   1.0
// @param green     "枠の緑"     0.0 1.0   1.0
// @param blue      "枠の青"     0.0 1.0   1.0
// @param backRed   "背景の赤"   0.0 1.0   0.55
// @param backGreen "背景の緑"   0.0 1.0   0.75
// @param backBlue  "背景の青"   0.0 1.0   0.95
// @param opacity   "背景の濃さ" 0.0 1.0   1.0

float4 filter(float2 uv, Input in) {
    // 枠の外側の線までの距離。中では負の数になる
    float2 extent = in.size * 0.5;
    float corner = min(extent.x, extent.y) * round;
    float2 q = abs(uv * in.size - extent) - extent + corner;
    float edge = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - corner;

    // 透けているところほど、背景の色を多く混ぜる
    float4 c = in.source(uv);
    float back = opacity * (1.0 - c.a);
    float alpha = c.a + back;
    float3 rgb = (c.rgb * c.a + float3(backRed, backGreen, backBlue) * back) / max(alpha, 0.0001);

    // 境目の 1 ピクセルをなめらかにして、ぎざぎざを防ぐ
    float line = saturate(edge + width + 0.5) * saturate(width);
    float covered = line + alpha * (1.0 - line);
    rgb = (float3(red, green, blue) * line + rgb * alpha * (1.0 - line)) / max(covered, 0.0001);
    return float4(rgb, covered * saturate(0.5 - edge));
}
