// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "Flux",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "Flux", targets: ["Flux"])
    ],
    targets: [
        .executableTarget(
            name: "Flux",
            path: "Flux"
        )
    ]
)

