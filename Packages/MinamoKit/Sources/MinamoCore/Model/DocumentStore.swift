import Foundation

/// 設定ファイルの読み書き。
public struct DocumentStore: Sendable {
    public let url: URL

    public init(url: URL) { self.url = url }

    public static var applicationSupport: URL {
        URL.applicationSupportDirectory.appending(path: "Minamo", directoryHint: .isDirectory)
    }

    public static var standard: DocumentStore {
        DocumentStore(url: applicationSupport.appending(path: "document.json"))
    }

    public enum LoadResult: Equatable {
        case loaded(Document)
        case missing
        /// 読めなかった。元のファイルは `backup` に退避してある。
        case broken(backup: URL)
        /// 読めず、退避もできなかった。上書きすると元の設定が失われるので、保存してはいけない。
        case locked
    }

    public func load() -> LoadResult {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        do {
            var document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: url))
            document.repair()
            return .loaded(document)
        } catch {
            // 上書き保存で元の設定を失わないように退避する
            let backup = url.deletingPathExtension()
                .appendingPathExtension("broken-\(Int(Date().timeIntervalSince1970)).json")
            do {
                try FileManager.default.moveItem(at: url, to: backup)
                return .broken(backup: backup)
            } catch {
                return .locked
            }
        }
    }

    public func save(_ document: Document) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(document).write(to: url, options: .atomic)
    }
}
