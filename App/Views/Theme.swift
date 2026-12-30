import AppKit
import SwiftUI

/// ライトとダークで変える色。ダークではノードを背景より明るくして、影に頼らず見分けられるようにする。
enum Theme {
    static let canvas = dynamic(light: .underPageBackgroundColor, dark: NSColor(white: 0.12, alpha: 1))
    static let node = dynamic(light: .controlBackgroundColor, dark: NSColor(white: 0.21, alpha: 1))
    static let nodeBorder = dynamic(light: NSColor(white: 0, alpha: 0.2), dark: NSColor(white: 1, alpha: 0.28))

    private static func dynamic(light: NSColor, dark: NSColor) -> NSColor {
        NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light }
    }
}
