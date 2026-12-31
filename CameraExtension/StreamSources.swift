import CoreMediaIO
import Foundation
import MinamoShared
import os

/// The stream that meeting apps read. Its format can't change later, so a new format needs a new stream.
final class OutputStreamSource: NSObject, CMIOExtensionStreamSource {
    private(set) var stream: CMIOExtensionStream!
    private weak var camera: CameraDeviceSource?
    let format: OutputFormat

    var formats: [CMIOExtensionStreamFormat] { [format.streamFormat] }

    init(name: String, format: OutputFormat, camera: CameraDeviceSource) {
        self.format = format
        self.camera = camera
        super.init()
        // Use a new ID each time, so that the recreation is noticed
        stream = CMIOExtensionStream(localizedName: name, streamID: UUID(), direction: .source, clockType: .hostTime, source: self)
    }

    var availableProperties: Set<CMIOExtensionProperty> { [.streamActiveFormatIndex, .streamFrameDuration] }

    func streamProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionStreamProperties {
        format.streamProperties(properties)
    }

    // The only size and frame rate are the ones chosen in the app, so requests to change them are ignored
    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {}

    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool { true }
    func startStream() throws { camera?.startOutput(self) }
    func stopStream() throws { camera?.stopOutput(self) }
}

/// The stream that Minamo writes to. Its format is nominal. The actual size and frame rate come from the video received.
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
        // Keep the queue short to avoid building up latency
        if properties.contains(.streamSinkBufferQueueSize) { state.sinkBufferQueueSize = 2 }
        if properties.contains(.streamSinkBuffersRequiredForStartup) { state.sinkBuffersRequiredForStartup = 1 }
        return state
    }

    func setStreamProperties(_ streamProperties: CMIOExtensionStreamProperties) throws {}

    /// Accepts only Minamo, so that other apps can't inject video.
    func authorizedToStartStream(for client: CMIOExtensionClient) -> Bool {
        guard ClientVerifier.isMinamo(pid: client.pid) else {
            log.error("Refused video from an app other than Minamo (pid \(client.pid))")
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
