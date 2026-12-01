// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TYNI",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "TYNI", targets: ["TYNI"])
    ],
    targets: [
        .executableTarget(
            name: "TYNI",
            path: "Sources/TYNI"
        ),
        .testTarget(
            name: "TYNITests",
            dependencies: ["TYNI"],
            path: "Tests/TYNITests"
        )
    ]
)
