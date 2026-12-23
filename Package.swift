// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Suara",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "Suara",
            path: "Sources/Suara",
            swiftSettings: [.swiftLanguageMode(.v5)]
        )
    ]
)
