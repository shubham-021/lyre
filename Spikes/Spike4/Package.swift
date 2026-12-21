// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Spike4",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "spike4",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("CoreGraphics"),
            ]
        )
    ]
)
