import Foundation

/// What was read from the comments at the top of a filter file. See docs/filters.md for the format.
public struct FilterDefinition: Equatable, Sendable {
    public struct Parameter: Equatable, Identifiable, Sendable {
        public var name: String
        public var label: String
        public var minimum: Double
        public var maximum: Double
        public var defaultValue: Double

        public var id: String { name }

        public init(name: String, label: String, minimum: Double, maximum: Double, defaultValue: Double) {
            self.name = name
            self.label = label
            self.minimum = minimum
            self.maximum = maximum
            self.defaultValue = defaultValue
        }

        /// Clamps the saved value to the range, or returns the default if there is none.
        public func value(in values: [String: Double]) -> Double {
            guard let value = values[name], value.isFinite else { return defaultValue }
            return min(max(value, minimum), maximum)
        }
    }

    /// The second and later inputs. Filters read their colors with `in.name(uv)`
    public struct Input: Equatable, Identifiable, Sendable {
        public var name: String
        public var label: String

        public var id: String { name }

        public init(name: String, label: String) {
            self.name = name
            self.label = label
        }
    }

    public static let maximumInputs = 4

    public enum Pixels: Equatable, Sendable {
        case pixels(Double)
        /// The value of the given `@param`
        case parameter(String)
    }

    /// An upper limit, so that a large margin doesn't slow down rendering
    public static let maximumPadding = 256

    /// Draws a picture of its own instead of changing one. Used as a source
    public var isSource = false

    /// The name to show. nil if not specified
    public var name: String?
    /// A short description of what the filter does. nil if not specified
    public var about: String?
    /// The section of the add menu it belongs to. nil if not specified
    public var category: String?
    /// Values used instead of the defaults for the sample in the add menu
    public var sampleValues: [String: Double] = [:]
    public var parameters: [Parameter] = []
    public var inputs: [Input] = []
    public var padding: Pixels = .pixels(0)
    /// Extends enough for the image to turn in any direction
    public var fitsTurns = false
    /// An upper limit for images that turn
    public static let maximumTurnPadding = 1024
    /// Reads what the filter itself drew one frame ago
    public var usesPrevious = false
    /// Reads how far each point is from the outline
    public var usesDistance = false
    /// The longest distance from the outline that is measured
    public static let maximumDistance = 150
    /// Returns only what goes behind the original. Each node can choose whether to overlay the original
    public var drawsBehind = false

    /// How thick the image is after this filter. nil leaves the thickness as it was
    public var depth: Pixels?
    /// The radius of the rounded edges of an image with a thickness. nil leaves it as it was
    public var round: Pixels?

    public init() {}

    /// The thickness in pixels. nil leaves it as it was
    public func depthPixels(values: [String: Double]) -> Double? { pixels(depth, values: values) }

    /// The radius of the edges in pixels. nil leaves it as it was
    public func roundPixels(values: [String: Double]) -> Double? { pixels(round, values: values) }

    private func pixels(_ amount: Pixels?, values: [String: Double]) -> Double? {
        switch amount {
        case .pixels(let pixels): pixels
        case .parameter(let name): max(parameters.first { $0.name == name }?.value(in: values) ?? 0, 0)
        case nil: nil
        }
    }

    /// - Parameter size: The size of the image the filter applies to
    public func paddingPixels(values: [String: Double], size: CGSize) -> Int {
        if fitsTurns {
            // A little more than the diagonal, because perspective enlarges the near side
            let length = hypot(size.width, size.height) * 1.25
            return min(Int(((length - min(size.width, size.height)) / 2).rounded(.up)), Self.maximumTurnPadding)
        }
        let raw: Double
        switch padding {
        case .pixels(let pixels): raw = pixels
        case .parameter(let name):
            raw = parameters.first { $0.name == name }?.value(in: values) ?? 0
        }
        return min(max(Int(raw.rounded(.up)), 0), Self.maximumPadding)
    }

    public struct ParseError: Error, Equatable, LocalizedError {
        public var line: Int
        public var message: String
        public var errorDescription: String? { "\(line)行目: \(message)" }
    }

    public static func parse(_ text: String) throws -> FilterDefinition {
        var definition = FilterDefinition()
        var sourceLine = 0, imageDirectives: [(name: String, line: Int)] = []
        var paddingLine = 0, previousInputLine = 0, distanceInputLine = 0, behindLine = 0, depthLine = 0, roundLine = 0, sampleLines: [String: Int] = [:]
        for (index, rawLine) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let line = index + 1
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("//") else { continue }
            let body = trimmed.drop { $0 == "/" }.trimmingCharacters(in: .whitespaces)
            if let name = imageDirectiveNames.first(where: { directive($0, in: body) != nil }) { imageDirectives.append((name, line)) }

            if let rest = directive("@name", in: body) {
                guard let match = rest.wholeMatch(of: /"([^"]*\S[^"]*)"/) else {
                    throw ParseError(line: line, message: #"@name は「@name "名前"」の形で書いてください"#)
                }
                guard definition.name == nil else {
                    throw ParseError(line: line, message: "@name が2回書かれています")
                }
                definition.name = String(match.1)
            } else if let rest = directive("@about", in: body) {
                guard let match = rest.wholeMatch(of: /"([^"]*\S[^"]*)"/) else {
                    throw ParseError(line: line, message: #"@about は「@about "説明"」の形で書いてください"#)
                }
                guard definition.about == nil else {
                    throw ParseError(line: line, message: "@about が2回書かれています")
                }
                definition.about = String(match.1)
            } else if let rest = directive("@category", in: body) {
                guard let match = rest.wholeMatch(of: /"([^"]*\S[^"]*)"/) else {
                    throw ParseError(line: line, message: #"@category は「@category "分類"」の形で書いてください"#)
                }
                guard definition.category == nil else {
                    throw ParseError(line: line, message: "@category が2回書かれています")
                }
                definition.category = String(match.1)
            } else if let rest = directive("@sample", in: body) {
                guard let match = rest.wholeMatch(of: /(\S+)\s+(\S+)/), let value = Double(match.2), value.isFinite else {
                    throw ParseError(line: line, message: "@sample は「@sample 名前 値」の形で書いてください")
                }
                definition.sampleValues[String(match.1)] = value
                sampleLines[String(match.1)] = line
            } else if let rest = directive("@param", in: body) {
                let parameter = try parseParameter(rest, line: line)
                if definition.parameters.contains(where: { $0.name == parameter.name }) {
                    throw ParseError(line: line, message: "@param \(parameter.name) が2回書かれています")
                }
                definition.parameters.append(parameter)
            } else if let rest = directive("@input", in: body) {
                let input = try parseInput(rest, line: line)
                if definition.inputs.contains(where: { $0.name == input.name }) {
                    throw ParseError(line: line, message: "@input \(input.name) が2回書かれています")
                }
                guard definition.inputs.count < maximumInputs else {
                    throw ParseError(line: line, message: "@input は\(maximumInputs)つまでです")
                }
                definition.inputs.append(input)
                if input.name == "previous" { previousInputLine = line }
                if input.name == "distance" { distanceInputLine = line }
            } else if directive("@source", in: body) != nil {
                definition.isSource = true
                sourceLine = line
            } else if directive("@previous", in: body) != nil {
                definition.usesPrevious = true
            } else if directive("@distance", in: body) != nil {
                definition.usesDistance = true
            } else if directive("@behind", in: body) != nil {
                definition.drawsBehind = true
                behindLine = line
            } else if let rest = directive("@padding", in: body) {
                definition.padding = try parsePixels(rest, of: "@padding", line: line)
                paddingLine = line
            } else if let rest = directive("@depth", in: body) {
                definition.depth = try parsePixels(rest, of: "@depth", line: line)
                depthLine = line
            } else if let rest = directive("@round", in: body) {
                definition.round = try parsePixels(rest, of: "@round", line: line)
                roundLine = line
            }
        }
        if definition.isSource, let other = imageDirectives.first {
            throw ParseError(line: max(sourceLine, other.line), message: "@source は元の絵がないので、\(other.name) と一緒に使えません")
        }
        if definition.padding == .parameter("diagonal"), !definition.parameters.contains(where: { $0.name == "diagonal" }) {
            definition.padding = .pixels(0)
            definition.fitsTurns = true
        }
        if case .parameter(let name) = definition.padding,
           !definition.parameters.contains(where: { $0.name == name }) {
            throw ParseError(line: paddingLine, message: "@padding の \(name) に当たる @param がありません")
        }
        for (directive, amount, line) in [("@depth", definition.depth, depthLine), ("@round", definition.round, roundLine)] {
            if case .parameter(let name) = amount, !definition.parameters.contains(where: { $0.name == name }) {
                throw ParseError(line: line, message: "\(directive) の \(name) に当たる @param がありません")
            }
        }
        for (name, line) in sampleLines.sorted(by: { $0.value < $1.value }) where !definition.parameters.contains(where: { $0.name == name }) {
            throw ParseError(line: line, message: "@sample の \(name) に当たる @param がありません")
        }
        // Existing filters with an input of this name keep working unless they declare @previous
        if definition.usesPrevious, previousInputLine > 0 {
            throw ParseError(line: previousInputLine, message: "@previous を使うときは、@input に previous という名前を付けられません")
        }
        if definition.usesDistance, distanceInputLine > 0 {
            throw ParseError(line: distanceInputLine, message: "@distance を使うときは、@input に distance という名前を付けられません")
        }
        // It would be unclear whether the previous image includes the overlaid original
        if definition.drawsBehind, definition.usesPrevious {
            throw ParseError(line: behindLine, message: "@behind と @previous は一緒に使えません")
        }
        return definition
    }

    /// Directives about the image that a filter applies to
    private static let imageDirectiveNames = ["@input", "@padding", "@behind", "@distance", "@depth", "@round"]

    /// Rewrites `@name`, or adds it at the top if missing.
    static func settingName(_ name: String, in text: String) -> String {
        let declaration = "// @name \"\(name.replacing("\"", with: ""))\""
        var lines = text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).map(String.init)
        let index = lines.firstIndex { line in
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("//") else { return false }
            return directive("@name", in: trimmed.drop { $0 == "/" }.trimmingCharacters(in: .whitespaces)) != nil
        }
        if let index { lines[index] = declaration } else { lines.insert(declaration, at: 0) }
        return lines.joined(separator: "\n")
    }

    private static func directive(_ name: String, in body: String) -> String? {
        guard body.hasPrefix(name) else { return nil }
        let rest = body.dropFirst(name.count)
        guard rest.isEmpty || rest.first!.isWhitespace else { return nil }
        return rest.trimmingCharacters(in: .whitespaces)
    }

    /// A number of pixels, or the name of a parameter
    private static func parsePixels(_ text: String, of directive: String, line: Int) throws -> Pixels {
        let word = text.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        if let pixels = Double(word), pixels.isFinite, pixels >= 0 { return .pixels(pixels) }
        guard isIdentifier(word) else {
            throw ParseError(line: line, message: "\(directive) には、0以上の数か @param の名前を書いてください")
        }
        return .parameter(word)
    }

    private static func parseParameter(_ text: String, line: Int) throws -> Parameter {
        let usage = #"@param は「@param 名前 "ラベル" 最小 最大 初期値」の形で書いてください"#
        guard let match = text.wholeMatch(of: /(\S+)\s+"([^"]*)"\s+(\S+)\s+(\S+)\s+(\S+)/) else {
            throw ParseError(line: line, message: usage)
        }
        let name = try checkedName(match.1, line: line)
        guard let minimum = Double(match.3), let maximum = Double(match.4), let value = Double(match.5),
              minimum.isFinite, maximum.isFinite, value.isFinite else {
            throw ParseError(line: line, message: usage)
        }
        guard minimum < maximum else {
            throw ParseError(line: line, message: "最小は最大より小さくしてください")
        }
        guard (minimum...maximum).contains(value) else {
            throw ParseError(line: line, message: "初期値は最小と最大の間にしてください")
        }
        return Parameter(name: name, label: String(match.2), minimum: minimum, maximum: maximum, defaultValue: value)
    }

    private static func parseInput(_ text: String, line: Int) throws -> Input {
        guard let match = text.wholeMatch(of: /(\S+)\s+"([^"]*)"/) else {
            throw ParseError(line: line, message: #"@input は「@input 名前 "ラベル"」の形で書いてください"#)
        }
        let name = try checkedName(match.1, line: line)
        guard !["source", "size", "time"].contains(name) else {
            throw ParseError(line: line, message: "\(name) は予約されているので、別の名前にしてください")
        }
        return Input(name: name, label: String(match.2))
    }

    private static func checkedName(_ text: Substring, line: Int) throws -> String {
        let name = String(text)
        guard isIdentifier(name) else {
            throw ParseError(line: line, message: "\(name) は名前に使えません。英字で始まる英数字と _ だけにしてください")
        }
        guard !reservedNames.contains(name) else {
            throw ParseError(line: line, message: "\(name) は予約されているので、別の名前にしてください")
        }
        return name
    }

    private static let reservedNames: Set<String> = [
        "filter", "uv", "in",
        // Reserved words in Metal (C++)
        "alignas", "alignof", "asm", "auto", "bool", "break", "case", "catch", "char", "class", "const", "constant",
        "constexpr", "continue", "decltype", "default", "delete", "device", "do", "double", "else", "enum", "explicit",
        "extern", "false", "float", "for", "fragment", "friend", "goto", "half", "if", "inline", "int", "kernel", "long",
        "mutable", "namespace", "new", "noexcept", "nullptr", "operator", "private", "protected", "public", "register",
        "return", "short", "signed", "sizeof", "static", "struct", "switch", "template", "this", "thread", "threadgroup",
        "throw", "true", "try", "typedef", "typename", "union", "unsigned", "using", "vertex", "virtual", "void",
        "volatile", "while",
    ]

    private static func isIdentifier(_ text: String) -> Bool {
        text.wholeMatch(of: /[A-Za-z][A-Za-z0-9_]*/) != nil
    }
}
