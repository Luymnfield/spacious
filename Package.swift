// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "ToolulaCleaner",
    platforms: [.macOS(.v14)],
    dependencies: [
        // 自动更新
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.0"),
    ],
    targets: [
        .executableTarget(
            name: "ToolulaCleaner",
            dependencies: [.product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/ToolulaCleaner",
            // App 里的 Sparkle.framework 放在 Contents/Frameworks
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        .testTarget(name: "ToolulaCleanerTests", dependencies: ["ToolulaCleaner"], path: "Tests/ToolulaCleanerTests")
    ]
)
