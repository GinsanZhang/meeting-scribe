// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "meeting-scribe",
    platforms: [.macOS(.v14)],
    products: [
        .executable(name: "MeetingScribe", targets: ["MeetingScribe"]),
        .library(name: "MeetingScribeCore", targets: ["MeetingScribeCore"])
    ],
    dependencies: [],
    targets: [
        .target(name: "MeetingScribeCore"),
        .testTarget(name: "MeetingScribeCoreTests", dependencies: ["MeetingScribeCore"]),
        .testTarget(name: "MeetingScribeAppTests", dependencies: ["MeetingScribe"]),
        .executableTarget(
            name: "MeetingScribe",
            dependencies: ["MeetingScribeCore"],
            exclude: ["Resources/Info.plist"],
            resources: [.process("Resources")]
        )
    ]
)
