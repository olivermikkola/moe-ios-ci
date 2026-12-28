// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MoEKit",
    platforms: [.iOS(.v17), .macOS(.v13)],
    products: [
        .library(name: "MoEKit", targets: ["MoEKit"]),
        .executable(name: "moe-probe", targets: ["MoEProbe"]),
    ],
    targets: [
        .target(name: "MoEKit"),
        .executableTarget(name: "MoEProbe", dependencies: ["MoEKit"]),
        .testTarget(name: "MoEKitTests", dependencies: ["MoEKit"], resources: [.copy("Fixtures")]),
    ]
)
