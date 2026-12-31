// @name "サーモグラフィ"
// @about "明るさを、青から赤への温度の色に置き換える"
// @category "色と質感"
//
// 明るさを温度に見立て、低いほうから 紺 → 紫 → 赤 → 黄 → 白 の順に色を付ける。

// @param strength "強さ"       0.0  1.0 1.0
// @param shift    "温度"       -0.5 0.5 0.0
// @param bands    "色の段"     0.0  1.0 0.0

float brightness(float3 rgb) {
    return dot(rgb, float3(0.299, 0.587, 0.114));
}

float3 heat(float t) {
    const float3 colors[6] = {
        float3(0.02, 0.02, 0.2), float3(0.2, 0.05, 0.6), float3(0.75, 0.05, 0.55),
        float3(0.98, 0.3, 0.1), float3(1.0, 0.8, 0.1), float3(1.0, 1.0, 0.9)
    };
    float position = saturate(t) * 5.0;
    int index = min(int(position), 4);
    return mix(colors[index], colors[index + 1], position - float(index));
}

float4 filter(float2 uv, Input in) {
    float4 c = in.source(uv);
    if (strength <= 0.0) { return c; }

    float t = brightness(c.rgb) + shift;
    // 地図の等高線のように、色を段に分ける
    t = mix(t, floor(t * 8.0 + 0.5) / 8.0, bands);
    c.rgb = mix(c.rgb, heat(t), strength);
    return c;
}
