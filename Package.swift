// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PairedLink",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "PairedLink", targets: ["PairedLink"]),
    ],
    targets: [
        .target(name: "PairedLink"),
        .testTarget(name: "PairedLinkTests", dependencies: ["PairedLink"]),
    ]
)
