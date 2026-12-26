// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "Baylet",
    platforms: [.macOS(.v26)],
    products: [.executable(name: "Baylet", targets: ["Baylet"])],
    targets: [
        .target(name: "ShelfCore"),
        .executableTarget(name: "Baylet", dependencies: ["ShelfCore"]),
        .testTarget(name: "BayletTests", dependencies: ["Baylet", "ShelfCore"]),
        .testTarget(name: "ShelfCoreTests", dependencies: ["ShelfCore"])
    ],
    swiftLanguageModes: [.v5]
)
