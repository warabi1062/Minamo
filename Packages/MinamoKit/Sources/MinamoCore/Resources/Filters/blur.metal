// @name "ぼかし"
// @about "ピントが外れたように、全体をぼかす"
// @category "基本"
//
// Applied to a background, it makes what is in front stand out.
//
// How it works:
//   Averages colors read from points scattered in a spiral. Points near the center weigh more.
//   Rotating the points a little for each pixel hides the ring-shaped traces of a strong blur.

// @param radius "ぼかし" 0.0 80.0 20.0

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

// Premultiply so that colors of transparent areas don't bleed in. Outside the image, use the color at its edge
float4 read(float2 uv, Input in) {
    float4 c = in.source(clamp(uv, 0.5 / in.size, 1.0 - 0.5 / in.size));
    return float4(c.rgb * c.a, c.a);
}

// Undo the premultiplication
float4 straight(float4 c) {
    return c.a > 0.0 ? float4(c.rgb / c.a, c.a) : float4(0.0);
}

float4 filter(float2 uv, Input in) {
    if (radius <= 0.0) { return in.source(uv); }

    const int samples = 96;
    float2 pixel = uv * in.size;
    float turn = random(pixel.x, pixel.y) * 0.8;
    float4 sum = float4(0.0);
    float total = 0.0;
    for (int i = 0; i < samples; i++) {
        float r = sqrt((float(i) + 0.5) / float(samples));
        float angle = float(i) * 2.3999632 + turn;
        float weight = exp(-2.0 * r * r);
        sum += read(uv + float2(cos(angle), sin(angle)) * r * radius / in.size, in) * weight;
        total += weight;
    }
    return straight(sum / total);
}
