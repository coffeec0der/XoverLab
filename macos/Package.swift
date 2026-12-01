// swift-tools-version:5.9
import PackageDescription

// XoverCore (firmware parsing/patching) builds on macOS and Linux.
// The XoverLab SwiftUI app only builds on macOS.
var products: [Product] = [
    .library(name: "XoverCore", targets: ["XoverCore"]),
]
var targets: [Target] = [
    .target(name: "XoverCore"),
    .testTarget(name: "XoverCoreTests", dependencies: ["XoverCore"]),
]

#if os(macOS)
products.append(.executable(name: "XoverLab", targets: ["XoverLab"]))
targets.append(.executableTarget(name: "XoverLab", dependencies: ["XoverCore"]))
#endif

let package = Package(
    name: "XoverLab",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
