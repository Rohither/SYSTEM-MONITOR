// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SysPulse",
    platforms: [
        .macOS(.v26)
    ],
    products: [
        .executable(name: "SysPulse", targets: ["SysPulse"])
    ],
    targets: [
        .executableTarget(
            name: "SysPulse",
            path: "Sources/SysPulse",
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("CoreWLAN"),
                .linkedFramework("AppKit"),
                .linkedFramework("Charts"),
                .linkedFramework("SwiftUI")
            ]
        )
    ]
)
