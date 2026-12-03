// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "GalaxyBuds",
    platforms: [.macOS(.v13)],
    targets: [
        .executableTarget(
            name: "GalaxyBuds",
            path: "Sources/GalaxyBuds",
            linkerSettings: [.linkedFramework("IOBluetooth")]
        )
    ]
)
