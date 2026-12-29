// swift-tools-version:5.9
import PackageDescription

// macOS SDK only, no third-party Swift packages.
let package = Package(
    name: "macup",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "MacupCore", path: "Sources/MacupCore"),
        // build.sh embeds the translations and offline guide in Sources/macup/Generated.
        .executableTarget(name: "macup", dependencies: ["MacupCore"], path: "Sources/macup"),
        // tests/, not Tests/: one folder on a case-insensitive disk. Fixtures are read from the checkout (Checkout.fixture).
        .testTarget(name: "MacupCoreTests", dependencies: ["MacupCore", "macup"], path: "tests/MacupCoreTests", exclude: ["Fixtures"]),
    ]
)
