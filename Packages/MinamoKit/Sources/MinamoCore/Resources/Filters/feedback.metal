// @name "フィードバック"
// @about "自分の絵が奥へ吸い込まれるように、何重にも重なる"
// @category "動きと変形"
//
// 自分の絵が奥へ吸い込まれるように、何重にも重なっていく。
//
// ■ しくみ
//   1 つ前に出した絵を少し縮めて、今の絵に重ねる。その絵が次にまた縮むので、奥へ続いて見える。

// @previous
// @param strength "強さ"             0.0  1.0 0.8
// @param speed    "奥へ進む速さ"     -1.0 1.0 0.5
// @param turn     "回転"             -1.0 1.0 0.0
// @param color    "色の変化"         0.0  1.0 0.0
// @param clarity  "今の絵をはっきり" 0.0  1.0 0.3

float3 rotateHue(float3 rgb, float angle) {
    float3 axis = float3(0.57735);
    return saturate(rgb * cos(angle) + cross(axis, rgb) * sin(angle) + axis * dot(axis, rgb) * (1.0 - cos(angle)));
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    // 中央を基準に、少し大きい範囲を読むと、縮んで見える
    float2 position = (uv - 0.5) * in.size * (1.0 + speed * 0.2);
    float angle = turn * 0.08;
    position = float2(position.x * cos(angle) - position.y * sin(angle), position.x * sin(angle) + position.y * cos(angle));
    float4 before = in.previous(position / in.size + 0.5);
    before.rgb = rotateHue(before.rgb, color * 0.3);

    // 透明なところの色が混ざらないように、不透明度を掛けてから重ねる
    float4 now = float4(c.rgb * c.a, c.a);
    float keep = (1.0 - (1.0 - strength) * (1.0 - strength)) * 0.97;
    float amount = keep * (1.0 - clarity * c.a);
    float4 result = float4(before.rgb * before.a, before.a) * amount;
    result += now * (1.0 - result.a);
    return result.a > 0.0 ? float4(result.rgb / result.a, result.a) : float4(0.0);
}
