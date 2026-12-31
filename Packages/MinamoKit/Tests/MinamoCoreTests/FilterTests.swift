import Foundation
import Metal
import Testing
@testable import MinamoCore

struct FilterDefinitionTests {
    @Test func 設定項目と余白を読む() throws {
        let definition = try FilterDefinition.parse("""
        // 説明
        // @param strength "強さ" 0.0 1.0 0.5
        //   @param width "太さ" -5 40 8
        // @padding width
        """)
        #expect(definition.parameters == [
            .init(name: "strength", label: "強さ", minimum: 0, maximum: 1, defaultValue: 0.5),
            .init(name: "width", label: "太さ", minimum: -5, maximum: 40, defaultValue: 8),
        ])
        #expect(definition.paddingPixels(values: [:]) == 8)
        #expect(definition.paddingPixels(values: ["width": 12.2]) == 13)
        #expect(definition.paddingPixels(values: ["width": -3]) == 0)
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
    func 書き間違いは行番号付きで知らせる(text: String) {
        #expect { try FilterDefinition.parse(text) } throws: { ($0 as? FilterDefinition.ParseError)?.line == 2 }
    }

    @Test func 余白には上限がある() throws {
        let definition = try FilterDefinition.parse("// @padding 99999")
        #expect(definition.paddingPixels(values: [:]) == FilterDefinition.maximumPadding)
    }

    @Test func 保存値は範囲に収める() {
        let parameter = FilterDefinition.Parameter(name: "a", label: "", minimum: 0, maximum: 1, defaultValue: 0.5)
        #expect(parameter.value(in: ["a": 5]) == 1)
        #expect(parameter.value(in: [:]) == 0.5)
        #expect(parameter.value(in: ["a": .nan]) == 0.5)
    }
}

struct FilterCompilerTests {
    private let compiler = FilterCompiler(device: MTLCreateSystemDefaultDevice()!)

    @Test func 足した関数からも設定項目を使える() throws {
        _ = try compiler.compile("""
        // @param strength "強さ" 0 1 0.5
        float helper(float x) { return x * strength; }
        float4 filter(float2 uv, Input in) { return in.source(uv) * helper(in.time) + in.size.x * 0.0; }
        """)
    }

    @Test func 入力を増やせる() throws {
        let filter = try compiler.compile("""
        // @input mask "マスク"
        // @input other "もう1枚"
        float4 filter(float2 uv, Input in) { return in.source(uv) * in.mask(uv).a + in.other(uv); }
        """)
        #expect(filter.definition.inputs.map(\.label) == ["マスク", "もう1枚"])
    }

    @Test func 前の絵は宣言したときだけ読める() throws {
        let text = "float4 filter(float2 uv, Input in) { return in.previous(uv); }"
        #expect(try compiler.compile("// @previous\n" + text).definition.usesPrevious)
        #expect(try compiler.compile("// @input mask \"マスク\"\n// @previous\n" + text).definition.usesPrevious)
        #expect { try compiler.compile(text) } throws: { ($0 as? FilterError)?.message.contains("// @previous") == true }
        // 同じ名前の入力を使っている今までのフィルターは、そのまま動く
        #expect(try compiler.compile("// @input previous \"前\"\n" + text).definition.inputs.count == 1)
        #expect { try compiler.compile("// @input previous \"前\"\n// @previous\n" + text) } throws: {
            ($0 as? FilterError)?.message.hasPrefix("1行目") == true
        }
    }

    @Test func コンパイルエラーは元のファイルの行番号で知らせる() {
        #expect {
            try compiler.compile("// @param a \"A\" 0 1 0\n// メモ\nfloat4 filter(float2 uv, Input in) {\n    return nothing;\n}")
        } throws: { ($0 as? FilterError)?.message.hasPrefix("4行目: ") == true }
    }

    @Test(arguments: ["", "float4 other(float2 uv, Input in) { return 0.0; }"])
    func filterがなければ書き方を知らせる(text: String) {
        #expect { try compiler.compile(text) } throws: { ($0 as? FilterError)?.message.contains("float4 filter") == true }
    }

    @Test(arguments: [
        "float4 filter(float2 uv, Input in) {\n    return in.source(uv);\n",
        "float4 filter(float2 uv, Input in) {\n    return in.source(uv);\n}\n}",
    ])
    func 括弧の過不足を知らせる(text: String) {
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

    @Test func 同梱の見本はすべて使える() {
        let library = FilterLibrary(device: device, userFolder: folder)
        library.reloadAndWait()
        #expect(Set(library.entries.map(\.name)) == [
            "色調補正", "縁取り", "ビネット", "影", "マスク", "グリッチ", "走査線", "モザイク", "色相", "波打ち", "ネオン",
            "残像", "フィードバック", "色収差",
            "ぼかし", "切り抜き・角丸", "クロマキー", "シャープ", "端をなじませる", "反射", "外枠",
            "発光", "リムライト", "光の筋", "きらめき", "オーラ",
            "2色刷り", "網点", "ドット絵", "VHS", "ホログラム", "文字アート", "鉛筆画", "サーモグラフィ",
            "万華鏡", "ミラー", "タイル", "ズームブラー", "渦", "ディゾルブ", "帯ずらし",
            "プラズマ", "集中線", "トンネル", "光の粒",
        ])
        #expect(Set(library.entries.map { $0.definition?.category }) == Set(FilterLibrary.categories))
        for entry in library.entries {
            #expect(entry.error == nil, "\(entry.name)")
            #expect(entry.definition?.parameters.isEmpty == false)
        }
        #expect(library.entries.map(\.id).filter { $0.contains { !$0.isASCII } } == [])
        #expect(library.entries.first { $0.id == "outline.metal" }?.definition?.padding == .parameter("width"))
    }

    @Test func エラーの間は直前の版で動き続ける() throws {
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
    func フォルダの変更にすぐ気づく(atomically: Bool) async throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = FilterLibrary(device: device, userFolder: folder, builtInFolder: nil)
        library.start { _ in }
        try write(source("in.source(uv)"), "a.metal", atomically: atomically)
        try await waitUntil { library.compiled("a.metal") != nil }
        let first = library.compiled("a.metal")
        try write(source("float4(1.0)"), "a.metal", atomically: atomically)
        try await waitUntil { library.compiled("a.metal") !== first }
    }

    @Test func コピーして編集すると別のファイルになる() throws {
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

    @Test func 取り込むとコピーされ元を消しても使える() throws {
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
        // もう一度取り込んでも増えない
        #expect(try library.importFile(red) == "red.metal")
        try FileManager.default.removeItem(at: red)
        library.reloadAndWait()
        #expect(library.compiled("red.metal") != nil)

        // 中身の違う同じ名前のファイルと、同梱と同じ名前のファイルは、別のものになる
        #expect(try library.importFile(file("red.metal", source("float4(0.5, 0, 0, 1)"))) == "red-2.metal")
        #expect(name("red.metal") == "red" && name("red-2.metal") == "red 2")
        #expect(try library.importFile(file("Shadow.metal", source("float4(0.0)"))) == "Shadow-2.metal")
        #expect(library.entries.first { $0.id == "shadow.metal" }?.isBuiltIn == true)

        // 日本語のファイル名は、画面の名前に残す
        #expect(try library.importFile(file("赤い光.metal", source("float4(0.2)"))) == "imported-filter.metal")
        #expect(name("imported-filter.metal") == "赤い光")
        #expect(try library.importFile(file("青い光.metal", "// @name \"青\"\n" + source("float4(0.3)"))) == "imported-filter-2.metal")
        #expect(name("imported-filter-2.metal") == "青")
    }

    @Test func 使えないファイルは理由を知らせて取り込まない() throws {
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

    @Test func Windowsの改行でも読める() throws {
        let text = "// @name \"赤\"\r\n// @param level \"強さ\" 0 1 0.5\r\n" + source("float4(level)") + "\r\n"
        let definition = try FilterCompiler(device: device).compile(text).definition
        #expect(definition.name == "赤")
        #expect(definition.parameters.map(\.name) == ["level"])
        #expect(FilterDefinition.settingName("青", in: text).hasPrefix("// @name \"青\"\n// @param"))
    }

    @Test(arguments: ["if", "void", "constant"]) func 予約語は名前に使えないと知らせる(_ word: String) {
        let error = #expect(throws: FilterDefinition.ParseError.self) {
            try FilterDefinition.parse("// @param \(word) \"a\" 0 1 0")
        }
        #expect(error?.message.contains("予約") == true)
    }

    @Test func 定数はdefineで書ける() throws {
        _ = try FilterCompiler(device: device).compile("#define PI 3.14159\n" + source("float4(PI / 4.0)"))
    }

    @Test func 名前を書かなければファイル名が出る() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let library = FilterLibrary(device: device, userFolder: folder, builtInFolder: nil)
        try write(source("in.source(uv)"), "plain.metal")
        try write("// @name \"赤くする\"\n" + source("in.source(uv)"), "red.metal")
        library.reloadAndWait()
        #expect(Set(library.entries.map(\.name)) == ["plain", "赤くする"])
        #expect(throws: FilterDefinition.ParseError.self) { try FilterDefinition.parse("// @name 赤くする") }
        #expect(throws: FilterDefinition.ParseError.self) { try FilterDefinition.parse("// @name \"a\"\n// @name \"b\"") }
    }

    private func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<100 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(50))
        }
        Issue.record("5秒待っても反映されない")
    }
}
