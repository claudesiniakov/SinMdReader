// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "SinMdReader",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "SinMdReader",
            path: "Sources/SinMdReader",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
