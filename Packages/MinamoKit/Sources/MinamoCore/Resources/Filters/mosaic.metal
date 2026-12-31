// @name "モザイク"
// @about "絵を粗い四角に置き換える"
// @category "色と質感"
//
// Replaces the image with coarse squares. The higher the strength, the larger they are.
//
// The average inside a square:
//   Reading only one point flickers when things move, so it averages 16 points inside the square.

// @param strength "強さ"             0.0 1.0   1.0
// @param size     "いちばん粗いとき" 4.0 200.0 40.0

float4 filter(float2 uv, Input in) {
    if (strength <= 0.0) { return in.source(uv); }

    float pixels = mix(1.0, size, strength);
    // Center the grid on the image
    float2 center = in.size * 0.5;
    float2 corner = floor((uv * in.size - center) / pixels) * pixels + center;

    // Premultiply before adding so that colors of transparent areas don't bleed in, and undo it at the end
    float4 sum = float4(0.0);
    for (int y = 0; y < 4; y++) {
        for (int x = 0; x < 4; x++) {
            // Squares at the edges stick out of the image, so keep the points inside
            float2 position = clamp(corner + (float2(x, y) + 0.5) / 4.0 * pixels, float2(0.5), in.size - 0.5);
            float4 c = in.source(position / in.size);
            sum += float4(c.rgb * c.a, c.a);
        }
    }
    return sum.a > 0.0 ? float4(sum.rgb / sum.a, sum.a / 16.0) : float4(0.0);
}
