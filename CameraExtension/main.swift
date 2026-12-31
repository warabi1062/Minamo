import CoreMediaIO
import Foundation
import MinamoShared

// Exit when the app signals that this extension is about to be replaced
let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
let retirement = ExtensionRetirement(waitingAs: version) { exit(0) }

let providerSource = CameraProviderSource()
CMIOExtensionProvider.startService(provider: providerSource.provider)
CFRunLoopRun()
