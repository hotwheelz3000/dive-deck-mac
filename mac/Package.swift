// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "DiveDeck",
    platforms: [.macOS(.v14)],
    targets: [
        .executableTarget(name: "DiveDeck"),
        .testTarget(name: "DiveDeckTests", dependencies: ["DiveDeck"])
    ]
)
