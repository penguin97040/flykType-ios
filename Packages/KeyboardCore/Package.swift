// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "KeyboardCore",
    platforms: [.iOS(.v26), .macOS(.v15)],
    products: [
        .library(name: "KeyboardCore", targets: ["KeyboardCore"]),
    ],
    targets: [
        .target(name: "KeyboardCore"),
        .testTarget(
            name: "KeyboardCoreTests",
            dependencies: ["KeyboardCore"]
        ),
    ]
)
