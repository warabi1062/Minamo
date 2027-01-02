import Foundation
import Metal
import Testing
@testable import MinamoCore

struct FilterDefinitionTests {
    @Test func readsDistance() throws {
        #expect(try FilterDefinition.parse("// @distance").usesDistance)
        #expect(try !FilterDefinition.parse("").usesDistance)
        #expect(throws: FilterDefinition.ParseError.self) { try FilterDefinition.parse("// @distance\n// @input distance \"a\"") }
    }

    @Test func readsThicknessAndPaddingForTurns() throws {
        let definition = try FilterDefinition.parse("// @depth thick\n// @param thick \"a\" 0 100 40\n// @padding diagonal")
        #expect(definition.depthPixels(values: [:]) == 40 && definition.depthPixels(values: ["thick": 70]) == 70)
        // The diagonal is 500, and a quarter more makes 625
        #expect(definition.paddingPixels(values: [:], size: CGSize(width: 400, height: 300)) == 163)
        #expect(try FilterDefinition.parse("// @depth 0").depthPixels(values: [:]) == 0)
        #expect(try FilterDefinition.parse("").depthPixels(values: [:]) == nil)
        #expect(try FilterDefinition.parse("// @round 12").roundPixels(values: [:]) == 12 && definition.roundPixels(values: [:]) == nil)
        // A parameter of this name keeps its meaning
        let named = try FilterDefinition.parse("// @padding diagonal\n// @param diagonal \"a\" 0 100 40")
        #expect(named.paddingPixels(values: [:], size: CGSize(width: 400, height: 300)) == 40)
        for text in ["// @depth", "// @depth -1", "// @depth missing", "// @round missing"] {
            #expect(throws: FilterDefinition.ParseError.self) { try FilterDefinition.parse(text) }
        }
    }

    @Test func readsParametersAndPadding() throws {
        let definition = try FilterDefinition.parse("""
        // Description
        // @param strength "Strength" 0.0 1.0 0.5
        //   @param width "Width" -5 40 8
        // @padding width
        """)
        #expect(definition.parameters == [
            .init(name: "strength", label: "Strength", minimum: 0, maximum: 1, defaultValue: 0.5),
            .init(name: "width", label: "Width", minimum: -5, maximum: 40, defaultValue: 8),
        ])
        #expect(definition.paddingPixels(values: [:], size: CGSize(width: 100, height: 100)) == 8)
        #expect(definition.paddingPixels(values: ["width": 12.2], size: CGSize(width: 100, height: 100)) == 13)
        #expect(definition.paddingPixels(values: ["width": -3], size: CGSize(width: 100, height: 100)) == 0)
    }

    @Test(arguments: [
        "\n// @param a \"A\" 0 1",
        "\n// @param a A 0 1 0",
        "\n// @param 1a \"A\" 0 1 0",
        "\n// @param uv \"A\" 0 1 0",
        "\n// @param a \"A\" 1 0 0",
        "\n// @param a \"A\" 0 1 2",
        "\n// @input a",
        "\n// @input source \"A\"",
        "\n// @padding ???",
        "\n// @padding nothing",
        "// @previous\n// @behind",
    ])
    func reportsMistakesWithLineNumbers(text: String) {
        #expect { try FilterDefinition.parse(text) } throws: { ($0 as? FilterDefinition.ParseError)?.line == 2 }
    }

    @Test func paddingIsLimited() throws {
        let definition = try FilterDefinition.parse("// @padding 99999")
        #expect(definition.paddingPixels(values: [:], size: CGSize(width: 100, height: 100)) == FilterDefinition.maximumPadding)
    }

    @Test func savedValuesAreClamped() {
        let parameter = FilterDefinition.Parameter(name: "a", label: "", minimum: 0, maximum: 1, defaultValue: 0.5)
        #expect(parameter.value(in: ["a": 5]) == 1)
        #expect(parameter.value(in: [:]) == 0.5)
        #expect(parameter.value(in: ["a": .nan]) == 0.5)
    }
}

struct FilterCompilerTests {
    private let compiler = FilterCompiler(device: MTLCreateSystemDefaultDevice()!)

    @Test func helperFunctionsCanUseParameters() throws {
        _ = try compiler.compile("""
        // @param strength "Strength" 0 1 0.5
        float helper(float x) { return x * strength; }
        float4 filter(float2 uv, Input in) { return in.source(uv) * helper(in.time) + in.size.x * 0.0; }
        """)
    }

    @Test func inputsCanBeAdded() throws {
        let filter = try compiler.compile("""
        // @input mask "Mask"
        // @input other "Another"
        float4 filter(float2 uv, Input in) { return in.source(uv) * in.mask(uv).a + in.other(uv); }
        """)
        #expect(filter.definition.inputs.map(\.label) == ["Mask", "Another"])
    }

    @Test func previousImageNeedsADeclaration() throws {
        let text = "float4 filter(float2 uv, Input in) { return in.previous(uv); }"
        #expect(try compiler.compile("// @previous\n" + text).definition.usesPrevious)
        #expect(try compiler.compile("// @input mask \"Mask\"\n// @previous\n" + text).definition.usesPrevious)
        #expect { try compiler.compile(text) } throws: { ($0 as? FilterError)?.message.contains("// @previous") == true }
        // Existing filters with an input of the same name keep working
        #expect(try compiler.compile("// @input previous \"Previous\"\n" + text).definition.inputs.count == 1)
        #expect { try compiler.compile("// @input previous \"Previous\"\n// @previous\n" + text) } throws: {
            ($0 as? FilterError)?.message.hasPrefix("1行目") == true
        }
    }

    @Test func compileErrorsUseLineNumbersOfTheOriginalFile() {
        #expect {
            try compiler.compile("// @param a \"A\" 0 1 0\n// Note\nfloat4 filter(float2 uv, Input in) {\n    return nothing;\n}")
        } throws: { ($0 as? FilterError)?.message.hasPrefix("4行目: ") == true }
    }

    @Test(arguments: ["", "float4 other(float2 uv, Input in) { return 0.0; }"])
    func explainsHowToWriteAMissingFilterFunction(text: String) {
        #expect { try compiler.compile(text) } throws: { ($0 as? FilterError)?.message.contains("float4 filter") == true }
    }

    @Test(arguments: [
        "float4 filter(float2 uv, Input in) {\n    return in.source(uv);\n",
        "float4 filter(float2 uv, Input in) {\n    return in.source(uv);\n}\n}",
    ])
    func reportsUnbalancedBraces(text: String) {
        #expect { try compiler.compile(text) } throws: { ($0 as? FilterError)?.message.contains(/{ }|行目/) == true }
    }
}

struct FilterLibraryTests {
    private let folder = FileManager.default.temporaryDirectory.appending(path: "minamo-" + UUID().uuidString)
    private let device = MTLCreateSystemDefaultDevice()!

    private func write(_ text: String, _ name: String, atomically: Bool = true) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try text.write(to: folder.appending(path: name), atomically: atomically, encoding: .utf8)
    }

    private func source(_ value: String) -> String { "float4 filter(float2 uv, Input in) { return \(value); }" }

    @Test func everyBuiltInFilterCompiles() {
        let library = FilterLibrary(device: device, userFolder: folder)
        library.reloadAndWait()
        #expect(Set(library.entries.map(\.name)) == [
            "色調補正", "縁取り", "ビネット", "影", "マスク", "グリッチ", "3D化", "回転", "データモッシュ",
            "雨の窓", "霜", "シャボン膜", "液体金属", "稲妻", "光の軌跡", "水彩", "切り絵", "ステンドグラス", "ポリゴン", "等高線", "スキャン出現", "多重露光", "ブラウン管", "データ化け", "フリーズ", "走査線", "モザイク", "色相", "波打ち", "ネオン",
            "残像", "フィードバック", "色収差",
            "ぼかし", "切り抜き・角丸", "クロマキー", "シャープ", "端をなじませる", "反射", "外枠",
            "発光", "リムライト", "光の筋", "きらめき", "オーラ",
            "2色刷り", "網点", "ドット絵", "VHS", "ホログラム", "文字アート", "鉛筆画", "サーモグラフィ",
            "万華鏡", "ミラー", "タイル", "ズームブラー", "渦", "ディゾルブ", "帯ずらし",
            "集中線",
            "プラズマ", "トンネル", "光の粒", "三角形", "六角形", "立方体", "青海波", "麻の葉", "回る輪", "重なる多角形", "重なる同心円", "流れる線", "水玉",
        ])
        #expect(Set(library.entries.filter { !$0.isPattern }.map { $0.definition?.category }) == Set(FilterLibrary.categories))
        for entry in library.entries {
            #expect(entry.error == nil, "\(entry.name)")
            #expect(entry.definition?.parameters.isEmpty == false)
        }
        #expect(library.entries.map(\.id).filter { $0.contains { !$0.isASCII } } == [])
        #expect(library.entries.first { $0.id == "outline.metal" }?.definition?.padding == .parameter("width"))
    }

    @Test func keepsTheLastWorkingVersionDuringErrors() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = FilterLibrary(device: device, userFolder: folder, builtInFolder: nil)
        try write(source("in.source(uv)"), "a.metal")
        library.reloadAndWait()
        let first = try #require(library.compiled("a.metal"))

        try write(source("oops"), "a.metal")
        library.reloadAndWait()
        #expect(library.compiled("a.metal") === first)
        #expect(library.entries[0].error?.hasPrefix("1行目") == true)

        try write(source("float4(1.0)"), "a.metal")
        library.reloadAndWait()
        #expect(library.compiled("a.metal") !== first)
        #expect(library.entries[0].error == nil)

        try FileManager.default.removeItem(at: folder.appending(path: "a.metal"))
        library.reloadAndWait()
        #expect(library.entries.isEmpty)
    }

    @Test(arguments: [true, false])
    func noticesFolderChangesQuickly(atomically: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = FilterLibrary(device: device, userFolder: folder, builtInFolder: nil)
        library.start { _ in }
        try write(source("in.source(uv)"), "a.metal", atomically: atomically)
        try await waitUntil { library.compiled("a.metal") != nil }
        let first = library.compiled("a.metal")
        try write(source("float4(1.0)"), "a.metal", atomically: atomically)
        try await waitUntil { library.compiled("a.metal") !== first }
    }

    @Test func copyingForEditingMakesASeparateFile() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = FilterLibrary(device: device, userFolder: folder)
        library.reloadAndWait()
        let entry = try #require(library.entries.first), builtIn = library.entries.count
        let first = try library.copyForEditing(entry), second = try library.copyForEditing(entry)
        #expect(first != second)
        _ = try library.createNew()
        library.reloadAndWait()
        #expect(library.entries.count == builtIn + 3)
        #expect(library.entries.allSatisfy { $0.error == nil })
        #expect(library.entries.map(\.id).filter { $0.contains { !$0.isASCII } } == [])
        let names = library.entries.map(\.name)
        #expect(names.contains(entry.name + " のコピー") && names.contains(entry.name + " のコピー 2"))
        #expect(names.contains("新しいフィルター"))
    }

    @Test func importedFiltersSurviveRemovingTheOriginal() throws {
        let outside = folder.appending(path: "outside"), user = folder.appending(path: "user")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let library = FilterLibrary(device: device, userFolder: user)
        library.reloadAndWait()
        func file(_ name: String, _ text: String) throws -> URL {
            let url = outside.appending(path: name)
            try text.write(to: url, atomically: true, encoding: .utf8)
            return url
        }
        func name(_ id: String) -> String? { library.entries.first { $0.id == id }?.name }

        let red = try file("red.metal", source("float4(1, 0, 0, 1)"))
        #expect(try library.importFile(red) == "red.metal")
        // Importing it again adds nothing
        #expect(try library.importFile(red) == "red.metal")
        try FileManager.default.removeItem(at: red)
        library.reloadAndWait()
        #expect(library.compiled("red.metal") != nil)

        // A file with the same name but different contents, or the name of a built-in filter, becomes a separate one
        #expect(try library.importFile(file("red.metal", source("float4(0.5, 0, 0, 1)"))) == "red-2.metal")
        #expect(name("red.metal") == "red" && name("red-2.metal") == "red 2")
        #expect(try library.importFile(file("Shadow.metal", source("float4(0.0)"))) == "Shadow-2.metal")
        #expect(library.entries.first { $0.id == "shadow.metal" }?.isBuiltIn == true)

        // A Japanese file name is kept as the display name
        #expect(try library.importFile(file("赤い光.metal", source("float4(0.2)"))) == "imported-filter.metal")
        #expect(name("imported-filter.metal") == "赤い光")
        #expect(try library.importFile(file("青い光.metal", "// @name \"青\"\n" + source("float4(0.3)"))) == "imported-filter-2.metal")
        #expect(name("imported-filter-2.metal") == "青")
    }

    @Test func unusableFilesAreRejectedWithAReason() throws {
        let user = folder.appending(path: "user")
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = FilterLibrary(device: device, userFolder: user, builtInFolder: nil)
        func message(_ text: String) throws -> String {
            try write(text, "x.metal")
            do {
                _ = try library.importFile(folder.appending(path: "x.metal"))
                return ""
            } catch { return error.localizedDescription }
        }
        #expect(try message("kernel void blur(uint2 id [[thread_position_in_grid]]) {}").contains("用に書かれたフィルターではない"))
        #expect(try message(source("oops")).contains("1行目"))
        #expect((try? FileManager.default.contentsOfDirectory(atPath: user.path)) ?? [] == [])
    }

    @Test func readsWindowsLineEndings() throws {
        let text = "// @name \"赤\"\r\n// @param level \"Strength\" 0 1 0.5\r\n" + source("float4(level)") + "\r\n"
        let definition = try FilterCompiler(device: device).compile(text).definition
        #expect(definition.name == "赤")
        #expect(definition.parameters.map(\.name) == ["level"])
        #expect(FilterDefinition.settingName("青", in: text).hasPrefix("// @name \"青\"\n// @param"))
    }

    @Test(arguments: ["if", "void", "constant"]) func reservedWordsAreRejectedAsNames(_ word: String) {
        let error = #expect(throws: FilterDefinition.ParseError.self) {
            try FilterDefinition.parse("// @param \(word) \"a\" 0 1 0")
        }
        #expect(error?.message.contains("予約") == true)
    }

    @Test func constantsCanBeDefinedWithDefine() throws {
        _ = try FilterCompiler(device: device).compile("#define PI 3.14159\n" + source("float4(PI / 4.0)"))
    }

    @Test func fileNameIsShownWithoutAName() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = FilterLibrary(device: device, userFolder: folder, builtInFolder: nil)
        try write(source("in.source(uv)"), "plain.metal")
        try write("// @name \"Make it red\"\n" + source("in.source(uv)"), "red.metal")
        library.reloadAndWait()
        #expect(Set(library.entries.map(\.name)) == ["plain", "Make it red"])
        #expect(throws: FilterDefinition.ParseError.self) { try FilterDefinition.parse("// @name Make it red") }
        #expect(throws: FilterDefinition.ParseError.self) { try FilterDefinition.parse("// @name \"a\"\n// @name \"b\"") }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("not reflected after 5 seconds")
    }
}
