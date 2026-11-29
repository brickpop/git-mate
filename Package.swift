// swift-tools-version: 6.2
// GitMate: one package, two modules.
//
// GitMateCore holds the logic and builds and is tested on Linux and macOS.
// GitMateApp is the macOS shell, so the manifest adds it only when it runs on macOS.

import PackageDescription

let strict: [SwiftSetting] = [.treatAllWarnings(as: .error)]

var products: [Product] = []
var targets: [Target] = [
    .target(name: "GitMateCore", swiftSettings: strict),
    .testTarget(name: "GitMateCoreTests", dependencies: ["GitMateCore"], swiftSettings: strict),
]

#if os(macOS)
    products.append(.executable(name: "GitMate", targets: ["GitMateApp"]))
    targets.append(
        .executableTarget(
            name: "GitMateApp",
            dependencies: ["GitMateCore"],
            swiftSettings: strict
        )
    )
#endif

let package = Package(
    name: "GitMate",
    platforms: [.macOS(.v14)],
    products: products,
    targets: targets
)
