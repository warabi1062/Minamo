/// 実行時にコンパイルするシェーダー。
///
/// 途中の画像はすべて「リニア・アルファ乗算済み」で持つ。透過の縁に黒ずみや白い線を出さないため。
enum ShaderSource {
    static let common = """
    #include <metal_stdlib>
    using namespace metal;

    struct MinamoVertex { float4 position [[position]]; float2 uv; };

    static float3 minamo_encode(float3 c) {
        c = max(c, 0.0);
        return select(1.055 * pow(c, 1.0 / 2.4) - 0.055, c * 12.92, c <= 0.0031308);
    }

    static float3 minamo_decode(float3 c) {
        return select(pow((c + 0.055) / 1.055, 2.4), c / 12.92, c <= 0.04045);
    }

    vertex MinamoVertex minamo_vertex(uint id [[vertex_id]]) {
        float2 uv = float2((id << 1) & 2, id & 2);
        MinamoVertex out;
        out.position = float4(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0, 0.0, 1.0);
        out.uv = uv;
        return out;
    }
    """

    static let compositor = common + """

    // ソースの映像を、リニア・乗算済みに揃える
    struct ImportUniforms { int alphaMode; int flipsVertically; };

    fragment float4 minamo_import(MinamoVertex in [[stage_in]],
                                  constant ImportUniforms &uniforms [[buffer(0)]],
                                  texture2d<float> texture [[texture(0)]]) {
        uint2 position = uint2(in.position.xy);
        if (uniforms.flipsVertically != 0) { position.y = texture.get_height() - 1 - position.y; }
        float4 c = texture.read(position);
        switch (uniforms.alphaMode) {
        case 1: return float4(minamo_decode(c.rgb) * c.a, c.a);
        case 2: return float4(minamo_decode(c.rgb), 1.0);
        default: return float4(minamo_decode(c.rgb), c.a);
        }
    }

    // CGContext で描いた画像用。色空間を変える前にアルファが掛かっているので、いったん外す
    fragment float4 minamo_import_image(MinamoVertex in [[stage_in]], texture2d<float> texture [[texture(0)]]) {
        float4 c = texture.read(uint2(in.position.xy));
        if (c.a <= 0.0) { return float4(0.0); }
        return float4(minamo_decode(saturate(c.rgb / c.a)) * c.a, c.a);
    }

    struct QuadUniforms { float4 rect; float2 canvas; };

    vertex MinamoVertex minamo_quad_vertex(uint id [[vertex_id]], constant QuadUniforms &uniforms [[buffer(0)]]) {
        float2 uv = float2(id & 1, id >> 1);
        float2 position = (uniforms.rect.xy + uv * uniforms.rect.zw) / uniforms.canvas;
        MinamoVertex out;
        out.position = float4(position.x * 2.0 - 1.0, 1.0 - position.y * 2.0, 0.0, 1.0);
        out.uv = uv;
        return out;
    }

    fragment float4 minamo_quad_fragment(MinamoVertex in [[stage_in]], texture2d<float> texture [[texture(0)]]) {
        constexpr sampler linearSampler(filter::linear, mip_filter::linear, address::clamp_to_edge);
        return texture.sample(linearSampler, in.uv);
    }

    // 仮想カメラに渡す形（sRGB・不透明）にする
    fragment float4 minamo_output(MinamoVertex in [[stage_in]], texture2d<float> texture [[texture(0)]]) {
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        float4 c = texture.sample(smooth, in.uv);
        return float4(minamo_encode(c.rgb), 1.0);
    }

    // テスト映像：カラーバーと、左右に動く白い帯
    fragment float4 minamo_test_pattern(MinamoVertex in [[stage_in]], constant float &time [[buffer(0)]]) {
        const float3 bars[7] = {
            float3(0.75, 0.75, 0.75), float3(0.75, 0.75, 0.0), float3(0.0, 0.75, 0.75), float3(0.0, 0.75, 0.0),
            float3(0.75, 0.0, 0.75), float3(0.75, 0.0, 0.0), float3(0.0, 0.0, 0.75)
        };
        float3 c = bars[min(int(in.uv.x * 7.0), 6)];
        if (in.uv.y > 0.75) {
            float center = 0.5 + 0.45 * sin(time * 2.0);
            c = abs(in.uv.x - center) < 0.04 ? float3(1.0) : float3(0.06);
        }
        return float4(c, 1.0);
    }
    """
}
