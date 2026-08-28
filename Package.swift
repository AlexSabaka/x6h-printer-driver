// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "x6h",
    platforms: [.macOS(.v13)],
    dependencies: [
        .package(url: "https://github.com/apple/swift-argument-parser", from: "1.3.0"),
    ],
    targets: [
        // Protocol, raster pipeline, BLE transport.
        .target(name: "X6HCore", path: "Sources/X6HCore"),
        // The CLI.
        // The Info.plist is embedded in the binary (__TEXT,__info_plist) so TCC can attribute Bluetooth
        // use by the `x6h driver serve` LaunchAgent to "x6h" with a usage description.
        .executableTarget(
            name: "x6h",
            dependencies: ["X6HCore", .product(name: "ArgumentParser", package: "swift-argument-parser")],
            path: "Sources/x6h",
            exclude: ["Resources"],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist",
                                           "-Xlinker", Context.packageDirectory + "/Sources/x6h/Resources/Info.plist"])]
        ),
        // SwiftUI app; scripts/bundle.sh wraps it into x6h.app.
        .executableTarget(name: "x6h-gui", dependencies: ["X6HCore"], path: "Sources/x6h-gui", exclude: ["Resources"]),
        // Print command run by /usr/bin/ippeveprinter for every job of the "X6h" system printer.
        .executableTarget(name: "x6h-ippcmd", dependencies: ["X6HCore"], path: "Sources/x6h-ippcmd"),
        // Unit checks as a plain executable: this machine has Command Line Tools only (no XCTest).
        .executableTarget(name: "x6h-selftest", dependencies: ["X6HCore"], path: "Sources/x6h-selftest"),
    ]
)
