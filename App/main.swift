import AppKit

// ウィンドウを閉じても動き続け、普段は Dock に出ないアプリなので、AppKit で組み立てる
let application = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
application.delegate = delegate
application.run()
