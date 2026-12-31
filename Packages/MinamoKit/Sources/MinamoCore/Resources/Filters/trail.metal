// @name "残像"
// @about "動いた跡が、薄くなりながら残る"
// @category "動きと変形"
//
// Leaves a trail of movement that gradually fades.
//
// Using the previous image:
//   With @previous, in.previous(uv) reads what this filter output one frame ago.
//   Mixing it into the current image means it is mixed again next time, so the trail gradually fades.

// @previous
// @param strength "強さ"             0.0 1.0 0.8
// @param clarity  "今の絵をはっきり" 0.0 1.0 0.3

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    // Premultiply before mixing so that colors of transparent areas don't bleed in, and undo it at the end
    float4 now = float4(c.rgb * c.a, c.a);
    float4 before = in.previous(uv);
    before.rgb *= before.a;
    // How much of the previous image remains. The closer to 1, the longer it stays. Make sure it fades eventually even at strength 1
    float keep = (1.0 - (1.0 - strength) * (1.0 - strength)) * 0.97;
    float4 mixed = mix(now, before, keep);
    mixed = mix(mixed, now, clarity * c.a);
    return mixed.a > 0.0 ? float4(mixed.rgb / mixed.a, mixed.a) : float4(0.0);
}
