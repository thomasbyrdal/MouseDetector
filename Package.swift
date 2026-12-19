// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "MouseDetector",
    platforms: [
        .macOS(.v13)
    ],
    targets: [
        .executableTarget(
            name: "MouseDetector",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("IOKit"),
                .linkedFramework("ServiceManagement"),
            ]
        )
    ]
)
