// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "KindleSubstack",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "KindleSubstackCore",
            targets: ["KindleSubstackCore"]
        ),
        .executable(
            name: "KindleSubstack",
            targets: ["KindleSubstack"]
        )
    ],
    targets: [
        .target(
            name: "KindleSubstackCore",
            path: "Sources/KindleSubstackCore",
            linkerSettings: [
                .linkedLibrary("z"),
                .linkedFramework("Security"),
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreText"),
                .linkedFramework("Network")
            ]
        ),
        .executableTarget(
            name: "KindleSubstack",
            dependencies: ["KindleSubstackCore"],
            path: "Sources/KindleSubstack",
            linkerSettings: [
                .linkedFramework("WebKit")
            ]
        ),
        .testTarget(
            name: "KindleSubstackTests",
            dependencies: ["KindleSubstackCore"],
            path: "Tests/KindleSubstackTests"
        )
    ]
)
