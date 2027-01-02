// @name "ステンドグラス"
// @about "色ガラスの破片を、黒い鉛の線でつないだ絵にする"
// @category "色と質感"
//
// How it works:
//   Glass is cut along the shapes of the picture, and large areas are cut again, because big sheets break. Lead strips
//   hold the pieces. Light comes through from behind, so the colors are deep, and hand-made glass varies in thickness
//   and has small waves. The sun moves slowly behind it.

// @param size  "破片の大きさ" 15.0 200.0 55.0
// @param lead  "鉛の太さ"     1.0  12.0  4.0
// @param light "光の強さ"     0.0  2.0   1.0
// @sample size 46
// @sample lead 3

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

// An irregular piece: which one it is, its center, and how far the point is from its border
struct Piece { float2 id, center; float border; };

Piece piece(float2 p) {
    float2 cell = floor(p);
    Piece nearest = { cell, cell, 0.0 };
    float shortest = 100.0;
    for (int y = -1; y <= 1; y++) {
        for (int x = -1; x <= 1; x++) {
            float2 id = cell + float2(x, y);
            float2 center = id + 0.1 + 0.8 * float2(random(id.x, id.y), random(id.x + 57.0, id.y + 113.0));
            if (distance(p, center) < shortest) { shortest = distance(p, center); nearest.id = id; nearest.center = center; }
        }
    }
    nearest.border = 100.0;
    for (int y = -2; y <= 2; y++) {
        for (int x = -2; x <= 2; x++) {
            float2 id = nearest.id + float2(x, y);
            if (all(id == nearest.id)) { continue; }
            float2 center = id + 0.1 + 0.8 * float2(random(id.x, id.y), random(id.x + 57.0, id.y + 113.0));
            nearest.border = min(nearest.border, dot((nearest.center + center) / 2.0 - p, normalize(center - nearest.center)));
        }
    }
    return nearest;
}

float brightness(float3 c) { return dot(c, float3(0.2126, 0.7152, 0.0722)); }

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
    float4 c = in.source(uv);
    float2 pixel = uv * in.size;
    Piece glass = piece(pixel / size);
    // Where the color of the picture changes, there is a strip as well
    float4 inside = average(uv, lead * 0.5, in);
    float change = 0.0;
    for (int i = 0; i < 8; i++) {
        float2 way = float2(cos(float(i) * 0.785), sin(float(i) * 0.785)) * lead * 0.6 / in.size;
        float4 a = in.source(uv + way), b = in.source(uv - way);
        change = max(change, distance(a.rgb * a.a, b.rgb * b.a));
    }
    float strip = max(smoothstep(0.12, 0.22, change), smoothstep(lead * 0.5 + 0.7, lead * 0.5 - 0.7, glass.border * size));

    // Each piece comes from another sheet of glass
    float chance = random(glass.id.x + 3.0, glass.id.y);
    float3 color = inside.a > 0.0 ? inside.rgb : c.rgb;
    float gray = brightness(color);
    color = saturate(mix(float3(gray), color, 1.55)) * (0.78 + 0.4 * chance);
    float2 wave = pixel / 17.0 + chance * 40.0;
    float streak = clouds(float2(wave.x * 0.5 + wave.y * 0.25, wave.y * 1.6));
    color *= 0.75 + 0.5 * streak;

    float2 sun = float2(0.5 + 0.35 * sin(in.time * 0.5), 0.3) * in.size;
    float beam = exp(-pow(length(pixel - sun) / (in.size.y * 0.55), 2.0));
    color *= 0.55 + light * (0.2 + 0.5 * beam);
    color += pow(streak, 6.0) * beam * light * 0.25;

    // Lead is a dull round bar, lit a little from the front
    float bar = saturate(glass.border * size / (lead * 0.5));
    float3 metal = float3(0.06, 0.065, 0.075) + 0.12 * (1.0 - bar) * noise(pixel / 5.0);
    return float4(saturate(mix(color, metal, strip)), c.a);
}
