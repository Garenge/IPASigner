// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "IPASigner",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "IPASigner", targets: ["IPASigner"])
    ],
    targets: [
        .executableTarget(
            name: "IPASigner",
            path: "Sources/IPASigner"
        ),
        .testTarget(
            name: "IPASignerTests",
            dependencies: ["IPASigner"],
            path: "Tests/IPASignerTests"
        )
    ]
)
