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
    private let name: String
    private var input: InputStreamSource!

    // ここから下は queue からだけ触る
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

    // MARK: 形式

    private static let formatKey = "format"

    /// 最後に届いた映像の形式。アプリが動いていない間も、選んだ大きさのまま待機画像を出す
    private static var savedFormat: OutputFormat {
        guard let data = UserDefaults.standard.data(forKey: formatKey),
              let format = try? JSONDecoder().decode(OutputFormat.self, from: data), format.isValid else { return .standard }
        return format
    }

    private func makeOutput() -> OutputStreamSource { OutputStreamSource(name: "\(name) 映像", format: format, camera: self) }

    /// 届いた映像の大きさやコマ数が変わったら、それに合わせる。
    private func change(to new: OutputFormat) {
        format = new
        standby = StandbyFrame(name: name, format: new)
        if let timer { schedule(timer) }
        UserDefaults.standard.set(try? JSONEncoder().encode(new), forKey: Self.formatKey)
        log.info("映像の形式を \(new.width)×\(new.height)・\(new.framesPerSecond)fps に変えました")
        updateOutput()
    }

    /// 会議アプリ側のストリームを、今の形式で作り直す。
    ///
    /// 見ているアプリがある間に作り直すと、そのアプリの映像が止まる。その間は今のストリームのまま新しい形式の映像を流し、見終わるのを待つ。
    private func updateOutput() {
        guard viewers == 0, output.format != format else { return }
        let previous = output!
        output = makeOutput()
        do {
            try device.removeStream(previous.stream)
            try device.addStream(output.stream)
            log.info("会議アプリ側のストリームを作り直しました")
        } catch {
            log.error("会議アプリ側のストリームを作り直せません: \(error.localizedDescription)")
        }
    }

    // MARK: 会議アプリ側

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
            // 作り直す前のストリームは、もう数えていない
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
                if let format = OutputFormat(of: sample), format != self.format { self.change(to: format) }
                if self.viewers > 0 { self.send(sample) }
                self.consume(generation: generation)
            }
        }
    }
}
