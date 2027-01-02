// @name "光の軌跡"
// @about "明るいものが動いた跡だけが、光の線になって残る"
// @category "光"
//
// How it works:
//   While a shutter stays open, light adds up on the film. Dark things that move leave nothing, and bright ones draw
//   lines. Keeping the brighter of the previous output and the current image does the same.
//   The scene is darkened, as at dusk. Small things that are brighter than what is around them keep their light.

// @previous
// @param dark   "暗さ"         0.0 1.0  0.85
// @param length "残る長さ"     0.0 1.0  0.75
// @param glow   "光の強さ"     0.0 2.0  1.0
// @param size   "光とみなす大きさ" 4.0 80.0 22.0

float brightness(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    float around = 0.0;
    for (int i = 0; i < 16; i++) {
        float turn = float(i) * 2.4, far = sqrt((float(i) + 0.5) / 16.0) * size;
        float4 s = in.source(clamp(uv + float2(cos(turn), sin(turn)) * far / in.size, 0.001, 0.999));
        around += brightness(s.rgb) * s.a / 16.0;
    }
    float stands = smoothstep(0.28, 0.5, brightness(c.rgb) - around);
    float vivid = max(c.r, max(c.g, c.b)) - min(c.r, min(c.g, c.b));
    float3 lamp = (c.rgb * (1.0 + 0.5 * vivid) + 0.15) * stands * glow;
    float3 now = max(c.rgb * (1.0 - dark * 0.8), lamp);

    // Light creeps sideways in the film, which also joins the dots that single frames leave
    float4 before = in.previous(uv);
    for (int i = 0; i < 4; i++) {
        float2 way = i == 0 ? float2(1.2, 0.0) : i == 1 ? float2(-1.2, 0.0) : i == 2 ? float2(0.0, 1.2) : float2(0.0, -1.2);
        before.rgb = max(before.rgb, in.previous(uv + way / in.size).rgb * 0.93);
    }
    // Fades in proportion, and a little more at the end so that nothing stays forever
    float3 kept = max(before.rgb * mix(0.8, 0.985, length) - 0.002, 0.0) * step(0.5, before.a);
    return float4(saturate(max(now, kept)), c.a);
}
