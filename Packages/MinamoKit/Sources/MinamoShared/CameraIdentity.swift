import Foundation

/// アプリと Camera Extension で一致している必要がある値。
public enum CameraIdentity {
    public static let appBundleID = "com.warabi1062.minamo"
    public static let extensionBundleID = "com.warabi1062.minamo.CameraExtension"
    /// `ExtensionRetirement` の合図の名前
    public static let retirementName = "com.warabi1062.minamo.CameraExtension.retire"

    public static let deviceID = UUID(uuidString: "8D2C5A3E-6B1F-4E0B-9C57-1A7E0D4F2B61")!
    public static let sourceStreamID = UUID(uuidString: "3F9A7C14-52D8-4B6E-8E21-C05B9D7A6E32")!
    public static let sinkStreamID = UUID(uuidString: "B7E4D1F0-9A35-4C82-A1D6-6F2E8B3C5D43")!
}

/// 仮想カメラの出力は 1 種類に固定する。
public enum OutputFormat {
    public static let width = 1920
    public static let height = 1080
    public static let framesPerSecond = 30
}
