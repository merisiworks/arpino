// swift-tools-version: 6.0

import PackageDescription

// ArpinoCore uses only Foundation, so it also builds on Linux. CI checks that.
var products: [Product] = []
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

#if os(Linux)
// Keep the native libraries optional so the core and Linux policy tests
// also run in a stock Swift container without a graphical session.
let linux = "platforms/linux/"
targets += [
    // Foundation-only adapters and the importer for older settings.
    .target(name: "MerisiCore", path: linux + "Compatibility/MerisiCore"),
    .target(name: "ArpinoWindowsLogic", dependencies: ["MerisiCore"],
            path: linux + "Compatibility/ArpinoWindowsLogic"),
    .target(
        name: "ArpinoLinuxLogic",
        dependencies: ["ArpinoCore", "ArpinoWindowsLogic", "MerisiCore"],
        path: linux + "Sources/ArpinoLinuxLogic"
    ),
    .testTarget(
        name: "ArpinoLinuxLogicTests",
        dependencies: ["ArpinoCore", "ArpinoLinuxLogic", "ArpinoWindowsLogic", "MerisiCore"],
        path: linux + "Tests/ArpinoLinuxLogicTests"
    ),
]

if Context.environment["ARPINO_LINUX_NATIVE"] == "1" {
    // C callbacks hand off work between the input, output and UI threads.
    let settings: [SwiftSetting] = [.swiftLanguageMode(.v5)]
    let sources = linux + "Sources/"

    products += [
        .executable(name: "arpino", targets: ["ArpinoLinux"]),
        .executable(name: "arpino-settings", targets: ["ArpinoLinuxSettings"]),
        .executable(name: "arpino-selftest", targets: ["ArpinoLinuxSelfTest"]),
    ]
    targets += [
        .systemLibrary(name: "CSystemPipeWire", path: sources + "CSystemPipeWire", pkgConfig: "libpipewire-0.3"),
        .systemLibrary(name: "CSystemPangoCairo", path: sources + "CSystemPangoCairo", pkgConfig: "pangocairo"),
        .systemLibrary(name: "CSystemSystemd", path: sources + "CSystemSystemd", pkgConfig: "libsystemd"),
        .systemLibrary(name: "CSystemWaylandClient", path: sources + "CSystemWaylandClient", pkgConfig: "wayland-client"),
        .systemLibrary(name: "CSystemATSPITypes", path: sources + "CSystemATSPITypes", pkgConfig: "atspi-2"),
        .systemLibrary(name: "CSystemQtWidgets", path: sources + "CSystemQtWidgets", pkgConfig: "Qt6Widgets"),
        .target(
            name: "CArpinoSettings", dependencies: ["CSystemQtWidgets"], path: sources + "CArpinoSettings",
            linkerSettings: [.linkedLibrary("Qt6Widgets"), .linkedLibrary("Qt6Gui"), .linkedLibrary("Qt6DBus"), .linkedLibrary("Qt6Core")]
        ),
        .executableTarget(
            name: "ArpinoLinuxSettings",
            dependencies: ["ArpinoCore", "ArpinoLinuxLogic", "ArpinoWindowsLogic", "MerisiCore", "CArpinoSettings"],
            path: sources + "ArpinoLinuxSettings", swiftSettings: settings
        ),
        // The kernel, Wayland and D-Bus behind a flat C header.
        .target(
            name: "CArpinoLinux",
            dependencies: ["CSystemPipeWire", "CSystemPangoCairo", "CSystemSystemd", "CSystemWaylandClient", "CSystemATSPITypes"],
            path: sources + "CArpinoLinux",
            linkerSettings: [
                .linkedLibrary("pangocairo-1.0"), .linkedLibrary("pango-1.0"), .linkedLibrary("cairo"),
                .linkedLibrary("gobject-2.0"), .linkedLibrary("systemd"), .linkedLibrary("wayland-client"),
                .linkedLibrary("xkbcommon"), .linkedLibrary("pipewire-0.3"), .linkedLibrary("m"),
            ]
        ),
        .target(
            name: "ArpinoLinuxNative",
            dependencies: ["ArpinoCore", "ArpinoLinuxLogic", "ArpinoWindowsLogic", "MerisiCore", "CArpinoLinux", "CSystemATSPITypes"],
            path: sources + "ArpinoLinuxNative",
            swiftSettings: settings
        ),
        .executableTarget(
            name: "ArpinoLinux",
            dependencies: ["ArpinoCore", "ArpinoLinuxNative", "ArpinoLinuxLogic", "ArpinoWindowsLogic", "MerisiCore", "CArpinoLinux"],
            path: sources + "ArpinoLinux",
            exclude: ["Resources"], // build.sh installs the default beside the executable.
            swiftSettings: settings
        ),
        // The self-test's own window, for --live-desktop.
        .target(
            name: "CArpinoSelfTest", dependencies: ["CArpinoLinux", "CSystemWaylandClient"],
            path: sources + "CArpinoSelfTest"
        ),
        // Checks the native layer with fake keyboards the desktop cannot see.
        .executableTarget(
            name: "ArpinoLinuxSelfTest",
            dependencies: [
                "ArpinoCore",
                "ArpinoLinuxNative", "ArpinoLinuxLogic", "ArpinoWindowsLogic", "MerisiCore", "CArpinoLinux",
                "CArpinoSelfTest",
            ],
            path: sources + "ArpinoLinuxSelfTest",
            swiftSettings: settings
        ),
    ]
}
#endif

let package = Package(
    name: "Arpino",
    platforms: [.macOS("27.2")],
    products: products,
    targets: targets,
    cxxLanguageStandard: .cxx17
)
