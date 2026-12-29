// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "mdv",
    platforms: [.macOS(.v26)],
    products: [.library(name: "MDVCore", targets: ["MDVCore"])],
    dependencies: [
        .package(url: "https://github.com/swiftlang/swift-cmark.git", from: "0.7.0"),
    ],
    targets: [
        .target(name: "MDVCore", dependencies: [
            .product(name: "cmark-gfm", package: "swift-cmark"),
            .product(name: "cmark-gfm-extensions", package: "swift-cmark"),
        ]),
        .executableTarget(name: "mdv-app", dependencies: ["MDVCore"]),
        // Links no AppKit, so the command itself starts instantly.
        .executableTarget(name: "mdv"),
        .testTarget(name: "MDVCoreTests", dependencies: ["MDVCore"]),
        .testTarget(name: "MDVAppTests", dependencies: ["mdv-app"]),
    ],
    swiftLanguageModes: [.v5]
)
