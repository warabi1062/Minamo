// @name "ブラウン管"
// @about "ふくらんだ画面に、赤・緑・青の光の粒で映す"
// @category "色と質感"
//
// How it works:
//   A beam sweeps across glass covered with red, green and blue phosphor dots. It gets wider where it is brighter, so
//   bright lines grow together and dark ones stay apart. The light also spreads inside the thick glass. The tube is
//   round, which bends the image, and the room reflects in it.

// @param dot    "粒の大きさ"   2.0 16.0 3.5
// @param curve  "画面の丸み"   0.0 1.0  0.5
// @param spread "光のにじみ"   0.0 1.0  0.5
// @param power  "明るさ"       0.5 3.0  1.7
// @sample dot   3.0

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
    float2 p = uv * 2.0 - 1.0;
    float2 bent = p * (1.0 + curve * 0.16 * p.yx * p.yx + curve * 0.03);
    float2 at = bent * 0.5 + 0.5, pixel = at * in.size;
    float2 border = (1.0 - abs(bent)) * in.size * 0.5;
    // Rounded corners of the glass
    float corner = 26.0 * curve + 1.0;
    float2 over = max(corner - border, 0.0);
    float glass = smoothstep(0.8, -0.8, length(over) - corner);
    float4 here = in.source(at);
    if (glass <= 0.0) { return float4(0.02, 0.02, 0.025, in.source(clamp(uv, 0.01, 0.99)).a); }

    // The lines of the beam are a little further apart than the dots
    float tall = dot * 1.15;
    float3 color = float3(0.0);
    for (int i = 0; i < 3; i++) {
        // Three stripes next to each other. The beam itself knows nothing about them
        float column = pixel.x / dot - float(i) / 3.0;
        float across = (fract(column) - 0.5) * 3.0;
        for (int j = -1; j <= 1; j++) {
            float row = floor(pixel.y / tall) + float(j);
            float2 center = float2((floor(column) + 0.5 + float(i) / 3.0) * dot, (row + 0.5) * tall);
            float4 c = in.source(float2(pixel.x, center.y) / in.size);
            float level = pow(c[i] * c.a, 2.2);
            float width = mix(0.30, 0.62, sqrt(level));
            float down = (pixel.y - center.y) / tall;
            color[i] += level * exp(-down * down / (width * width * 0.7)) * exp(-across * across * 0.55);
        }
    }
    float4 halo = average(at, 14.0, in), near = average(at, 4.0, in);
    color += (pow(halo.rgb, float3(2.2)) * halo.a * 0.16 + pow(near.rgb, float3(2.2)) * near.a * 0.16) * spread;
    // The beam refreshes from top to bottom
    color *= 0.95 + 0.1 * smoothstep(0.35, 0.0, fract(at.y - in.time * 0.4));
    color = pow(saturate(color * power), float3(1.0 / 2.2));
    color *= 1.0 - 0.35 * curve * dot2(p) * 0.5;
    // A window in the room
    float2 window = (p - float2(-0.55, -0.62)) / float2(0.34, 0.2);
    color += smoothstep(1.0, 0.0, length(window)) * 0.10 * curve;
    return float4(saturate(mix(float3(0.02), color, glass)), max(here.a, 0.0));
}

float dot2(float2 v) { return v.x * v.x + v.y * v.y; }
