// @name "液体金属"
// @about "切り抜いた形がぷっくり盛り上がり、水銀のように光る"
// @category "色と質感"
//
// How it works:
//   Surface tension rounds a liquid, so the surface rises from the outline like a dome. Metal shows nothing but its
//   surroundings, mirrored. Where the dome faces decides what it mirrors: the sky, the horizon or the ground.
//   The image itself leaves a shallow relief, so that a face stays visible.

// @distance
// @padding 1
// @param bulge  "盛り上がり"   5.0 150.0 75.0
// @param relief "絵の凹凸"     0.0 1.0   0.45
// @param ripple "揺れ"         0.0 1.0   0.2
// @param tint   "元の色"       0.0 1.0   0.25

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

float brightness(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }

// Which way is outward from the closest outline. Shorter than 1 where several outlines are about as close
float2 outward(float2 uv, float reach, Input in) {
    float2 sum = float2(0.0);
    for (int i = 0; i < 12; i++) {
        float2 way = float2(cos(float(i) * 0.5236), sin(float(i) * 0.5236));
        sum -= way * in.distance(uv + way * reach / in.size);
    }
    return sum / (6.0 * reach);
}

// What surrounds the metal, by direction
float3 surroundings(float3 way) {
    float up = -way.y + 0.08 * way.x;
    float3 color = mix(float3(0.70, 0.74, 0.80), float3(0.20, 0.27, 0.40), smoothstep(0.1, 0.9, up));
    color = mix(float3(0.30, 0.29, 0.33), color, smoothstep(-0.45, -0.28, up));
    color = mix(float3(0.58, 0.55, 0.54), color, smoothstep(-1.0, -0.5, up));
    // Two long lamps
    color += smoothstep(0.17, 0.07, abs(up - 0.5)) * smoothstep(0.85, 0.4, abs(way.x)) * 0.9;
    color += smoothstep(0.10, 0.03, abs(way.x - 0.75)) * smoothstep(-0.2, 0.2, up) * 0.5;
    return color;
}

float shape(float2 uv, Input in) {
    float4 c = in.source(uv);
    return brightness(c.rgb) * c.a;
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (c.a <= 0.0) { return c; }
    float2 pixel = uv * in.size;
    float low = 1.0 - saturate(in.distance(uv) / bulge);
    float2 slope = outward(uv, 7.0, in) * low;

    float2 marks = float2(0.0);
    for (int i = 0; i < 12; i++) {
        float2 way = float2(cos(float(i) * 0.5236), sin(float(i) * 0.5236));
        marks -= way * (shape(uv + way * 2.0 / in.size, in) + shape(uv + way * 4.5 / in.size, in));
    }
    slope += marks / 6.0 * relief * saturate(in.distance(uv) / 8.0);

    float2 wave = pixel / 60.0 + in.time * float2(0.25, 0.5);
    float here = clouds(wave);
    slope += float2(clouds(wave + float2(0.15, 0.0)) - here, clouds(wave + float2(0.0, 0.15)) - here) * ripple * 7.0;

    float steep = min(length(slope), 0.97);
    slope = steep > 0.0 ? normalize(slope) * steep : slope;
    float3 normal = float3(slope, -sqrt(1.0 - steep * steep));
    float3 color = surroundings(reflect(float3(0.0, 0.0, 1.0), normal));
    color *= mix(float3(1.0), c.rgb * 1.5, tint);
    return float4(saturate(color), c.a);
}
