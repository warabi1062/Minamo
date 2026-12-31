import CoreGraphics
import MinamoShared

/// 選べる大きさ。どれも 16:9 なので、置き場所の座標（1920×1080）はそのまま使える。
public enum OutputSize: String, CaseIterable, Sendable {
    case hd, fullHD

    public var width: Int { self == .hd ? 1280 : 1920 }
    public var height: Int { self == .hd ? 720 : 1080 }
    public var label: String { "\(width)×\(height)" }
}

/// 選べるコマ数
public enum OutputRate: Int, CaseIterable, Sendable {
    case standard = 30
    case smooth = 60

    public var label: String { "\(rawValue) fps" }
}

public extension OutputFormat {
    init(_ size: OutputSize, _ rate: OutputRate) {
        self.init(width: size.width, height: size.height, framesPerSecond: rate.rawValue)
    }
}
