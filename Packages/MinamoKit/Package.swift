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
        // Syphon 公式ソースの受信部分だけを、変更せずに取り込んだもの
        .target(
            name: "Syphon",
            exclude: ["License.txt", "README.md", "Syphon_Prefix.pch"],
            cSettings: [
                .headerSearchPath("."), .headerSearchPath("include/Syphon"),
                // 公式プロジェクトのプリコンパイル済みヘッダーの代わり。DEBUG を外してログを止める
                .unsafeFlags(["-UDEBUG", "-include", "Syphon_Prefix.pch"]),
            ],
            linkerSettings: [.linkedFramework("Cocoa"), .linkedFramework("IOSurface"), .linkedFramework("Metal")]
        ),
        // アプリと Camera Extension の両方が使う値
        .target(name: "MinamoShared"),
        .target(
            name: "MinamoCore",
            dependencies: ["MinamoShared", "Syphon"],
            resources: [.copy("Resources/Filters"), .copy("Resources/Samples"), .copy("Resources/Licenses")],
            swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]
        ),
        .testTarget(name: "MinamoCoreTests", dependencies: ["MinamoCore", "MinamoShared"],
                    swiftSettings: [.enableUpcomingFeature("BareSlashRegexLiterals")]),
    ],
    swiftLanguageModes: [.v5]
)
