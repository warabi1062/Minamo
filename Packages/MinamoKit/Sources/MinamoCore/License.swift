import Foundation

/// The license of third-party software included in the app.
public struct License: Identifiable, Sendable {
    public let name: String
    /// What it is used for
    public let usage: String
    public let page: URL
    /// The full text, which has to be distributed with the app and readable in it
    public let text: String

    public var id: String { name }

    public static let all: [License] = [
        License(name: "Syphon", usage: "ほかのアプリの映像を受け取るために使っています。", page: URL(string: "https://github.com/Syphon/Syphon-Framework")!),
    ]

    private init(name: String, usage: String, page: URL) {
        self.name = name
        self.usage = usage
        self.page = page
        // Tests check that the file exists, so that the app never ships without it
        text = Bundle.module.url(forResource: name, withExtension: "txt", subdirectory: "Licenses")
            .flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
    }
}
