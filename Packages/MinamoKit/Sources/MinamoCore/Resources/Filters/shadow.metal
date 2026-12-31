// @name "影"
// @about "切り抜かれた絵の後ろに影を落とす"
// @category "基本"
//
// Casts a shadow behind a cutout. To give several sources one shadow around their combined outline,
// apply it after combining them with a merge node.
//
// Blur:
//   A blur is the average of many nearby colors. Here only the opacity is averaged.
//   Scattering the points in a spiral looks smooth even with few of them.

// Drawing behind:
//   With @behind, return only what goes behind. The app draws the original on top.
//   If overlaying the original is turned off on the node, only what is returned comes out, so other filters can be applied to the shadow alone.

// @behind
// @param offsetX "横のずれ" -60.0 60.0 12.0
// @param offsetY "縦のずれ" -60.0 60.0 12.0
// @param blur    "ぼかし"    0.0 40.0 14.0
// @param opacity "濃さ"      0.0 1.0  0.5
// @param red     "影の赤"    0.0 1.0  0.0
// @param green   "影の緑"    0.0 1.0  0.0
// @param blue    "影の青"    0.0 1.0  0.0
// Allow drawing outside by up to the maximum offset plus the maximum blur
// @padding 100

float4 filter(float2 uv, Input in) {
    const int samples = 48;
    float shadow = 0.0;
    for (int i = 0; i < samples; i++) {
        float radius = sqrt((float(i) + 0.5) / float(samples)) * blur;
        float angle = float(i) * 2.3999632;
        float2 offset = float2(offsetX, offsetY) + float2(cos(angle), sin(angle)) * radius;
        shadow += in.source(uv - offset / in.size).a;
    }
    return float4(red, green, blue, shadow / float(samples) * opacity);
}
