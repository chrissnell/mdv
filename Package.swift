// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "mdv",
    platforms: [.macOS(.v26)],
    products: [.library(name: "MDVCore", targets: ["MDVCore"])],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-cmark.git", from: "0.7.0"),
        // nessielabs/mermaid-swift, hardened against hostile diagrams.
        .package(url: "https://github.com/chrissnell/mermaid-swift.git", revision: "438c77b8699ca01421362d615093a59dd23f5c28"),
    ],
    targets: [
        .target(name: "MDVCore", dependencies: [
            .product(name: "cmark-gfm", package: "swift-cmark"),
            .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
        ]),
        .executableTarget(name: "mdv-app", dependencies: ["MDVCore"]),
        // Links no AppKit, so the command itself starts instantly.
        .executableTarget(name: "mdv"),
        // Kept out of the app's process, as it handles untrusted diagrams.
        .executableTarget(name: "mdv-mermaid", dependencies: [.product(name: "Mermaid", package: "mermaid-swift")]),
        .testTarget(name: "MDVCoreTests", dependencies: ["MDVCore", "mdv-mermaid"]),
        .testTarget(name: "MDVAppTests", dependencies: ["mdv-app"]),
    ],
    swiftLanguageModes: [.v5]
)
