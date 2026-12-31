// @name "クロマキー"
// @about "選んだ色を透明にする。緑の背景を抜くときに使う"
// @category "基本"
//
// Makes areas close to the chosen color transparent. The defaults suit a green cloth or a solid green background.
//
// How it works:
//   Compares only the tint, ignoring brightness, so green in shadow is removed too.
// Color spill:
//   In front of a green background, green reflects onto the edges. Colors close to the key are pulled toward gray to remove it.

// @param red    "抜く色の赤"     0.0 1.0 0.0
// @param green  "抜く色の緑"     0.0 1.0 1.0
// @param blue   "抜く色の青"     0.0 1.0 0.0
// @param range  "範囲"           0.0 1.0 0.35
// @param soft   "境目のぼかし"   0.0 0.5 0.1
// @param spill  "色移りを消す"   0.0 1.0 0.5
// @sample red   0.75
// @sample green 0.89
// @sample blue  0.95
// @sample range 0.05
// @sample soft  0.03
// @sample spill 0.0

// The tint without the brightness
float2 tint(float3 rgb) {
    float light = dot(rgb, float3(0.299, 0.587, 0.114));
    return float2(rgb.b - light, rgb.r - light) * float2(0.564, 0.713) * 2.0;
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    float2 key = tint(float3(red, green, blue));
    float2 here = tint(c.rgb);
    c.a *= smoothstep(range, range + soft + 0.001, distance(here, key));

    // Weaken tints in the same direction as the key color
    float strength = length(key);
    if (strength > 0.01) {
        float amount = saturate(dot(here, key) / (strength * strength)) * spill;
        c.rgb = mix(c.rgb, float3(dot(c.rgb, float3(0.299, 0.587, 0.114))), amount);
    }
    return c;
}
