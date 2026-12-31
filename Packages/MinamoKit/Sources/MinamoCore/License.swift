import Foundation

/// アプリに含めている、外部のソフトウェアのライセンス。
public struct License: Identifiable, Sendable {
    public let name: String
    /// 何に使っているか
    public let usage: String
    public let page: URL
    /// 配布の条件として、アプリに同梱して読めるようにする全文
    public let text: String

    public var id: String { name }

    public static let all: [License] = [
        License(name: "Syphon", usage: "ほかのアプリの映像を受け取るために使っています。", page: URL(string: "https://github.com/Syphon/Syphon-Framework")!),
    ]

    private init(name: String, usage: String, page: URL) {
        self.name = name
        self.usage = usage
        self.page = page
        // 欠けたまま配らないように、ファイルがあることはテストで確かめる
        text = Bundle.module.url(forResource: name, withExtension: "txt", subdirectory: "Licenses")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}
