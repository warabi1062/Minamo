// @name "霜"
// @about "端から氷の結晶が伸びてきて、絵が白く曇っていく"
// @category "色と質感"
//
// How it works:
//   Ice on a window grows from the cold frame inward, as feathers: a stem with side branches at 60 degrees, which is the
//   angle between the arms of an ice crystal. Each patch started from a different point, so its feathers point elsewhere.
//   Ice scatters light, so the image behind it is blurred and whitened.

// @param amount "広がり"       0.0  1.0   0.85
// @param size   "結晶の大きさ" 20.0 300.0 120.0
// @param speed  "広がる速さ"   0.0  2.0   0.5
// @sample size  80
// @sample speed 0.9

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

// How thick the ice is at a point, as stems with branches of branches
float feathers(float2 p) {
    Piece patch = piece(p);
    float way = random(patch.id.x + 5.0, patch.id.y) * 6.28318;
    float2 d = p - patch.center;
    d = float2(d.x * cos(way) + d.y * sin(way), d.y * cos(way) - d.x * sin(way));
    d.y += (noise(p * 3.0) - 0.5) * 0.12;
    float ice = smoothstep(0.03, 0.0, abs(d.y));
    float scale = 9.0;
    for (int i = 0; i < 3; i++) {
        // Side branches leave the stem at 60 degrees
        float branch = (d.x - abs(d.y) * 0.577) * scale;
        float line = abs(fract(branch) - 0.5) * 2.0;
        ice += smoothstep(0.45, 1.0, line) * (0.75 - float(i) * 0.12) * (0.5 + 0.8 * noise(p * scale + float(i) * 9.0));
        scale *= 2.3;
        d.y = (fract(branch) - 0.5) / scale * 2.0;
    }
    // Patches press against each other
    return saturate(ice) * smoothstep(0.0, 0.05, patch.border) + smoothstep(0.03, 0.0, patch.border) * 0.5;
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    float2 pixel = uv * in.size, p = pixel / size;
    float grown = amount * (speed > 0.0 ? 0.5 - 0.5 * cos(min(fract(in.time * speed * 0.16) * 1.3, 1.0) * 6.28318 * 0.5) : 1.0);
    // The cold comes from the frame, and the corners are the coldest
    float2 border = min(uv, 1.0 - uv) * in.size / (min(in.size.x, in.size.y) * 0.5);
    float inside = length(saturate(border)) * 0.35 + min(border.x, border.y) * 0.65;
    float front = grown * 1.7 - inside + (clouds(p * 1.6) - 0.5) * 0.75 * saturate(grown * 4.0);
    if (front < -0.25) { return c; }

    float ice = feathers(p);
    // At the front only the stems are there yet, and the gaps fill in behind it
    float cover = smoothstep(0.0, 0.35, front + (ice - 0.5) * 0.45);
    float frost = cover * mix(ice, 1.0, smoothstep(0.05, 0.8, front) * 0.7);
    float4 sum = float4(0.0);
    for (int i = 0; i < 12; i++) {
        float turn = float(i) * 2.4 + ice * 6.0, far = sqrt((float(i) + 0.5) / 12.0) * size * 0.11 * cover;
        float4 s = in.source(clamp(uv + float2(cos(turn), sin(turn)) * far / in.size, 0.001, 0.999));
        sum += float4(s.rgb * s.a, s.a);
    }
    if (sum.a <= 0.0) { return float4(0.0); }
    float3 color = sum.rgb / sum.a;
    // Tiny facets glint now and then
    float glint = pow(noise(pixel / 1.7), 9.0) * (0.5 + 0.5 * sin(in.time * 2.0 + noise(pixel / 6.0) * 40.0));
    color = mix(color, float3(0.88, 0.95, 1.0), frost * 0.8) + glint * cover * 0.5;
    return float4(saturate(color), sum.a / 12.0);
}
