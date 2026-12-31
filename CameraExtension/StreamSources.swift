import CoreMediaIO
import Foundation
import MinamoShared
import os

/// 会議アプリが読む側のストリーム。形式は後から変えられないので、変えるときは作り直す。
final class OutputStreamSource: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    private weak var camera: CameraDeviceSource?
    let format: OutputFormat

    var formats: [CMIOExtensionStreamFormat] { [format.streamFormat] }

    init(name: String, format: OutputFormat, camera: CameraDeviceSource) {
        self.format = format
        self.camera = camera
        super.init()
        // 作り直したことが伝わるように、番号は毎回変える
        stream = CMIOExtensionStream(localizedName: name, streamID: UUID(), direction: .source, clockType: .hostTime, source: self)
    }

    var availableProperties: Set<CMIOExtensionProperty> { [.streamActiveFormatIndex, .streamFrameDuration] }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        format.streamProperties(properties)
    }

    // 大きさもコマ数もアプリで選んだ 1 種類だけなので、変更の要求には何もしない
    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {}

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool { true }
    func startStream() throws { camera?.startOutput(self) }
    func stopStream() throws { camera?.stopOutput(self) }
}

/// Minamo アプリが書き込む側のストリーム。形式は名目だけで、実際に届いた映像の大きさとコマ数を使う。
final class InputStreamSource: NSObject, CMIOExtensionStreamSource {
    private let log = Logger(subsystem: CameraIdentity.extensionBundleID, category: "input")
    private(set) var stream: CMIOExtensionStream!
    private weak var camera: CameraDeviceSource?

    let formats = [OutputFormat.standard.streamFormat]

    init(name: String, camera: CameraDeviceSource) {
        self.camera = camera
        super.init()
        stream = CMIOExtensionStream(
            localizedName: name, streamID: CameraIdentity.sinkStreamID, direction: .sink, clockType: .hostTime, source: self)
    }

    var availableProperties: Set<CMIOExtensionProperty> {
        [.streamActiveFormatIndex, .streamFrameDuration, .streamSinkBufferQueueSize,
         .streamSinkBuffersRequiredForStartup, .streamSinkBufferUnderrunCount, .streamSinkEndOfData]
    }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        let state = OutputFormat.standard.streamProperties(properties)
        // 遅れをためないように、待ち行列は短くする
        if properties.contains(.streamSinkBufferQueueSize) { state.sinkBufferQueueSize = 2 }
        if properties.contains(.streamSinkBuffersRequiredForStartup) { state.sinkBuffersRequiredForStartup = 1 }
        return state
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {}

    /// ほかのアプリが映像を差し込めないように、Minamo だけを受け付ける。
    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        guard ClientVerifier.isMinamo(pid: client.pid) else {
            log.error("Minamo 以外からの送信を断りました (pid \(client.pid))")
            return false
        }
        camera?.setInputClient(client)
        return true
    }

    func startStream() throws { camera?.startInput() }
    func stopStream() throws { camera?.stopInput() }
}

private extension OutputFormat {
    var streamFormat: CMIOExtensionStreamFormat {
        var description: CMFormatDescription?
        CMVideoFormatDescriptionCreate(
            allocator: nil, codecType: kCVPixelFormatType_32BGRA, width: Int32(width), height: Int32(height),
            extensions: nil, formatDescriptionOut: &description)
        return CMIOExtensionStreamFormat(
            formatDescription: description!, maxFrameDuration: frameDuration, minFrameDuration: frameDuration, validFrameDurations: nil)
    }

    func streamProperties(_ properties: Set<CMIOExtensionProperty>) -> CMIOExtensionStreamProperties {
        let state = CMIOExtensionStreamProperties(dictionary: [:])
        if properties.contains(.streamActiveFormatIndex) { state.activeFormatIndex = 0 }
        if properties.contains(.streamFrameDuration) { state.frameDuration = frameDuration }
        return state
    }
}
