// @name "ネオン"
// @about "輪郭が光る線になる"
// @category "光"
//
// Finds the edges and turns them into glowing lines.
//
// Finding edges:
//   Compares colors at two points slightly apart, both horizontally and vertically. Large differences are edges.
// Glow:
//   Looking at the edges nearby and adding them up makes the light appear to spread.

// @param strength "強さ"           0.0 1.0  0.8
// @param width    "線の太さ"       1.0 8.0  2.0
// @param glow     "にじみ"         0.0 40.0 16.0
// @param darkness "元の絵を暗く"   0.0 1.0  0.7
// @param red      "光の赤"         0.0 1.0  0.1
// @param green    "光の緑"         0.0 1.0  0.9
// @param blue     "光の青"         0.0 1.0  1.0

float edge(float2 uv, Input in) {
    float2 step = width / in.size;
    // Read only inside the image, so that its border isn't mistaken for an edge
    float2 low = 0.5 / in.size, high = 1.0 - low;
    float4 left = in.source(clamp(uv - float2(step.x, 0.0), low, high)), right = in.source(clamp(uv + float2(step.x, 0.0), low, high));
    float4 up = in.source(clamp(uv - float2(0.0, step.y), low, high)), down = in.source(clamp(uv + float2(0.0, step.y), low, high));
    float4 x = float4(right.rgb * right.a, right.a) - float4(left.rgb * left.a, left.a);
    float4 y = float4(down.rgb * down.a, down.a) - float4(up.rgb * up.a, up.a);
    return smoothstep(0.05, 0.4, length(x) + length(y));
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    const int samples = 16;
    float light = 0.0;
    for (int i = 0; i < samples; i++) {
        float radius = sqrt((float(i) + 0.5) / float(samples)) * glow;
        float angle = float(i) * 2.3999632;
        light += edge(uv + float2(cos(angle), sin(angle)) * radius / in.size, in);
    }
    float line = edge(uv, in);
    light = saturate(line + light / float(samples) * 1.5) * strength;

    // Add the light over the darkened original. Lines look bright when their center gets close to white
    c.rgb *= 1.0 - darkness * strength;
    float a = c.a + light * (1.0 - c.a);
    if (a <= 0.0) { return float4(0.0); }
    float3 color = c.rgb * c.a * (1.0 - light) + mix(float3(red, green, blue), float3(1.0), line * 0.4) * light;
    return float4(color / a, a);
}
