// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "TimeLapse",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "TimeLapse",
            path: "Sources/TimeLapse"
        )
    ]
)
