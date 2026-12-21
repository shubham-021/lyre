// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Spike1",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "spike1",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ApplicationServices"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreGraphics"),
            ]
        )
    ]
)
