// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "SplitHoursLogic",
    platforms: [.iOS(.v17)],
    products: [.library(name: "SplitHoursLogic", targets: ["SplitHoursLogic"])],
    targets: [
        .target(name: "SplitHoursLogic", path: "Sources/Core"),
        .testTarget(name: "SplitHoursLogicTests", dependencies: ["SplitHoursLogic"], path: "Tests")
    ]
)
