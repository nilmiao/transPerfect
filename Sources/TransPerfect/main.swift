import AppKit
import TransCore

// 命令行入口（导入词库、不开界面查一个词、自检），带参数时不启动界面
let arguments = Array(CommandLine.arguments.dropFirst())
if let first = arguments.first, first.hasPrefix("--") {
    exit(CLI.run(arguments))
}

// main.swift 的顶层代码本来就在主线程上，这里只是让编译器知道
MainActor.assumeIsolated {
    let app = NSApplication.shared
    // 状态对象必须在 app.run() 之前、SwiftUI 视图之外创建，见 macos-native-app 的启动崩溃条目
    let delegate = AppDelegate()
    app.delegate = delegate
    app.setActivationPolicy(.accessory)
    app.run()
}
