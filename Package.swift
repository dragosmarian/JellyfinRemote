// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "JellyfinRemote",
    platforms: [.macOS(.v13)],
    products: [
        .executable(name: "JellyfinRemote", targets: ["JellyfinRemote"])
    ],
    targets: [
        .executableTarget(
            name: "JellyfinRemote",
            path: "Sources/JellyfinRemote",
            resources: [
                .process("Resources")
            ]
        )
    ]
)
