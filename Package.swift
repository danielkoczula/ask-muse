// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "ask-muse",
    platforms: [.macOS(.v15)],
    products: [.library(name: "AskMuseCore", targets: ["AskMuseCore"]), .executable(name: "ask-muse", targets: ["ask-muse"])],
    targets: [
        .target(name: "AskMuseCore", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(name: "ask-muse", dependencies: ["AskMuseCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "AskMuseCoreTests", dependencies: ["AskMuseCore"], swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
