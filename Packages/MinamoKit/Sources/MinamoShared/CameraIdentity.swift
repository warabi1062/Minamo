import Foundation

/// Values that must match between the app and the camera extension.
public enum CameraIdentity {
    public static let appBundleID = "com.warabi1062.minamo"
    public static let extensionBundleID = "com.warabi1062.minamo.CameraExtension"
    /// The name of the `ExtensionRetirement` signal
    public static let retirementName = "com.warabi1062.minamo.CameraExtension.retire"

    public static let deviceID = UUID(uuidString: "8D2C5A3E-6B1F-4E0B-9C57-1A7E0D4F2B61")!
    public static let sinkStreamID = UUID(uuidString: "B7E4D1F0-9A35-4C82-A1D6-6F2E8B3C5D43")!
}
