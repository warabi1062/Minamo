// @name "雨の窓"
// @about "手前のガラスを雨粒が伝い、しずくの中に絵が逆さに映る"
// @category "動きと変形"
//
// How it works:
//   A drop on glass is a small lens with a very short focal length. It shows a wide view upside down, so each point in a
//   drop reads the image from the opposite side of its center, much further away. Large drops get heavy and run down,
//   stopping and starting, and leave a clear path with small beads in the fogged glass.

// @param size  "しずくの大きさ" 10.0 120.0 44.0
// @param fog   "ガラスの曇り"   0.0  1.0   0.5
// @param speed "流れる速さ"     0.0  3.0   1.0
// @sample size 52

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

// The position inside a drop from -1 to 1, and its size in pixels. The size is 0 outside drops
float3 bead(float2 pixel, float2 center, float radius) {
    float2 d = (pixel - center) / radius;
    // Surface tension loses a little to gravity: narrower at the top
    d.x *= 1.0 + 0.25 * saturate(-d.y);
    return length(d) < 1.0 ? float3(d, radius) : float3(0.0);
}

// A drop running down one of the columns. `path` becomes how clear it wiped the glass
float3 runningDrop(float2 pixel, float width, float seed, float time, thread float &path) {
    float column = floor(pixel.x / width), chance = random(column, seed);
    float tall = width * 7.0;
    float y = pixel.y / tall - time * (0.12 + 0.12 * chance) + chance * 9.0;
    float row = floor(y), turn = random(column + 31.0, row + seed);
    if (turn < 0.2) { return float3(0.0); }
    // Sticks, then slips
    float stick = time * (0.5 + turn) + turn * 6.28;
    float place = 0.6 + 0.16 * (sin(stick) + 0.5 * sin(stick * 2.0));
    float2 at = float2(fract(pixel.x / width) * width, (y - row) * tall);
    float wander = (noise(float2(pixel.y / (width * 1.6), column + seed)) - 0.5) * 0.35;
    float2 center = float2((0.5 + wander) * width, place * tall);
    float radius = width * (0.16 + 0.12 * turn);

    float above = center.y - at.y;
    if (above > 0.0) {
        float fade = saturate(1.0 - above / (tall * 0.55));
        path = max(path, smoothstep(radius * 0.9, radius * 0.5, abs(at.x - center.x)) * fade);
        // Beads left behind
        float step = radius * 1.3, count = floor(above / step);
        if (count >= 1.0 && fade > 0.0) {
            float small = radius * 0.42 * fade * random(count, column + row * 7.0);
            float3 left = bead(at, float2(center.x + (random(column, count) - 0.5) * radius * 0.5, center.y - (count + 0.5) * step), max(small, 0.01));
            if (left.z > 0.0) { return left; }
        }
    }
    return bead(at, center, radius);
}

float3 restingDrop(float2 pixel, float width, float seed, float time) {
    float2 cell = floor(pixel / width);
    float chance = random(cell.x + seed, cell.y);
    float age = fract(time * 0.06 + random(cell.y, cell.x + seed));
    float radius = width * 0.34 * chance * chance * smoothstep(0.0, 0.1, age) * smoothstep(1.0, 0.8, age);
    if (radius < 1.0) { return float3(0.0); }
    float2 center = (cell + 0.36 + 0.28 * float2(random(cell.x, cell.y + seed), random(cell.x + 9.0, cell.y + seed))) * width;
    return bead(pixel, center, radius);
}

float4 filter(float2 uv, Input in) {
    float2 pixel = uv * in.size;
    float time = in.time * speed, path = 0.0;
    float3 drop = runningDrop(pixel, size * 1.5, 3.0, time, path);
    if (drop.z <= 0.0) { drop = runningDrop(pixel + float2(size * 0.7, 0.0), size * 1.05, 40.0, time * 1.3, path); }
    if (drop.z <= 0.0) { drop = restingDrop(pixel, size * 0.8, 5.0, time); }
    if (drop.z <= 0.0) { drop = restingDrop(pixel + size * 0.3, size * 0.36, 80.0, time); }

    if (drop.z > 0.0) {
        float r = length(drop.xy);
        // Upside down, and a much wider view toward the rim
        float2 look = pixel - drop.xy * drop.z * (3.0 + 5.0 * r * r);
        float4 c = in.source(clamp(look / in.size, 0.002, 0.998));
        float4 here = in.source(uv);
        // Light enters from the top, so it gathers at the bottom of the drop. The rim bends it away from the eye
        float light = 0.95 + 0.25 * drop.y - 0.65 * pow(r, 6.0);
        float shine = smoothstep(0.32, 0.12, distance(drop.xy, float2(-0.35, -0.45)));
        return float4(saturate(c.rgb * light + shine * 0.7), max(c.a, here.a));
    }
    // Fogged glass scatters the image, except where a drop wiped it
    float blur = fog * size * 0.28 * (1.0 - path);
    float4 sum = float4(0.0);
    for (int i = 0; i < 20; i++) {
        float turn = float(i) * 2.4, far = sqrt((float(i) + 0.5) / 20.0) * blur;
        float4 c = in.source(clamp(uv + float2(cos(turn), sin(turn)) * far / in.size, 0.001, 0.999));
        sum += float4(c.rgb * c.a, c.a);
    }
    if (sum.a <= 0.0) { return float4(0.0); }
    float3 color = sum.rgb / sum.a;
    return float4(mix(color, float3(0.82, 0.86, 0.9), fog * 0.25 * (1.0 - path)), sum.a / 20.0);
}
