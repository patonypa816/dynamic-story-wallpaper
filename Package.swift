// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "dynamic-story-wallpaper",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .library(
            name: "DynamicStoryCore",
            targets: ["DynamicStoryCore"]
        ),
        .executable(
            name: "dsw",
            targets: ["DynamicStoryCLI"]
        ),
    ],
    targets: [
        .target(
            name: "DynamicStoryCore"
        ),
        .executableTarget(
            name: "DynamicStoryCLI",
            dependencies: ["DynamicStoryCore"]
        ),
        .testTarget(
            name: "DynamicStoryCoreTests",
            dependencies: ["DynamicStoryCore"]
        ),
    ]
)
