import CoreMediaIO
import Foundation
import MinamoShared
import os

/// 会議アプリが読む側のストリーム。
final class OutputStreamSource: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    private weak var camera: CameraDeviceSource?

    let formats: [CMIOExtensionStreamFormat]

    init(name: String, format: CMIOExtensionStreamFormat, camera: CameraDeviceSource) {
        formats = [format]
        self.camera = camera
        super.init()
        stream = CMIOExtensionStream(
            localizedName: name, streamID: CameraIdentity.sourceStreamID, direction: .source, clockType: .hostTime, source: self)
    }

    var availableProperties: Set<CMIOExtensionProperty> { [.streamActiveFormatIndex, .streamFrameDuration] }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        fixedStreamProperties(properties)
    }

    // 大きさもフレームレートも 1 種類だけなので、変更の要求には何もしない
    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {}

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool { true }
    func startStream() throws { camera?.startOutput() }
    func stopStream() throws { camera?.stopOutput() }
}

/// Minamo アプリが書き込む側のストリーム。
final class InputStreamSource: NSObject, CMIOExtensionStreamSource {
    private let log = Logger(subsystem: CameraIdentity.extensionBundleID, category: "input")
    private(set) var stream: CMIOExtensionStream!
    private weak var camera: CameraDeviceSource?

    let formats: [CMIOExtensionStreamFormat]

    init(name: String, format: CMIOExtensionStreamFormat, camera: CameraDeviceSource) {
        formats = [format]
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
        let state = fixedStreamProperties(properties)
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

private func fixedStreamProperties(_ properties: Set<CMIOExtensionProperty>) -> CMIOExtensionStreamProperties {
    let state = CMIOExtensionStreamProperties(dictionary: [:])
    if properties.contains(.streamActiveFormatIndex) { state.activeFormatIndex = 0 }
    if properties.contains(.streamFrameDuration) {
        state.frameDuration = CMTime(value: 1, timescale: CMTimeScale(OutputFormat.framesPerSecond))
    }
    return state
}
