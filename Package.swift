// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "ClueMap",
    defaultLocalization: "en",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ClueMapCore", targets: ["ClueMapCore"]),
        .executable(name: "ClueMap", targets: ["ClueMap"])
    ],
    targets: [
        .target(name: "ClueMapCore"),
        .executableTarget(name: "ClueMap", dependencies: ["ClueMapCore"], resources: [.process("Resources")]),
        .testTarget(name: "ClueMapCoreTests", dependencies: ["ClueMapCore"]),
        .testTarget(name: "ClueMapAppTests", dependencies: ["ClueMap", "ClueMapCore"])
    ]
)
