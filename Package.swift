// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "MaintainMyMac",
    platforms: [
        .macOS(.v14)
    ],
    targets: [
        .executableTarget(
            name: "MaintainMyMac",
            path: "Sources/MaintainMyMac",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ]
        )
    ]
)
