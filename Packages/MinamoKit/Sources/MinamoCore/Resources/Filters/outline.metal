// @name "縁取り"
// @about "切り抜かれた絵の外側に線を付ける"
// @category "基本"
//
// Adds a line around the outside of a cutout. Useful to make an avatar stand out from the background.
//
// Margin:
//   Filters can normally draw only within the size of the source. To draw outside it,
//   extend it with @padding pixels. The name of a @param instead of a number extends it by that value.
//   In the extended area uv is below 0 or above 1, and in.source(uv) returns transparent.

// Drawing behind:
//   With @behind, return only what goes behind. The app draws the original on top.
//   Fill the area behind the original too instead of drawing a ring, so that no hole shows when the line is output and moved on its own.

// @behind
// @param width "太さ"     0.0 40.0 8.0
// @param red   "線の赤"   0.0 1.0  1.0
// @param green "線の緑"   0.0 1.0  1.0
// @param blue  "線の青"   0.0 1.0  1.0
// @padding width

float4 filter(float2 uv, Input in) {
    if (width <= 0.0) { return float4(0.0); }

    // Look around in a circle, and use the highest opacity found for the line
    // in.size is the size of the source in pixels. Dividing by it converts pixels to uv
    const int rings = 4;
    const int directions = 24;
    float line = 0.0;
    for (int ring = 1; ring <= rings; ring++) {
        // Keep the circle slightly smaller than the line, to smooth the pixels at its edge
        float radius = max(width - 0.5, 0.0) * float(ring) / float(rings);
        for (int i = 0; i < directions; i++) {
            float angle = 6.2831853 * float(i) / float(directions);
            float2 offset = float2(cos(angle), sin(angle)) * radius;
            line = max(line, in.source(uv + offset / in.size).a);
        }
    }
    return float4(red, green, blue, line);
}
