// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MacExplorer",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "MacExplorer", targets: ["MacExplorer"]),
    ],
    targets: [
        .target(
            name: "CExplorerCore",
            path: "Sources/CExplorerCore",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "MacExplorer",
            dependencies: ["CExplorerCore"],
            path: "Sources/MacExplorer",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ],
            linkerSettings: [
                .unsafeFlags(["-Lrust-core/target/release", "-lexplorer_core"]),
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("Quartz"),
                .linkedFramework("QuickLookUI"),
                .linkedFramework("WebKit"),
                .linkedFramework("PDFKit"),
                .linkedFramework("AVKit"),
                .linkedFramework("AVFoundation"),
                .linkedFramework("Photos"),
                .linkedFramework("Vision"),
                .linkedFramework("UniformTypeIdentifiers"),
                .linkedFramework("NetFS"),
                .linkedFramework("Network"),
                .linkedFramework("Security"),
                .linkedFramework("FoundationModels", .when(platforms: [.macOS])),
            ]
        ),
        .testTarget(
            name: "MacExplorerTests",
            dependencies: ["MacExplorer"],
            path: "Tests/MacExplorerTests",
            swiftSettings: [
                .swiftLanguageMode(.v6)
            ]
        ),
    ]
)
