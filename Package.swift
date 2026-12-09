// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "NetPulse",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "NetPulse", targets: ["NetPulse"]),
        .library(name: "CNetCore", targets: ["CNetCore"])
    ],
    targets: [
        .target(
            name: "CNetCore",
            path: "Sources/CNetCore",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "NetPulse",
            dependencies: ["CNetCore"],
            path: "Sources/NetPulse",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreGraphics"),
                .linkedFramework("CoreText"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SystemConfiguration"),
                .linkedFramework("UserNotifications")
            ]
        ),
        .testTarget(
            name: "CNetCoreTests",
            dependencies: ["CNetCore"],
            path: "Tests/CNetCoreTests"
        )
    ]
)
