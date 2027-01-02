import MinamoCore
import SwiftUI

@main
struct GalleryApp: App {
    @NSApplicationDelegateAdaptor private var delegate: GalleryDelegate
    private let engine = Result { try RenderEngine() }

    var body: some SwiftUI.Scene {
        Window("フィルター一覧", id: "gallery") {
            Group {
                switch engine {
                case .success(let engine): FilterGallery(engine: engine)
                case .failure(let error): Text(error.localizedDescription).padding()
                }
            }
            .frame(minWidth: 480, minHeight: 320)
        }
        .defaultSize(width: 1100, height: 760)
    }
}

private final class GalleryDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        // Started from the command line without a bundle, so it has to ask for a Dock icon and a menu bar
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
