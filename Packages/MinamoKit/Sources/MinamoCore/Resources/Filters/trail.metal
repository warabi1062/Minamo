// @name "残像"
// @about "動いた跡が、薄くなりながら残る"
// @category "動きと変形"
//
// 動いた跡が、少しずつ薄くなりながら残る。
//
// ■ 前の絵を使う
//   「@previous」と書くと、1 つ前に自分が出した絵を in.previous(uv) で読める。
//   今の絵に混ぜて返すと、それが次にまた混ざるので、跡がだんだん薄くなっていく。

// @previous
// @param strength "強さ"             0.0 1.0 0.8
// @param clarity  "今の絵をはっきり" 0.0 1.0 0.3

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    // 透明なところの色が混ざらないように、不透明度を掛けてから混ぜ、最後に割って戻す
    float4 now = float4(c.rgb * c.a, c.a);
    float4 before = in.previous(uv);
    before.rgb *= before.a;
    // 前の絵を残す割合。1 に近いほど長く残る。強さ 1 でも、いつかは消えるようにする
    float keep = (1.0 - (1.0 - strength) * (1.0 - strength)) * 0.97;
    float4 mixed = mix(now, before, keep);
    mixed = mix(mixed, now, clarity * c.a);
    return mixed.a > 0.0 ? float4(mixed.rgb / mixed.a, mixed.a) : float4(0.0);
}
