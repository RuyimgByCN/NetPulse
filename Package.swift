// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "NetPulse",
    platforms: [
        .macOS(.v13)
    ],
    products: [
        .executable(name: "NetPulse", targets: ["NetPulse"]),
        .executable(name: "NetPulseLite", targets: ["NetPulseLite"]),
        .library(name: "CIfSampler", targets: ["CIfSampler"]),
        .library(name: "CNetCore", targets: ["CNetCore"])
    ],
    targets: [
        .target(
            name: "CIfSampler",
            path: "Sources/CIfSampler",
            publicHeadersPath: "include"
        ),
        .target(
            name: "CNetCore",
            dependencies: ["CIfSampler"],
            path: "Sources/CNetCore",
            publicHeadersPath: "include",
            linkerSettings: [
                .linkedLibrary("sqlite3")
            ]
        ),
        .target(
            name: "NetPulseShared",
            dependencies: ["CIfSampler"],
            path: "Sources/NetPulseShared",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("CoreText"),
                .linkedFramework("SystemConfiguration")
            ]
        ),
        .executableTarget(
            name: "NetPulse",
            dependencies: ["CIfSampler", "CNetCore", "NetPulseShared"],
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
        .executableTarget(
            name: "NetPulseLite",
            dependencies: ["CIfSampler", "NetPulseShared"],
            path: "Sources/NetPulseLite",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("ServiceManagement"),
                .linkedFramework("SystemConfiguration")
            ]
        ),
        .testTarget(
            name: "CNetCoreTests",
            dependencies: ["CIfSampler", "CNetCore"],
            path: "Tests/CNetCoreTests"
        ),
        .testTarget(
            name: "NetPulseSharedTests",
            dependencies: ["NetPulseShared"],
            path: "Tests/NetPulseSharedTests"
        )
    ]
)
