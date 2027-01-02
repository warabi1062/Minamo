// @name "麻の葉"
// @about "麻の葉の線の上を、光がゆっくり通り過ぎる"
//
// How it works:
//   Draws the sides of a tiling of triangles, and the lines from the middle of each triangle to its corners.

// @source
// @param opacity "濃さ"         0.0  1.0 1.0
// @param count   "縦の数"       2.0  16.0 4.0
// @param width   "線の太さ"     0.2  6.0 2.5
// @param speed   "速さ"         -2.0 2.0 0.4
// @param turn    "回転"         -1.0 1.0 0.1
// @param hue     "色合い"       0.0  1.0 0.38
// @param colors  "色の幅"       0.0  1.0 0.2
// @param back    "背景の濃さ"   0.0  1.0 1.0

// Returns the colors of the rainbow in order for 0 to 1
float3 rainbow(float t) {
    return 0.5 + 0.5 * cos(2.0 * M_PI_F * (t + float3(0.0, 0.67, 0.33)));
}

// Puts a shape on the background. `back` is how opaque the background is
float4 over(float3 shape, float cover, float3 behind, float back) {
    float alpha = cover + back * (1.0 - cover);
    return float4(mix(behind, shape, cover / max(alpha, 0.001)), alpha);
}

// A tiling of triangles with sides of 1. Returns the distances to the three sides, as a part of the height
float3 triangle(float2 p, thread float2 &middle) {
    float2 q = float2(p.x - p.y * 0.5773503, p.y * 1.1547005), cell = floor(q), f = q - cell;
    bool isUpper = f.x + f.y > 1.0;
    float2 at = cell + (isUpper ? 2.0 / 3.0 : 1.0 / 3.0);
    middle = float2(at.x + at.y * 0.5, at.y * 0.8660254);
    return isUpper ? float3(1.0 - f.x, 1.0 - f.y, f.x + f.y - 1.0) : float3(f.x, f.y, 1.0 - f.x - f.y);
}

float4 filter(float2 uv, Input in) {
    float2 p = (uv - 0.5) * in.size / in.size.y, middle;
    float a = in.time * turn * 0.3;
    p = float2(p.x * cos(a) - p.y * sin(a), p.x * sin(a) + p.y * cos(a));
    float3 sides = triangle(p * count, middle);
    float small = min(sides.x, min(sides.y, sides.z)), large = max(sides.x, max(sides.y, sides.z));
    float between = 1.0 - small - large;
    // In parts of the height of the picture
    float away = min(small * 0.8660254, (between - small) * 0.5) / count;
    float thick = max(width / 1080.0, 0.6 / in.size.y), pixel = 1.0 / in.size.y;
    float line = 1.0 - smoothstep(thick - pixel * 0.5, thick + pixel, away);
    float wave = 0.5 + 0.5 * sin(length(p) * 9.0 - in.time * speed * 3.0 + sin(p.x * 3.0) * 0.8);
    float3 tint = mix(rainbow(hue + (wave - 0.5) * colors), float3(1.0), 0.2);
    float2 m = middle / count;
    float shade = 0.5 + 0.5 * sin(m.x * 8.0 - m.y * 5.0 + in.time * speed * 1.5);
    float3 paper = rainbow(hue) * (0.07 + 0.09 * shade);
    float4 result = over(tint * (0.45 + 0.55 * wave), line, paper, back);
    return float4(result.rgb, result.a * opacity);
}
