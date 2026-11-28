// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TranslatorCore",
    platforms: [.iOS(.v17), .macOS(.v14), .tvOS(.v17)],
    products: [.library(name: "TranslatorCore", targets: ["TranslatorCore"])],
    targets: [
        .target(name: "TranslatorCore"),
        .testTarget(name: "TranslatorCoreTests", dependencies: ["TranslatorCore"])
    ]
)
