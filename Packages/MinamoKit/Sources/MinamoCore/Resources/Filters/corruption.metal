// @name "データ化け"
// @about "送る途中でデータが欠け、そこから先の色と位置が狂う"
// @category "色と質感"
//
// Connect an on/off cycle to the switch to make it happen now and then.
//
// What happens in real video:
//   An image is a stream of numbers in reading order: left to right, then the next line. When something is lost, everything
//   after it is misread, until a marker in the stream lets the reader find its place again. So the damage starts in the
//   middle of a line, runs to the right edge, and goes on in the lines below.
//
// Kinds of damage:
//   Slip: a few numbers are missing, so the lines shift sideways, and red is read as green, green as blue, and so on.
//   Skew: red, green and blue travel on separate wires, and one arrives late.
//   Stuck bit: one wire is stuck, so the highest digit of a color is always on.
//   Repeat: no new data comes, so the last color is repeated to the end of the line.

// @param strength "強さ"             0.0 1.0   0.6
// @param slip     "位置のずれ"       0.0 1.0   0.4
// @param skew     "色の線の遅れ"     0.0 1.0   0.5
// @param size     "立ち直るまでの行" 4.0 200.0 50.0
// @param speed    "変化の速さ"       1.0 30.0  10.0
// @sample strength 1.0
// @sample size     30.0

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

    float frame = floor(in.time * speed);
    // The place in the stream, counted in lines
    float line = floor(uv.y * in.size.y), x = clamp(uv.x, 0.0, 0.9999);
    // The markers come at uneven distances. A section runs from one to the next
    float section = floor(line / size);
    float marker = floor((section + random(section, frame + 10.0) * 0.9) * size);
    if (line < marker) {
        section -= 1.0;
        marker = floor((section + random(section, frame + 10.0) * 0.9) * size);
    }
    float next = floor((section + 1.0 + random(section + 1.0, frame + 10.0) * 0.9) * size);

    if (random(section, frame + 100.0) >= strength * 0.7) { return c; }
    // Everything after the error is damaged
    float error = marker + random(section, frame + 200.0) * 0.8 * (next - marker);
    float place = line + x;
    if (place < error) { return c; }

    float kind = random(section, frame + 300.0), amount = random(section, frame + 400.0);
    float4 result;
    if (kind < 0.35) {
        // More is lost as it goes on, so the shift grows in steps
        float steps = 1.0 + floor((line - floor(error)) / max(size * 0.15, 1.0));
        float2 from = float2(fract(x + (amount - 0.5) * slip * 0.5 * steps), uv.y);
        result = in.source(from);
        result.rgb = amount < 0.5 ? result.gbr : result.brg;
    } else if (kind < 0.7) {
        float late = skew * (0.3 + amount) * 0.06;
        float4 first = in.source(uv - float2(late, 0.0)), last = in.source(uv + float2(late * 0.5, 0.0));
        result = float4(mix(c.r, first.r, first.a), c.g, mix(c.b, last.b, last.a), c.a);
    } else if (kind < 0.85) {
        float3 high = step(0.5, c.rgb);
        float3 wire = amount < 0.33 ? float3(1, 0, 0) : amount < 0.66 ? float3(0, 1, 0) : float3(0, 0, 1);
        result = float4(saturate(c.rgb + wire * (1.0 - high) * 0.5), c.a);
    } else {
        // Each line stops getting data at about the same place
        float stop = fract(error) + (random(line, frame + 500.0) - 0.5) * 0.06;
        result = x < stop ? c : in.source(float2(saturate(stop), uv.y));
    }
    // Keep the shape of a cutout
    return result.a > 0.0 ? float4(result.rgb, c.a) : c;
}
