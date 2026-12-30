// swift-tools-version: 6.0

import PackageDescription

// ArpinoCore uses only Foundation, so it also builds on Linux. CI checks that.
var targets: [Target] = [
    .target(name: "ArpinoCore"),
    .testTarget(name: "ArpinoCoreTests", dependencies: ["ArpinoCore"]),
]

#if os(macOS)
targets += [
    .target(name: "ArpinoMac", dependencies: ["ArpinoCore"]),
    .testTarget(name: "ArpinoMacTests", dependencies: ["ArpinoCore", "ArpinoMac"]),

    // The program in the app. scripts/bundle.sh puts Arpino.app around it.
    .executableTarget(name: "Arpino", dependencies: ["ArpinoCore", "ArpinoMac"]),
]
#endif

let package = Package(name: "Arpino", platforms: [.macOS("27.2")], targets: targets)
