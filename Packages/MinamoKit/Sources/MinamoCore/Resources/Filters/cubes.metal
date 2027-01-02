// @name "立方体"
// @about "積み重なった立方体が、出っ張ったりへこんだりして見える"
//
// How it works:
//   Divides each hexagon into three faces with different brightness, which looks like a cube.
//   The inside is drawn with the faces turned around, so it looks like a dent. The size of the dent follows a wave.

// @source
// @param opacity "濃さ"         0.0  1.0 1.0
// @param count   "縦の数"       2.0  20.0 6.0
// @param dent    "へこみ"       0.0  1.0 0.8
// @param speed   "速さ"         0.0  2.0 0.5
// @param contrast "面の明暗"    0.0  1.0 0.7
// @param hue     "色合い"       0.0  1.0 0.55
// @param colors  "色の幅"       0.0  1.0 0.2

// Returns the colors of the rainbow in order for 0 to 1
float3 rainbow(float t) {
    return 0.5 + 0.5 * cos(2.0 * M_PI_F * (t + float3(0.0, 0.67, 0.33)));
}

// A tiling of hexagons with a width of 1. Returns the position from the middle of the nearest one
float2 hexagon(float2 p, thread float2 &middle) {
    float2 s = float2(1.0, 1.7320508);
    float2 a = p - s * floor(p / s + 0.5), b = p - s * (floor(p / s) + 0.5);
    float2 d = dot(a, a) < dot(b, b) ? a : b;
    middle = p - d;
    return d;
}

// 0 in the middle of a hexagon and 0.5 on its sides
float reach(float2 d) { return max(abs(d.x), dot(abs(d), float2(0.5, 0.8660254))); }

// Which of the three faces of a cube `d` is on. 0 is the top
int face(float2 d) {
    float right = dot(d, float2(0.8660254, 0.5)), left = dot(d, float2(-0.8660254, 0.5));
    return -d.y > max(right, left) ? 0 : right > left ? 1 : 2;
}

float4 filter(float2 uv, Input in) {
    float3 sum = float3(0.0);
    // Four samples in each pixel keep the slanted edges smooth
    for (int i = 0; i < 4; i++) {
        float2 offset = (float2(float(i % 2), float(i / 2)) - 0.5) * 0.5 / in.size;
        float2 p = (uv + offset - 0.5) * in.size / in.size.y * count, middle;
        float2 d = hexagon(p, middle), m = middle / count;
        float t = in.time * speed;
        float wave = 0.5 + 0.5 * sin(m.x * 5.0 + m.y * 3.0 - t * 2.0);
        bool isDent = reach(d) < 0.5 * dent * max(wave * 1.2 - 0.2, 0.0);
        float bright = float3(1.0, 0.58, 0.30)[face(isDent ? -d : d)];
        float3 tint = mix(rainbow(hue + (wave - 0.5) * colors), float3(1.0), 0.2);
        sum += tint * mix(0.7, bright, contrast) * (isDent ? 0.88 : 1.0);
    }
    return float4(saturate(sum * 0.25), opacity);
}
