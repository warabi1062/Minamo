// @name "ポリゴン"
// @about "三角の面を張り合わせた、昔の3Dゲームのような絵にする"
// @category "色と質感"
//
// How it works:
//   Scatters points over the image, connects them into triangles, and gives each triangle one color. Each face also has
//   its own tilt, so a light that goes around makes them brighter and darker one after another.

// @param size  "面の大きさ"   8.0 120.0 30.0
// @param shade "面の傾き"     0.0 1.0   0.3
// @param speed "光が回る速さ" 0.0 3.0   1.0
// @sample size 15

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

// The corners of the triangles
float2 corner(float2 id) {
    return id + 0.5 + 0.72 * (float2(random(id.x, id.y), random(id.x + 57.0, id.y + 113.0)) - 0.5) + float2(fmod(abs(id.y), 2.0) * 0.5, 0.0);
}

float turnOf(float2 a, float2 b, float2 p) { return (b.x - a.x) * (p.y - a.y) - (b.y - a.y) * (p.x - a.x); }

bool isIn(float2 p, float2 a, float2 b, float2 c) {
    float x = turnOf(a, b, p), y = turnOf(b, c, p), z = turnOf(c, a, p);
    return (x >= 0.0 && y >= 0.0 && z >= 0.0) || (x <= 0.0 && y <= 0.0 && z <= 0.0);
}

float4 filter(float2 uv, Input in) {
    float2 p = uv * in.size / size, cell = floor(p);
    for (int y = -2; y <= 1; y++) {
        for (int x = -2; x <= 1; x++) {
            float2 id = cell + float2(x, y);
            float odd = fmod(abs(id.y), 2.0);
            float2 a = corner(id), b = corner(id + float2(1.0, 0.0));
            // Every second row is shifted by half, so the two triangles between the rows lean in turn
            float2 left = corner(id + float2(0.0, 1.0));
            float2 right = corner(id + float2(1.0, 1.0));
            for (int part = 0; part < 2; part++) {
                float2 first, second, third;
                if (odd > 0.5) {
                    first = a; second = part == 0 ? b : left; third = right;
                } else {
                    first = part == 0 ? a : b; second = part == 0 ? b : left; third = part == 0 ? left : right;
                }
                if (!isIn(p, first, second, third)) { continue; }
                float2 middle = (first + second + third) / 3.0;
                float4 sum = float4(0.0);
                for (int i = 0; i < 4; i++) {
                    float2 at = i == 0 ? middle : mix(middle, i == 1 ? first : i == 2 ? second : third, 0.45);
                    float4 s = in.source(clamp(at * size / in.size, 0.001, 0.999));
                    sum += float4(s.rgb * s.a, s.a);
                }
                if (sum.a < 1.5) { return float4(0.0); }
                float2 tilt = float2(random(middle.x * 91.0, middle.y * 91.0), random(middle.y * 91.0, middle.x * 77.0)) - 0.5;
                float lamp = in.time * speed;
                float lit = dot(tilt, float2(cos(lamp), sin(lamp))) * 1.3;
                return float4(saturate(sum.rgb / sum.a * (1.0 + lit * shade)), 1.0);
            }
        }
    }
    return in.source(uv);
}
