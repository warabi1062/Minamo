import Foundation
import Metal

/// A compiled filter.
public final class CompiledFilter: @unchecked Sendable {
    public let definition: FilterDefinition
    let pipeline: MTLRenderPipelineState

    init(definition: FilterDefinition, pipeline: MTLRenderPipelineState) {
        self.definition = definition
        self.pipeline = pipeline
    }
}

public struct FilterError: Error, Equatable, LocalizedError, Sendable {
    /// The text to show, with line numbers
    public var message: String
    public var errorDescription: String? { message }
}

/// Turns the contents of a filter file into something that can be rendered.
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

    /// Wraps the author's code in a struct, so that `@param` names can be used directly in any function.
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
                /// The color this filter output one frame ago. Transparent if there is none yet
                float4 previous(float2 uv) const {
                    if (minamo_previous_padding < 0.0) { return float4(0.0); }
                    float2 position = uv * size + minamo_previous_padding;
                    return minamo_sample(minamo_previous, position / float2(minamo_previous.get_width(), minamo_previous.get_height()));
                }
            """
        }
        var distanceMembers = ""
        if definition.usesDistance {
            let index = definition.inputs.count + (definition.usesPrevious ? 2 : 1)
            inputArguments += ",\n    texture2d<float> distances [[texture(\(index))]]"
            inputValues += ", distances"
            distanceMembers = """
                texture2d<float> minamo_distances;
                /// How far the point is from the outline, in pixels. Positive inside and negative outside.
                /// Distances longer than \(FilterDefinition.maximumDistance) are returned as \(FilterDefinition.maximumDistance)
                float distance(float2 uv) const {
                    constexpr sampler linearSampler(filter::linear, address::clamp_to_edge);
                    // The edges of the source are part of the outline
                    float2 border = (0.5 - abs(uv - 0.5)) * size;
                    float away = length(min(border, 0.0));
                    float d = minamo_distances.sample(linearSampler, uv, level(0)).r;
                    return away > 0.0 ? min(d, 0.0) - away : min(d, min(border.x, border.y));
                }
            """
        }
        // A pattern has no image to read
        let sourceMember = definition.isSource ? "" : """
                /// The color of the source. Color and alpha are 0 to 1, and the color is not premultiplied.
                /// Transparent outside the source.
                float4 source(float2 uv) const { return minamo_sample(minamo_texture, uv); }
            """
        // Filters written before these existed may have an input of the same name
        func member(_ name: String) -> String { definition.inputs.contains { $0.name == name } ? "minamo_\(name)" : name }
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
            /// The size of the source, in pixels
            float2 size;
            /// Elapsed time, in seconds
            float time;
            /// How thick the source is, in pixels. 0 if it is flat
            float \(member("depth"));
            /// The radius of its rounded edges, in pixels. 0 if they are sharp
            float \(member("round"));

        \(sourceMember)
        \(inputMembers)
        \(previousMembers)
        \(distanceMembers)
        };

        struct MinamoFilter {
        \(members)
        #line 1 "\(fileName)"
        \(text)
        };
        #line 1 "minamo"

        struct MinamoUniforms { float2 size; float padding; float time; float previousPadding; float overlaysOriginal; float depth; float round; };

        fragment float4 minamo_fragment(MinamoVertex vertexOut [[stage_in]],
                                        constant MinamoUniforms &uniforms [[buffer(0)]],
                                        constant float *parameters [[buffer(1)]],
                                        texture2d<float> texture [[texture(0)]]\(inputArguments)) {
            Input input = { texture, uniforms.size, uniforms.time, uniforms.depth, uniforms.round\(inputValues) };
            MinamoFilter minamo;
        \(assignments)
            float2 uv = (vertexOut.position.xy - uniforms.padding) / uniforms.size;
            float4 c = minamo.filter(uv, input);
            if (any(isnan(c)) || any(isinf(c))) { return float4(0.0); }
            \(definition.drawsBehind ? overlay : "")
            float a = saturate(c.a);
            // Add less than half of the smallest digit, so that truncation to 16-bit floats still gives back the original value for filters that don't change colors
            return float4(minamo_decode(saturate(c.rgb)) * a, a) * (1.0 + 1.0 / 8192.0);
        }
        """
    }

    /// Draws the original over what a `@behind` filter returned
    private static let overlay = """
        if (uniforms.overlaysOriginal > 0.0) {
                c = saturate(c);
                float4 original = input.source(uv);
                float behind = c.a * (1.0 - original.a);
                float total = original.a + behind;
                c = total > 0.0 ? float4((original.rgb * original.a + c.rgb * behind) / total, total) : float4(0.0);
            }
        """

    /// Extracts only the lines about the author's file from a Metal error, in readable form.
    static func readable(_ description: String) -> String {
        var lines: [String] = []
        for match in description.matches(of: /filter\.metal:(\d+):\d+: (error|warning): ([^\n]+)/)
        where match.2 == "error" {
            let hint = match.3.contains("no member named 'previous'") ? "（in.previous を使うには、// @previous と書いてください）"
                : match.3.contains("no member named 'source'") ? "（// @source と書いた模様には元の絵がないので、in.source は使えません）" : ""
            lines.append("\(match.1)行目: \(match.3)\(hint)")
        }
        if !lines.isEmpty { return lines.joined(separator: "\n") }
        if description.contains("no member named 'filter'") || description.contains("no matching member function") {
            return "float4 filter(float2 uv, Input in) が見つかりません"
        }
        // A missing brace causes an error in the wrapping code instead
        if description.contains("minamo:") { return "{ } の対応が取れていません。閉じ忘れや余分な } がないか確かめてください" }
        return description
    }
}
