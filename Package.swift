// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Vorsmate",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "Vorsmate", targets: ["Vorsmate"]),
        .executable(name: "VorsmateRemote", targets: ["VorsmateRemote"]),
        .executable(name: "VorsmateFanHelper", targets: ["VorsmateFanHelper"]),
    ],
    dependencies: [
        .package(url: "https://github.com/sparkle-project/Sparkle", exact: "2.10.1"),
        .package(url: "https://github.com/openid/AppAuth-iOS.git", exact: "3.1.0")
    ],
    targets: [
        .target(name: "VorsmateCore", exclude: ["AGENTS.md"]),
        .target(
            name: "CAudioListeners", exclude: ["AGENTS.md"], publicHeadersPath: "include",
            linkerSettings: [.linkedFramework("CoreAudio")]),
        .target(
            name: "CReceiverStatus", exclude: ["AGENTS.md"], publicHeadersPath: "include",
            linkerSettings: [.linkedFramework("IOKit"), .linkedFramework("CoreFoundation")]),
        .target(
            name: "VorsmateSystem", dependencies: ["VorsmateCore", "CAudioListeners", "CReceiverStatus", .product(name: "AppAuth", package: "AppAuth-iOS")],
            exclude: ["AGENTS.md"]),
        .target(
            name: "CSMC", exclude: ["AGENTS.md"], publicHeadersPath: "include",
            linkerSettings: [.linkedFramework("IOKit")]),
        .target(name: "VorsmateFan", dependencies: ["VorsmateCore", "CSMC"], exclude: ["AGENTS.md"]),
        .target(name: "VorsmateRemoteUI", dependencies: ["VorsmateCore"], exclude: ["AGENTS.md"]),
        .executableTarget(
            name: "VorsmateRemote", dependencies: ["VorsmateCore", "VorsmateRemoteUI"], exclude: ["AGENTS.md"]),
        .executableTarget(
            name: "VorsmateFanHelper", dependencies: ["VorsmateCore", "VorsmateFan"], exclude: ["AGENTS.md"]),
        .executableTarget(
            name: "Vorsmate",
            dependencies: [
                "VorsmateCore", "VorsmateSystem", "VorsmateFan", "VorsmateRemoteUI",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            exclude: ["AGENTS.md"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        .testTarget(
            name: "VorsmateCoreTests", dependencies: ["VorsmateCore", "VorsmateSystem", "VorsmateFan"],
            exclude: ["AGENTS.md"]),
        .testTarget(
            name: "VorsmateUITests",
            dependencies: [
                "Vorsmate", "VorsmateCore", "VorsmateSystem", "VorsmateFan",
                .product(name: "Sparkle", package: "Sparkle"),
            ],
            exclude: ["AGENTS.md"]),
    ]
)
