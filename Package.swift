// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HoloConnect",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "HoloConnect", targets: ["HoloConnect"])
    ],
    targets: [
        .executableTarget(
            name: "HoloConnect",
            path: "Sources/HoloConnect"
        )
    ],
    swiftLanguageModes: [.v5]
)
