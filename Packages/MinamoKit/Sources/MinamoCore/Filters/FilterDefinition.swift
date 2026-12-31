import Foundation

/// フィルターファイルの先頭コメントから読み取った内容。書式は docs/filters.md を参照。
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

        /// 保存されている値を範囲内に収める。なければ初期値。
        public func value(in values: [String: Double]) -> Double {
            guard let value = values[name], value.isFinite else { return defaultValue }
            return min(max(value, minimum), maximum)
        }
    }

    /// 2 本目以降の入力。フィルターの中では `in.名前(uv)` で色を読む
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

    public enum Padding: Equatable, Sendable {
        case pixels(Double)
        /// 指定した `@param` の値と同じだけ広げる
        case parameter(String)
    }

    /// 広げすぎて描画が重くなるのを防ぐ上限
    public static let maximumPadding = 256

    /// 画面に出す名前。書かれていなければ nil
    public var name: String?
    /// 何をするフィルターかの短い説明。書かれていなければ nil
    public var about: String?
    /// 追加の一覧で、どの見出しの下に出すか。書かれていなければ nil
    public var category: String?
    /// 追加の一覧に出す見本で、初期値の代わりに使う値
    public var sampleValues: [String: Double] = [:]
    public var parameters: [Parameter] = []
    public var inputs: [Input] = []
    public var padding: Padding = .pixels(0)
    /// 1 つ前のフレームで自分が出した絵を読む
    public var usesPrevious = false
    /// 元の絵の後ろに敷くものだけを返す。元の絵を重ねるかどうかは、ノードごとに選べる
    public var drawsBehind = false

    public init() {}

    public func paddingPixels(values: [String: Double]) -> Int {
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
        var paddingLine = 0, previousInputLine = 0, behindLine = 0, sampleLines: [String: Int] = [:]
        for (index, rawLine) in text.split(omittingEmptySubsequences: false, whereSeparator: \.isNewline).enumerated() {
            let line = index + 1
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("//") else { continue }
            let body = trimmed.drop { $0 == "/" }.trimmingCharacters(in: .whitespaces)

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
            } else if directive("@previous", in: body) != nil {
                definition.usesPrevious = true
            } else if directive("@behind", in: body) != nil {
                definition.drawsBehind = true
                behindLine = line
            } else if let rest = directive("@padding", in: body) {
                let word = rest.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
                if let pixels = Double(word), pixels.isFinite, pixels >= 0 {
                    definition.padding = .pixels(pixels)
                } else if isIdentifier(word) {
                    definition.padding = .parameter(word)
                } else {
                    throw ParseError(line: line, message: "@padding には、0以上の数か @param の名前を書いてください")
                }
                paddingLine = line
            }
        }
        if case .parameter(let name) = definition.padding,
           !definition.parameters.contains(where: { $0.name == name }) {
            throw ParseError(line: paddingLine, message: "@padding の \(name) に当たる @param がありません")
        }
        for (name, line) in sampleLines.sorted(by: { $0.value < $1.value }) where !definition.parameters.contains(where: { $0.name == name }) {
            throw ParseError(line: line, message: "@sample の \(name) に当たる @param がありません")
        }
        // この名前の入力を使っている今までのフィルターは、@previous を書かない限りそのまま動く
        if definition.usesPrevious, previousInputLine > 0 {
            throw ParseError(line: previousInputLine, message: "@previous を使うときは、@input に previous という名前を付けられません")
        }
        // 前の絵が、返したものなのか、元の絵を重ねたものなのかがあいまいになる
        if definition.drawsBehind, definition.usesPrevious {
            throw ParseError(line: behindLine, message: "@behind と @previous は一緒に使えません")
        }
        return definition
    }

    /// `@name` を書き換える。なければ先頭に足す。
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
        // Metal（C++）の予約語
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
