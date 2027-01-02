/// Shaders compiled at run time.
///
/// All intermediate images are linear and premultiplied, so that transparent edges get no dark or white fringes.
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

    // Converts source video to linear and premultiplied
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

    // For images drawn with CGContext. Alpha was multiplied before the color space conversion, so undo it first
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

    // Converts to what the virtual camera takes (sRGB, opaque)
    /// 1 for the solid pixels, or for the empty ones
    fragment float4 minamo_mask(MinamoVertex in [[stage_in]], texture2d<float> source [[texture(0)]],
                                constant int &wantsSolid [[buffer(0)]]) {
        bool isSolid = source.read(uint2(in.position.xy)).a >= 0.5;
        return float4(isSolid == (wantsSolid != 0) ? 1.0 : 0.0);
    }

    /// Distances between pixel centers, turned into the distance from the outline between them
    fragment float4 minamo_distance(MinamoVertex in [[stage_in]], texture2d<float> source [[texture(0)]],
                                    texture2d<float> toSolid [[texture(1)]], texture2d<float> toEmpty [[texture(2)]],
                                    constant float &limit [[buffer(0)]]) {
        uint2 position = uint2(in.position.xy);
        float a = source.read(position).a;
        float d = a >= 0.5 ? toEmpty.read(position).r : toSolid.read(position).r;
        // Right at the outline, the opacity tells where in the pixel it runs
        if (d <= 1.0) { return float4(a - 0.5); }
        d = min(d - 0.5, limit);
        return float4(a >= 0.5 ? d : -d);
    }

    fragment float4 minamo_output(MinamoVertex in [[stage_in]], texture2d<float> texture [[texture(0)]]) {
        constexpr sampler smooth(filter::linear, address::clamp_to_edge);
        float4 c = texture.sample(smooth, in.uv);
        return float4(minamo_encode(c.rgb), 1.0);
    }
    """
}
