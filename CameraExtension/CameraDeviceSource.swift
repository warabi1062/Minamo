import CoreMediaIO
import Foundation
import MinamoShared
import os

/// A camera that passes the frames from the app straight on to meeting apps.
///
/// Shows a standby image only while no frames arrive from the app.
final class CameraDeviceSource: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!

    /// How long after the last frame to switch to the standby image
    private static let standbyDelay: TimeInterval = 0.5

    private let log = Logger(subsystem: CameraIdentity.extensionBundleID, category: "camera")
    private let queue = DispatchQueue(label: "minamo.camera", qos: .userInteractive)
    private let name: String
    private var input: InputStreamSource!

    // Everything below is only touched on `queue`
    private var format = CameraDeviceSource.savedFormat
    private var output: OutputStreamSource!
    private var standby: StandbyFrame?
    private var viewers = 0
    private var timer: DispatchSourceTimer?
    private var lastInput: TimeInterval = -.infinity
    private var inputClient: CMIOExtensionClient?
    private var inputGeneration = 0

    init(name: String) {
        self.name = name
        standby = StandbyFrame(name: name, format: format)
        super.init()

        device = CMIOExtensionDevice(
            localizedName: name, deviceID: CameraIdentity.deviceID, legacyDeviceID: nil, source: self)
        output = makeOutput()
        input = InputStreamSource(name: "\(name) 入力", camera: self)
        do {
            try device.addStream(output.stream)
            try device.addStream(input.stream)
        } catch {
            fatalError("Could not add the streams: \(error.localizedDescription)")
        }
    }

    var availableProperties: Set<CMIOExtensionProperty> { [.deviceTransportType, .deviceModel] }

    func deviceProperties(forProperties properties: Set<CMIOExtensionProperty>) throws -> CMIOExtensionDeviceProperties {
        let state = CMIOExtensionDeviceProperties(dictionary: [:])
        if properties.contains(.deviceTransportType) { state.transportType = 0x76697274 } // 'virt'
        if properties.contains(.deviceModel) { state.model = CameraProviderSource.displayName }
        return state
    }

    func setDeviceProperties(_ deviceProperties: CMIOExtensionDeviceProperties) throws {}

    // MARK: Format

    private static let formatKey = "format"

    /// The format of the last video received. Keeps the standby image at the chosen size even while the app isn't running
    private static var savedFormat: OutputFormat {
        guard let data = UserDefaults.standard.data(forKey: formatKey),
              let format = try? JSONDecoder().decode(OutputFormat.self, from: data), format.isValid else { return .standard }
        return format
    }

    private func makeOutput() -> OutputStreamSource { OutputStreamSource(name: "\(name) 映像", format: format, camera: self) }

    /// Adapts when the size or frame rate of the incoming video changes.
    private func change(to new: OutputFormat) {
        format = new
        standby = StandbyFrame(name: name, format: new)
        if let timer { schedule(timer) }
        UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: Self.formatKey)
        log.info("Video format changed to \(new.width)×\(new.height) at \(new.framesPerSecond) fps")
        updateOutput()
    }

    /// Recreates the stream for meeting apps in the current format.
    ///
    /// Doing this while an app is watching freezes its video. Until everyone stops watching, the existing stream carries the video in the new format.
    private func updateOutput() {
        guard viewers == 0, output.format != format else { return }
        let previous = output!
        output = makeOutput()
        do {
            try device.removeStream(previous.stream)
            try device.addStream(output.stream)
            log.info("Recreated the stream for meeting apps")
        } catch {
            log.error("Could not recreate the stream for meeting apps: \(error.localizedDescription)")
        }
    }

    // MARK: Meeting app side

    func startOutput(_ source: OutputStreamSource) {
        queue.async { [self] in
            guard source === output else { return }
            viewers += 1
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            schedule(timer)
            timer.setEventHandler { [weak self] in self?.sendStandbyIfNeeded() }
            timer.resume()
            self.timer = timer
        }
    }

    func stopOutput(_ source: OutputStreamSource) {
        queue.async { [self] in
            // A stream from before the last recreation is no longer counted
            guard source === output else { return }
            viewers = max(viewers - 1, 0)
            guard viewers == 0 else { return }
            timer?.cancel()
            timer = nil
            updateOutput()
        }
    }

    private func schedule(_ timer: DispatchSourceTimer) {
        timer.schedule(deadline: .now(), repeating: format.frameDuration.seconds)
    }

    private func sendStandbyIfNeeded() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastInput > Self.standbyDelay, let sample = standby?.makeSample() else { return }
        send(sample)
    }

    private func send(_ sample: CMSampleBuffer) {
        let time = CMSampleBufferGetPresentationTimeStamp(sample)
        output.stream.send(sample, discontinuity: [], hostTimeInNanoseconds: UInt64(max(time.seconds, 0) * Double(NSEC_PER_SEC)))
    }

    // MARK: Minamo side

    func setInputClient(_ client: CMIOExtensionClient) {
        queue.async { self.inputClient = client }
    }

    func startInput() {
        queue.async { [self] in
            inputGeneration += 1
            log.info("Started receiving video from the app")
            consume(generation: inputGeneration)
        }
    }

    func stopInput() {
        queue.async { [self] in
            // Keep a read in progress from continuing when it comes back
            inputGeneration += 1
            log.info("Video from the app stopped")
        }
    }

    private func consume(generation: Int) {
        guard generation == inputGeneration, let client = inputClient else { return }
        input.stream.consumeSampleBuffer(from: client) { [weak self] sample, sequence, _, _, error in
            guard let self else { return }
            self.queue.async {
                guard generation == self.inputGeneration else { return }
                guard let sample else {
                    if let error { self.log.debug("Could not read: \(error.localizedDescription)") }
                    // Wait a little, so that it doesn't spin while there is nothing to read
                    self.queue.asyncAfter(deadline: .now() + 0.01) { self.consume(generation: generation) }
                    return
                }
                self.lastInput = ProcessInfo.processInfo.systemUptime
                let now = CMClockGetTime(CMClockGetHostTimeClock())
                self.input.stream.notifyScheduledOutputChanged(CMIOExtensionScheduledOutput(
                    sequenceNumber: sequence, hostTimeInNanoseconds: UInt64(now.seconds * Double(NSEC_PER_SEC))))
                if let format = OutputFormat(of: sample), format != self.format { self.change(to: format) }
                if self.viewers > 0 { self.send(sample) }
                self.consume(generation: generation)
            }
        }
    }
}
