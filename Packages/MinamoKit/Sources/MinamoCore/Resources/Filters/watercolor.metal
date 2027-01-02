// @name "水彩"
// @about "色が紙ににじみ、縁に絵の具が濃くたまる"
// @category "色と質感"
//
// How it works:
//   Water carries the pigment outward and dries first at the edge of a stroke, so the edge ends up darker. Pigment also
//   settles in the hollows of the paper, and a wet patch pushes it away and leaves a pale bloom.
//   Paint is transparent: more of it means darker, never whiter, so colors are multiplied with the paper.

// @param bleed "にじみ"     0.0 1.0  0.5
// @param edge  "縁の濃さ"   0.0 1.0  0.6
// @param paper "紙の目"     0.0 1.0  0.5
// @param size  "むらの大きさ" 20.0 300.0 90.0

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

// The average color around a point
float4 average(float2 uv, float radius, Input in) {
    float4 sum = float4(0.0);
    for (int i = 0; i < 12; i++) {
        float turn = float(i) * 2.4, far = sqrt((float(i) + 0.5) / 12.0) * radius;
        float4 c = in.source(clamp(uv + float2(cos(turn), sin(turn)) * far / in.size, 0.001, 0.999));
        sum += float4(c.rgb * c.a, c.a);
    }
    return sum.a > 0.0 ? float4(sum.rgb / sum.a, sum.a / 12.0) : float4(0.0);
}

float4 filter(float2 uv, Input in) {
    float2 pixel = uv * in.size;
    // The hand of the painter: slow enough to look painted, redrawn a few times a second
    float redraw = floor(in.time * 3.0) * 3.7;
    float2 wobble = float2(clouds(pixel / 28.0 + redraw), clouds(pixel / 28.0 + 50.0 + redraw)) - 0.5;
    wobble += (float2(noise(pixel / 5.0), noise(pixel / 5.0 + 90.0)) - 0.5) * 0.45;
    float2 at = uv + wobble * bleed * 16.0 / in.size;

    float4 c = average(at, 1.0 + bleed * 4.0, in);
    if (c.a <= 0.0) { return c; }
    // How much the color changes nearby, for the dark rim
    float rim = 0.0;
    for (int i = 0; i < 8; i++) {
        float2 way = float2(cos(float(i) * 0.785), sin(float(i) * 0.785)) * 3.5 / in.size;
        float4 s = in.source(clamp(at + way, 0.001, 0.999));
        rim = max(rim, distance(s.rgb * s.a, c.rgb * c.a));
    }
    float wash = clouds(pixel / size + 9.0), bloom = smoothstep(0.03, 0.0, abs(clouds(pixel / size * 1.3 + 77.0) - 0.56));
    float grain = noise(pixel / 1.6) * 0.5 + noise(pixel / 3.4) * 0.5;

    // Thickness of the paint. The light passes it twice
    float amount = 0.72 + (wash - 0.5) * 0.9 + smoothstep(0.08, 0.45, rim) * edge * 0.9 + bloom * 0.06 + (0.5 - grain) * paper * 0.55;
    float3 white = float3(0.985, 0.975, 0.95) - (grain - 0.5) * paper * 0.05;
    float3 color = white * pow(max(c.rgb, 0.03), float3(max(amount, 0.12)));
    return float4(saturate(color), c.a);
}
