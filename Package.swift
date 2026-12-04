// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Konkan",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [.library(name: "KonkanCore", targets: ["KonkanCore"])],
    targets: [
        .target(name: "KonkanCore"),
        .testTarget(name: "KonkanCoreTests", dependencies: ["KonkanCore"])
    ]
)
