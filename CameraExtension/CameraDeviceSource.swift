import CoreMediaIO
import Foundation
import MinamoShared
import os

/// アプリから受け取ったフレームを、そのまま会議アプリに渡すカメラ。
///
/// アプリからのフレームが途切れている間だけ、待機画像を出す。
final class CameraDeviceSource: NSObject, CMIOExtensionDeviceSource {
    private(set) var device: CMIOExtensionDevice!

    /// 最後のフレームからこの時間が過ぎたら、待機画像に切り替える
    private static let standbyDelay: TimeInterval = 0.5

    private let log = Logger(subsystem: CameraIdentity.extensionBundleID, category: "camera")
    private let queue = DispatchQueue(label: "minamo.camera", qos: .userInteractive)
    private let format: CMIOExtensionStreamFormat
    private var output: OutputStreamSource!
    private var input: InputStreamSource!
    private let standby: StandbyFrame?

    // ここから下は queue からだけ触る
    private var viewers = 0
    private var timer: DispatchSourceTimer?
    private var lastInput: TimeInterval = -.infinity
    private var inputClient: CMIOExtensionClient?
    private var inputGeneration = 0

    init(name: String) {
        var description: CMFormatDescription?
        CMVideoFormatDescriptionCreate(
            allocator: nil, codecType: kCVPixelFormatType_32BGRA,
            width: Int32(OutputFormat.width), height: Int32(OutputFormat.height),
            extensions: nil, formatDescriptionOut: &description)
        let duration = CMTime(value: 1, timescale: CMTimeScale(OutputFormat.framesPerSecond))
        format = CMIOExtensionStreamFormat(
            formatDescription: description!, maxFrameDuration: duration, minFrameDuration: duration, validFrameDurations: nil)
        standby = StandbyFrame(name: name)
        super.init()

        device = CMIOExtensionDevice(
            localizedName: name, deviceID: CameraIdentity.deviceID, legacyDeviceID: nil, source: self)
        output = OutputStreamSource(name: "\(name) 映像", format: format, camera: self)
        input = InputStreamSource(name: "\(name) 入力", format: format, camera: self)
        do {
            try device.addStream(output.stream)
            try device.addStream(input.stream)
        } catch {
            fatalError("ストリームを追加できません: \(error.localizedDescription)")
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

    // MARK: 会議アプリ側

    func startOutput() {
        queue.async { [self] in
            viewers += 1
            guard timer == nil else { return }
            let timer = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
            timer.schedule(deadline: .now(), repeating: 1.0 / Double(OutputFormat.framesPerSecond))
            timer.setEventHandler { [weak self] in self?.sendStandbyIfNeeded() }
            timer.resume()
            self.timer = timer
        }
    }

    func stopOutput() {
        queue.async { [self] in
            viewers = max(viewers - 1, 0)
            guard viewers == 0 else { return }
            timer?.cancel()
            timer = nil
        }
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

    // MARK: Minamo アプリ側

    func setInputClient(_ client: CMIOExtensionClient) {
        queue.async { self.inputClient = client }
    }

    func startInput() {
        queue.async { [self] in
            inputGeneration += 1
            log.info("アプリからの映像を受け取り始めます")
            consume(generation: inputGeneration)
        }
    }

    func stopInput() {
        queue.async { [self] in
            // 進行中の読み取りが戻ってきても、続きを読まないようにする
            inputGeneration += 1
            log.info("アプリからの映像が止まりました")
        }
    }

    private func consume(generation: Int) {
        guard generation == inputGeneration, let client = inputClient else { return }
        input.stream.consumeSampleBuffer(from: client) { [weak self] sample, sequence, _, _, error in
            guard let self else { return }
            self.queue.async {
                guard generation == self.inputGeneration else { return }
                guard let sample else {
                    if let error { self.log.debug("読み取れません: \(error.localizedDescription)") }
                    // 空のまま回り続けないように、少し待つ
                    self.queue.asyncAfter(deadline: .now() + 0.01) { self.consume(generation: generation) }
                    return
                }
                self.lastInput = ProcessInfo.processInfo.systemUptime
                let now = CMClockGetTime(CMClockGetHostTimeClock())
                self.input.stream.notifyScheduledOutputChanged(CMIOExtensionScheduledOutput(
                    sequenceNumber: sequence, hostTimeInNanoseconds: UInt64(now.seconds * Double(NSEC_PER_SEC))))
                if self.viewers > 0 { self.send(sample) }
                self.consume(generation: generation)
            }
        }
    }
}
