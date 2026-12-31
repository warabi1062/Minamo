// @name "2色刷り"
// @about "暗いところと明るいところを、選んだ2色に置き換える"
// @category "色と質感"
//
// Takes only the brightness, and maps it to a gradient from the dark color to the light one.

// @param strength   "強さ"         0.0 1.0 1.0
// @param contrast   "メリハリ"     0.0 1.0 0.4
// @param darkRed    "暗い色の赤"   0.0 1.0 0.15
// @param darkGreen  "暗い色の緑"   0.0 1.0 0.05
// @param darkBlue   "暗い色の青"   0.0 1.0 0.45
// @param lightRed   "明るい色の赤" 0.0 1.0 1.0
// @param lightGreen "明るい色の緑" 0.0 1.0 0.75
// @param lightBlue  "明るい色の青" 0.0 1.0 0.55

float brightness(float3 rgb) {
    return dot(rgb, float3(0.299, 0.587, 0.114));
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float light = brightness(c.rgb);
    light = mix(light, smoothstep(0.15, 0.85, light), contrast);
    float3 color = mix(float3(darkRed, darkGreen, darkBlue), float3(lightRed, lightGreen, lightBlue), light);
    c.rgb = mix(c.rgb, color, strength);
    return c;
}
