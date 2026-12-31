import AppKit

// Built with AppKit, because the app keeps running with its window closed and normally stays out of the Dock
let application = NSApplication.shared
let delegate = MainActor.assumeIsolated { AppDelegate() }
application.delegate = delegate
application.run()
