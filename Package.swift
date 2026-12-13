// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "AutoTranslate",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(
            name: "AutoTranslate",
            path: "Sources/AutoTranslate"
        )
    ]
)
