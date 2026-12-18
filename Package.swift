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
        .executableTarget(
            name: "MacExplorer",
            path: "Sources/MacExplorer",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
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
                .linkedFramework("FoundationModels", .when(platforms: [.macOS])),
            ]
        ),
        .testTarget(
            name: "MacExplorerTests",
            dependencies: ["MacExplorer"],
            path: "Tests/MacExplorerTests",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        ),
    ]
)
