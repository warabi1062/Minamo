// @name "フィードバック"
// @about "自分の絵が奥へ吸い込まれるように、何重にも重なる"
// @category "動きと変形"
//
// The image repeats over itself, as if it were being pulled into the distance.
//
// How it works:
//   Shrinks the previous output a little and layers it with the current image. It shrinks again the next time, so it seems to go on into the distance.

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

    // Reading a slightly larger area around the center makes it look smaller
    float2 position = (uv - 0.5) * in.size * (1.0 + speed * 0.2);
    float angle = turn * 0.08;
    position = float2(position.x * cos(angle) - position.y * sin(angle), position.x * sin(angle) + position.y * cos(angle));
    float4 before = in.previous(position / in.size + 0.5);
    before.rgb = rotateHue(before.rgb, color * 0.3);

    // Premultiply before compositing so that colors of transparent areas don't bleed in
    float4 now = float4(c.rgb * c.a, c.a);
    float keep = (1.0 - (1.0 - strength) * (1.0 - strength)) * 0.97;
    float amount = keep * (1.0 - clarity * c.a);
    float4 result = float4(before.rgb * before.a, before.a) * amount;
    result += now * (1.0 - result.a);
    return result.a > 0.0 ? float4(result.rgb / result.a, result.a) : float4(0.0);
}
