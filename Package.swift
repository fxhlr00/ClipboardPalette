// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "ClipboardPalette",
    defaultLocalization: "zh-Hans",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "ClipboardCore", targets: ["ClipboardCore"]),
        .executable(name: "ClipboardPalette", targets: ["ClipboardPalette"]),
    ],
    targets: [
        .target(name: "ClipboardCore", path: "Sources/ClipboardCore"),
        .executableTarget(name: "ClipboardPalette", dependencies: ["ClipboardCore"], path: "Sources/ClipboardPalette"),
        .executableTarget(name: "ClipboardSelfTest", dependencies: ["ClipboardCore"], path: "Tests/ClipboardSelfTest"),
    ]
)
