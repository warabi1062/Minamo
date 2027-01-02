// @name "シャボン膜"
// @about "表面に、ゆっくり流れる虹色の膜が張る"
// @category "光"
//
// How it works:
//   Light reflects from both the front and the back of a thin film. Depending on the thickness, the two reflections of a
//   color strengthen or cancel each other, so every thickness has its own color. The film flows and gets thicker downward,
//   which bends the bands. Seen at a slant near the outline, the light takes another path and the film reflects more.

// @distance
// @padding 1
// @param strength "濃さ"         0.0  1.0   0.6
// @param size     "模様の大きさ" 20.0 400.0 150.0
// @param speed    "流れる速さ"   0.0  3.0   1.0
// @param bulge    "ふくらみ"     5.0  150.0 60.0

// A random number from 0 to 1. The same input always returns the same number
float random(float a, float b) {
    uint2 v = uint2(int2(floor(float2(a, b))));
    v = v * 1664525u + 1013904223u;
    v.x += v.y * 1664525u;
    v.y += v.x * 1664525u;
    v ^= v >> 16u;
    v.x += v.y * 1664525u;
    v.x ^= v.x >> 16u;
    return float(v.x >> 8u) / 16777216.0;
}

// A cloud-like pattern that smoothly connects random numbers
float noise(float2 p) {
    float2 cell = floor(p), f = fract(p);
    f = f * f * (3.0 - 2.0 * f);
    float top = mix(random(cell.x, cell.y), random(cell.x + 1.0, cell.y), f.x);
    float bottom = mix(random(cell.x, cell.y + 1.0), random(cell.x + 1.0, cell.y + 1.0), f.x);
    return mix(top, bottom, f.y);
}

float clouds(float2 p) {
    return noise(p) * 0.55 + noise(p * 2.1 + 17.0) * 0.3 + noise(p * 4.3 + 31.0) * 0.15;
}

// Which way is outward from the closest outline. Shorter than 1 where several outlines are about as close
float2 outward(float2 uv, float reach, Input in) {
    float2 sum = float2(0.0);
    for (int i = 0; i < 12; i++) {
        float2 way = float2(cos(float(i) * 0.5236), sin(float(i) * 0.5236));
        sum -= way * in.distance(uv + way * reach / in.size);
    }
    return sum / (6.0 * reach);
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (c.a <= 0.0) { return c; }
    float2 pixel = uv * in.size, p = pixel / size;
    float time = in.time * speed;
    // Stirred twice, like a film blown by a breath
    float2 stirred = p + 0.9 * float2(clouds(p * 1.3 + time * 0.13), clouds(p * 1.3 + 40.0 - time * 0.11));
    stirred += 0.5 * float2(clouds(stirred * 2.0 - time * 0.1), clouds(stirred * 2.0 + 70.0 + time * 0.12));
    float thickness = 120.0 + 560.0 * clouds(stirred) + 260.0 * uv.y;   // In nanometers

    float slant = 1.0 - saturate(in.distance(uv) / bulge);
    float2 side = outward(uv, 4.0, in);
    // The angle of the light inside the water of the film
    float path = 1.33 * thickness * sqrt(1.0 - slant * slant * 0.55);
    float3 wavelength = float3(640.0, 540.0, 450.0);
    float3 wave = sin(6.28318 * path / wavelength);
    float3 film = wave * wave;

    float reflects = strength * mix(0.42, 1.0, pow(slant, 2.0));
    float shine = pow(saturate(dot(side * slant, normalize(float2(-0.6, -0.8)))), 6.0);
    float3 color = 1.0 - (1.0 - c.rgb) * (1.0 - film * reflects);
    color = mix(color, color * (0.55 + 0.75 * film), strength * 0.6);
    return float4(saturate(color + shine * strength * 0.6), c.a);
}
