// 打印某个应用的普通窗口编号，配合 `screencapture -l <编号>` 只截这一个窗口，不带到屏幕上别的内容。
//
// 用法：swift scripts/window-id.swift <应用进程名> [窗口标题]
// 找不到时不输出并以退出码 1 结束。
import CoreGraphics
import Foundation

let args = CommandLine.arguments
guard args.count >= 2 else {
    print("用法：swift scripts/window-id.swift <应用进程名> [窗口标题]")
    exit(2)
}
let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
for window in list {
    guard window[kCGWindowOwnerName as String] as? String == args[1],
          window[kCGWindowLayer as String] as? Int == 0 else { continue }
    if args.count >= 3, window[kCGWindowName as String] as? String != args[2] { continue }
    if let id = window[kCGWindowNumber as String] as? Int {
        print(id)
        exit(0)
    }
}
exit(1)
