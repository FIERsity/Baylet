// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Baylet",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Baylet", targets: ["Baylet"])],
    targets: [
        .target(name: "ShelfCore"),
        .executableTarget(name: "Baylet", dependencies: ["ShelfCore"]),
        .executableTarget(name: "TransferPeer", path: "Tests/TransferPeer"),
        .testTarget(name: "BayletTests", dependencies: ["Baylet", "ShelfCore", "TransferPeer"]),
        .testTarget(name: "ShelfCoreTests", dependencies: ["ShelfCore"])
    ],
    swiftLanguageModes: [.v6]
)
