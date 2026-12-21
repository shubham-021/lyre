// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Lyre",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "LyreCore", targets: ["LyreCore"]),
        .executable(name: "LyreApp", targets: ["LyreApp"]),
    ],
    targets: [
        .target(
            name: "LyreCore",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreGraphics"),
            ]
        ),
        .executableTarget(
            name: "LyreApp",
            dependencies: ["LyreCore"],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
            ]
        ),
        .testTarget(
            name: "LyreCoreTests",
            dependencies: ["LyreCore"]
        ),
    ]
)
