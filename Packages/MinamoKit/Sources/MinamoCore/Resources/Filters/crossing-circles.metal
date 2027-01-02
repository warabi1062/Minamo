// @name "重なる同心円"
// @about "2組の同心円が重なり、白黒が反転して別の模様が浮かぶ"
//
// How it works:
//   Where two sets of stripes overlap, the colors swap. Moving the centers only a little changes the whole pattern.

// @source
// @param opacity "濃さ"         0.0  1.0 1.0
// @param count   "輪の細かさ"   4.0  50.0 16.0
// @param apart   "中心の離れ方" 0.0  1.0 0.4
// @param speed   "速さ"         0.0  2.0 0.5
// @param flow    "輪の広がり"   -2.0 2.0 0.3
// @param hue     "色合い"       0.0  1.0 0.62
// @param colors  "色の幅"       0.0  1.0 0.45
// @param light   "明るさ"       0.0  1.0 0.6

// Returns the colors of the rainbow in order for 0 to 1
float3 rainbow(float t) {
    return 0.5 + 0.5 * cos(2.0 * M_PI_F * (t + float3(0.0, 0.67, 0.33)));
}

// 1 on the rings and 0 between them
float rings(float away, float count, float move, float pixel) {
    float wave = abs(fract(away * count - move) - 0.5) * 2.0;
    float soft = max(pixel * count * 1.5, 0.001);
    return smoothstep(0.5 - soft, 0.5 + soft, wave);
}

float4 filter(float2 uv, Input in) {
    float2 p = (uv - 0.5) * in.size / in.size.y;
    float t = in.time * speed * 0.6, pixel = 1.0 / in.size.y;
    float2 a = float2(cos(t), sin(t * 1.3)) * apart * 0.6, b = float2(-cos(t * 0.8 + 0.6), sin(t * 0.9 + 2.0)) * apart * 0.6;
    float first = rings(length(p - a), count, in.time * flow, pixel), second = rings(length(p - b), count, in.time * flow, pixel);
    float both = first + second - 2.0 * first * second;
    float place = sin(p.x * 1.6 + p.y * 1.1 + t) * 0.5;
    float3 front = mix(rainbow(hue + place * colors), float3(1.0), 0.15) * (0.35 + light);
    float3 behind = rainbow(hue + 0.5 * colors + place * colors) * (0.05 + 0.18 * light);
    return float4(saturate(mix(behind, front, both)), opacity);
}
