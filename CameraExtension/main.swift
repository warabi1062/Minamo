import CoreMediaIO
import Foundation
import MinamoShared

// 入れ替えの前に、アプリから合図が来たら終わる
let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? ""
let retirement = ExtensionRetirement(waitingAs: version) { exit(0) }

let providerSource = CameraProviderSource()
CMIOExtensionProvider.startService(provider: providerSource.provider)
CFRunLoopRun()
