import CoreGraphics
import MinamoShared

/// The sizes to choose from. All are 16:9, so placement coordinates (1920×1080) work for every one.
public enum OutputSize: String, CaseIterable, Sendable {
    case hd, fullHD

    public var width: Int { self == .hd ? 1280 : 1920 }
    public var height: Int { self == .hd ? 720 : 1080 }
    public var label: String { "\(width)×\(height)" }
}

/// The frame rates to choose from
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
