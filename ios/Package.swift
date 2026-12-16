// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "XMRCore",
    platforms: [.macOS(.v15), .iOS(.v18)],
    products: [.library(name: "XMRCore", targets: ["XMRCore"])],
    targets: [
        .target(name: "XMRCore", path: "Core"),
        .testTarget(name: "XMRCoreTests", dependencies: ["XMRCore"], path: "Tests")
    ]
)
