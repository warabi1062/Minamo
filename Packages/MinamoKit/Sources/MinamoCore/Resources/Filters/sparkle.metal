// @name "きらめき"
// @about "明るいところに、十字の星がまたたく"
// @category "光"
//
// Scatters cross-shaped stars over the bright areas of the image.
//
// How it works:
//   Divides the image into cells, and puts one star in each at a random position and time.
//   Hidden if the image under it is dark. Stars stick out from neighboring cells, so it checks the 9 cells around.

// @param strength  "強さ"       0.0  1.0   1.0
// @param size      "大きさ"     10.0 120.0 60.0
// @param amount    "多さ"       0.0  1.0   0.7
// @param threshold "光る明るさ" 0.0  1.0   0.5
// @param speed     "またたく速さ" 0.1 3.0  0.8
// @sample size      70
// @sample amount    0.9
// @sample threshold 0.5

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

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float2 position = uv * in.size;
    float2 cell = floor(position / size);
    float light = 0.0;
    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            float2 at = cell + float2(float(dx), float(dy));
            float id = at.x + at.y * 512.0;
            // Pick the position and whether to appear anew for each twinkle
            float clock = in.time * speed + random(id, 1.0);
            float turn = floor(clock), phase = fract(clock);
            if (random(id, turn + 10.0) > amount) { continue; }
            float2 star = (at + float2(random(id, turn + 1000.0), random(id, turn + 2000.0))) * size;
            float4 under = in.source(star / in.size);
            float bright = dot(under.rgb, float3(0.299, 0.587, 0.114)) * under.a;
            if (bright < threshold) { continue; }

            float2 d = abs(position - star) / size;
            float life = sin(phase * M_PI_F);
            float reach = life * life * (0.5 + 0.5 * random(id, turn + 3000.0));
            // Add a round light in the center to thin vertical and horizontal ones
            float cross = exp(-d.x * 60.0) * saturate(1.0 - d.y / reach) + exp(-d.y * 60.0) * saturate(1.0 - d.x / reach);
            light += (cross + exp(-length(d) * 18.0)) * life;
        }
    }
    light = saturate(light * strength);
    float a = c.a + light * (1.0 - c.a);
    if (a <= 0.0) { return float4(0.0); }
    return float4(mix(c.rgb * c.a, float3(1.0), light) / a, a);
}
