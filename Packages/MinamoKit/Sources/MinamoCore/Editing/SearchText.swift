import Foundation

/// Filtering for the add menu.
public enum SearchText {
    /// Whether every word of the query, split at spaces, appears in one of `texts`. Ignores case, full-width and half-width, and hiragana and katakana.
    public static func matches(_ query: String, in texts: [String]) -> Bool {
        let texts = texts.map(normalize)
        return normalize(query).split(whereSeparator: \.isWhitespace).allSatisfy { word in texts.contains { $0.contains(word) } }
    }

    private static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
        return folded.applyingTransform(.hiraganaToKatakana, reverse: false) ?? folded
    }
}
