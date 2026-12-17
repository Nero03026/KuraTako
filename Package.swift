// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "DBDock",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "DBDock", targets: ["DBDock"])
    ],
    targets: [
        .executableTarget(
            name: "DBDock",
            path: "Sources/DBDock",
            resources: [
                .copy("../../Resources/manifest.example.json")
            ]
        ),
        .testTarget(
            name: "DBDockTests",
            dependencies: ["DBDock"],
            path: "Tests/DBDockTests"
        )
    ]
)
