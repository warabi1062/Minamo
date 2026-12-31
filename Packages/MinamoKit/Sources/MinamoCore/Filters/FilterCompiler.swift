import Foundation
import Metal

/// コンパイル済みのフィルター。
public final class CompiledFilter: @unchecked Sendable {
    public let definition: FilterDefinition
    let pipeline: MTLRenderPipelineState

    init(definition: FilterDefinition, pipeline: MTLRenderPipelineState) {
        self.definition = definition
        self.pipeline = pipeline
    }
}

public struct FilterError: Error, Equatable, LocalizedError, Sendable {
    /// 行番号付きの、画面に出す文
    public var message: String
    public var errorDescription: String? { message }
}

/// フィルターファイルの中身を、描画できる形にする。
public struct FilterCompiler: Sendable {
    let device: MTLDevice

    public init(device: MTLDevice) { self.device = device }

    public func compile(_ text: String) throws -> CompiledFilter {
        let definition: FilterDefinition
        do {
            definition = try FilterDefinition.parse(text)
        } catch let error as FilterDefinition.ParseError {
            throw FilterError(message: error.localizedDescription)
        }
        do {
            let library = try device.makeLibrary(source: Self.wrap(text, definition: definition), options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "minamo_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "minamo_fragment")
            descriptor.colorAttachments[0].pixelFormat = Compositor.workingFormat
            return CompiledFilter(
                definition: definition, pipeline: try device.makeRenderPipelineState(descriptor: descriptor))
        } catch {
            throw FilterError(message: Self.readable(error.localizedDescription))
        }
    }

    private static let fileName = "filter.metal"

    /// 書いた人のコードを構造体で包む。`@param` の名前を、どの関数からもそのまま使えるようにするため。
    static func wrap(_ text: String, definition: FilterDefinition) -> String {
        let members = definition.parameters.map { "    float \($0.name);" }.joined(separator: "\n")
        let assignments = definition.parameters.enumerated()
            .map { "    minamo.\($1.name) = parameters[\($0)];" }.joined(separator: "\n")
        let inputs = definition.inputs.enumerated()
        let inputMembers = inputs.map { """
                texture2d<float> minamo_input\($0);
                float4 \($1.name)(float2 uv) const { return minamo_sample(minamo_input\($0), uv); }
            """ }.joined(separator: "\n")
        var inputArguments = inputs.map { ",\n    texture2d<float> input\($0.offset) [[texture(\($0.offset + 1))]]" }.joined()
        var inputValues = inputs.map { ", input\($0.offset)" }.joined()
        var previousMembers = ""
        if definition.usesPrevious {
            inputArguments += ",\n    texture2d<float> previous [[texture(\(definition.inputs.count + 1))]]"
            inputValues += ", previous, uniforms.previousPadding"
            previousMembers = """
                texture2d<float> minamo_previous;
                float minamo_previous_padding;
                /// 1 つ前に自分が出した色。まだなければ透明
                float4 previous(float2 uv) const {
                    if (minamo_previous_padding < 0.0) { return float4(0.0); }
                    float2 position = uv * size + minamo_previous_padding;
                    return minamo_sample(minamo_previous, position / float2(minamo_previous.get_width(), minamo_previous.get_height()));
                }
            """
        }
        return """
        \(ShaderSource.common)

        static float4 minamo_sample(texture2d<float> texture, float2 uv) {
            constexpr sampler linearSampler(filter::linear, address::clamp_to_zero);
            float4 c = texture.sample(linearSampler, uv, level(0));
            if (c.a <= 0.0) { return float4(0.0); }
            return float4(minamo_encode(c.rgb / c.a), c.a);
        }

        struct Input {
            texture2d<float> minamo_texture;
            /// ソースの大きさ（ピクセル）
            float2 size;
            /// 経過時間（秒）
            float time;

            /// ソースの色。色もアルファも 0〜1 で、色にアルファは掛かっていない。
            /// 範囲の外は透明になる。
            float4 source(float2 uv) const { return minamo_sample(minamo_texture, uv); }
        \(inputMembers)
        \(previousMembers)
        };

        struct MinamoFilter {
        \(members)
        #line 1 "\(fileName)"
        \(text)
        };
        #line 1 "minamo"

        struct MinamoUniforms { float2 size; float padding; float time; float previousPadding; float overlaysOriginal; };

        fragment float4 minamo_fragment(MinamoVertex vertexOut [[stage_in]],
                                        constant MinamoUniforms &uniforms [[buffer(0)]],
                                        constant float *parameters [[buffer(1)]],
                                        texture2d<float> texture [[texture(0)]]\(inputArguments)) {
            Input input = { texture, uniforms.size, uniforms.time\(inputValues) };
            MinamoFilter minamo;
        \(assignments)
            float2 uv = (vertexOut.position.xy - uniforms.padding) / uniforms.size;
            float4 c = minamo.filter(uv, input);
            if (any(isnan(c)) || any(isinf(c))) { return float4(0.0); }
            \(definition.drawsBehind ? overlay : "")
            float a = saturate(c.a);
            // 16 ビット小数に切り捨てられても、色を変えないフィルターなら元の値に戻るように、最小の桁の半分より小さく足しておく
            return float4(minamo_decode(saturate(c.rgb)) * a, a) * (1.0 + 1.0 / 8192.0);
        }
        """
    }

    /// `@behind` のフィルターが返したものの上に、元の絵を重ねる
    private static let overlay = """
        if (uniforms.overlaysOriginal > 0.0) {
                c = saturate(c);
                float4 original = input.source(uv);
                float behind = c.a * (1.0 - original.a);
                float total = original.a + behind;
                c = total > 0.0 ? float4((original.rgb * original.a + c.rgb * behind) / total, total) : float4(0.0);
            }
        """

    /// Metal のエラー文から、書いた人のファイルの行だけを読みやすく取り出す。
    static func readable(_ description: String) -> String {
        var lines: [String] = []
        for match in description.matches(of: /filter\.metal:(\d+):\d+: (error|warning): ([^\n]+)/)
        where match.2 == "error" {
            let hint = match.3.contains("no member named 'previous'") ? "（in.previous を使うには、// @previous と書いてください）" : ""
            lines.append("\(match.1)行目: \(match.3)\(hint)")
        }
        if !lines.isEmpty { return lines.joined(separator: "\n") }
        if description.contains("no member named 'filter'") || description.contains("no matching member function") {
            return "float4 filter(float2 uv, Input in) が見つかりません"
        }
        // 閉じ忘れると、包んでいる側のコードでエラーになる
        if description.contains("minamo:") { return "{ } の対応が取れていません。閉じ忘れや余分な } がないか確かめてください" }
        return description
    }
}
