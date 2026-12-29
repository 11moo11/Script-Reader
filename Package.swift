// swift-tools-version:5.9
import PackageDescription

var targets: [Target] = [
    .target(name: "SceneReaderCore"),
    .testTarget(name: "SceneReaderCoreTests", dependencies: ["SceneReaderCore"]),
]

// The app itself needs Apple frameworks. The core logic also builds on Linux.
#if os(macOS)
targets.append(.executableTarget(name: "SceneReader", dependencies: ["SceneReaderCore"]))
#endif

let package = Package(
    name: "SceneReader",
    platforms: [.macOS(.v14)],
    targets: targets
)
