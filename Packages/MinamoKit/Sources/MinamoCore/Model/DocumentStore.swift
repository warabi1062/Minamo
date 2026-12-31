import Foundation

/// Reads and writes the settings file.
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
        /// The file couldn't be read. The original was moved to `backup`.
        case broken(backup: URL)
        /// The file could be neither read nor backed up. Saving would lose the original settings, so it must not be done.
        case locked
    }

    public func load() -> LoadResult {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        do {
            var document = try JSONDecoder().decode(Document.self, from: Data(contentsOf: url))
            document.repair()
            return .loaded(document)
        } catch {
            // Back up the original settings, so that saving doesn't overwrite them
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
