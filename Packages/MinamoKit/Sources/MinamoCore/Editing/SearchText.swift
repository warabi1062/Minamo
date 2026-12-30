import Foundation

/// 追加メニューの絞り込み。
public enum SearchText {
    /// 空白で区切った言葉が、`texts` のどれかにすべて含まれるか。大文字・小文字、全角・半角、ひらがな・カタカナは区別しない。
    public static func matches(_ query: String, in texts: [String]) -> Bool {
        let texts = texts.map(normalize)
        return normalize(query).split(whereSeparator: \.isWhitespace).allSatisfy { word in texts.contains { $0.contains(word) } }
    }

    private static func normalize(_ text: String) -> String {
        let folded = text.folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
        return folded.applyingTransform(.hiraganaToKatakana, reverse: false) ?? folded
    }
}
