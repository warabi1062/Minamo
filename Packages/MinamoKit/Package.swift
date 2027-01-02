// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MinamoKit",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "MinamoCore", targets: ["MinamoCore"]),
        .library(name: "MinamoShared", targets: ["MinamoShared"]),
    ],
    targets: [
        // The receiving part of the official Syphon source, included unmodified
        .target(
            name: "Syphon",
            exclude: ["License.txt", "README.md", "Syphon_Prefix.pch"],
            cSettings: [
                .headerSearchPath("."), .headerSearchPath("include/Syphon"),
                // Stands in for the precompiled header of the official project. Undefining DEBUG turns off its logging
                .unsafeFlags(["-UDEBUG", "-include", "Syphon_Prefix.pch"]),
            ],
            linkerSettings: [.linkedFramework("Cocoa"), .linkedFramework("IOSurface"), .linkedFramework("Metal")]
        ),
        // Values used by both the app and the camera extension
        .target(name: "MinamoShared"),
        .target(
            name: "MinamoCore",
            dependencies: ["MinamoShared", "Syphon"],
            resources: [.copy("Resources/Filters"), .copy("Resources/Samples"), .copy("Resources/Licenses")],
            swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]
        ),
        // A development tool that shows samples of all filters. Not part of the app
        .executableTarget(name: "FilterGallery", dependencies: ["MinamoCore"]),
        .testTarget(name: "MinamoCoreTests", dependencies: ["MinamoCore", "MinamoShared"],
                    swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]),
    ],
    swiftLanguageModes: [.v5]
)
