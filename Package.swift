// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "FanGlass",
    platforms: [.macOS(.v26)],
    targets: [
        .target(name: "SMCKit", linkerSettings: [.linkedFramework("IOKit")]),
        .target(name: "FanLogic"),
        .target(name: "HelperProtocol"),
        .executableTarget(name: "fantest", dependencies: ["SMCKit"]),
        .executableTarget(name: "fanglassd", dependencies: ["SMCKit", "HelperProtocol"]),
        .executableTarget(name: "FanGlass", dependencies: ["SMCKit", "FanLogic", "HelperProtocol"]),
        .testTarget(name: "FanLogicTests", dependencies: ["FanLogic"]),
        .testTarget(name: "SMCKitTests", dependencies: ["SMCKit"]),
    ],
    swiftLanguageModes: [.v5]
)
