// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "OpenLANScanner",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(name: "OpenLANScannerCore", targets: ["OpenLANScannerCore"]),
        .executable(name: "OpenLANScanner", targets: ["OpenLANScanner"]),
        // Dev-only sanitizer harness — not packaged into the app bundle.
        .executable(name: "OLSParserSanitizerHarness", targets: ["OLSParserSanitizerHarness"])
    ],
    dependencies: [
        // Pinned exactly: this code replaces the app on people's Macs.
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.11.1")
    ],
    targets: [
        .target(
            name: "OpenLANScannerCore",
            dependencies: [],
            path: "Sources/OpenLANScannerCore"
        ),
        .executableTarget(
            name: "OpenLANScanner",
            dependencies: ["OpenLANScannerCore", .product(name: "Sparkle", package: "Sparkle")],
            path: "Sources/OpenLANScanner",
            // Where Scripts/build-app.sh puts Sparkle.framework.
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]
        ),
        // C-only ASan positive-control fixture (never linked into the app).
        .target(
            name: "OLSAsanPositiveControl",
            path: "Tools/AsanPositiveControl",
            publicHeadersPath: "include"
        ),
        .executableTarget(
            name: "OLSParserSanitizerHarness",
            dependencies: ["OpenLANScannerCore", "OLSAsanPositiveControl"],
            path: "Tools/ParserSanitizerHarness",
            exclude: ["README.md"]
        ),
        .testTarget(
            name: "OpenLANScannerCoreTests",
            dependencies: ["OpenLANScannerCore"],
            path: "Tests/OpenLANScannerCoreTests"
        ),
        // View-model tests. Always inject mock transports and in-memory stores: no live probes.
        .testTarget(
            name: "OpenLANScannerTests",
            dependencies: ["OpenLANScanner", "OpenLANScannerCore"],
            path: "Tests/OpenLANScannerTests"
        )
    ]
)
