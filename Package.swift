// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "TransPerfect",
    platforms: [.macOS(.v15)],
    targets: [
        // 纯逻辑：文本清洗、词库读写、词形还原、发音地址，可单测
        .target(name: "TransCore"),
        // 菜单栏应用本体
        .executableTarget(name: "TransPerfect", dependencies: ["TransCore"]),
        .testTarget(name: "TransCoreTests", dependencies: ["TransCore"]),
    ],
    swiftLanguageModes: [.v5]
)
