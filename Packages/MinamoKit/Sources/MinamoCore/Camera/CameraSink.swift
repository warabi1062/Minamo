import CoreMedia
import CoreMediaIO
import Foundation
import MinamoShared

/// Passes rendered frames to the input stream of the camera extension.
///
/// Checks on every send whether the extension is missing or has been replaced, and reconnects automatically.
/// Doesn't even read the camera list until it is allowed to (`isEnabled`), because an extension replaced after the first read may stay invisible.
public final class CameraSink: @unchecked Sendable {
    public enum State: Equatable, Sendable {
        case disconnected
        case connected
        case failed(String)
    }

    private static let checkInterval: TimeInterval = 1

    private let deviceUID: String
    private let queue = DispatchQueue(label: "minamo.camera-sink", qos: .userInteractive)
    private let lock = NSLock()
    private var currentState = State.disconnected
    private var enabled = false

    // Everything below is only touched on `queue`
    private var device = CMIOObjectID(kCMIOObjectUnknown)
    private var stream = CMIOObjectID(kCMIOObjectUnknown)
    private var bufferQueue: CMSimpleQueue?
    private var format: CMFormatDescription?
    private var nextCheck: TimeInterval = 0

    public init(deviceID: UUID = CameraIdentity.deviceID) { deviceUID = deviceID.uuidString }

    public var state: State { lock.withLock { currentState } }

    public var isEnabled: Bool {
        get { lock.withLock { enabled } }
        set { lock.withLock { enabled = newValue } }
    }

    public func send(_ buffer: CVPixelBuffer, format: OutputFormat) {
        queue.async { [self] in
            guard isEnabled else { return disconnect() }
            checkConnection()
            enqueue(buffer, duration: format.frameDuration)
        }
    }

    public func stop() {
        queue.sync { disconnect() }
    }

    // MARK: Connection

    private func checkConnection() {
        let now = ProcessInfo.processInfo.systemUptime
        guard now >= nextCheck else { return }
        nextCheck = now + Self.checkInterval

        let found = CMIOProperties.devices().first { CMIOProperties.uid(ofDevice: $0) == deviceUID }
        if bufferQueue != nil {
            if found == device { return }
            // The device ID changes when the extension is updated or removed
            disconnect()
        }
        guard let found else {
            setState(.disconnected)
            return
        }
        connect(to: found)
    }

    private func connect(to device: CMIOObjectID) {
        // The stream that is an output (0) from the client's side is the extension's input
        guard let stream = CMIOProperties.streams(of: device).first(where: { CMIOProperties.direction(of: $0) == 0 }) else {
            setState(.failed("仮想カメラに映像を送れません。Macを再起動してください"))
            return
        }
        var created: Unmanaged<CMSimpleQueue>?
        let copied = CMIOStreamCopyBufferQueue(stream, { _, _, _ in }, nil, &created)
        guard copied == noErr, let created else {
            setState(.failed("仮想カメラにつなげません。Macを再起動してください（\(copied)）"))
            return
        }
        let bufferQueue = created.takeRetainedValue()
        let started = CMIODeviceStartStream(device, stream)
        guard started == noErr else {
            setState(.failed("仮想カメラに映像を送れません。Macを再起動してください（\(started)）"))
            return
        }
        self.device = device
        self.stream = stream
        self.bufferQueue = bufferQueue
        setState(.connected)
    }

    private func disconnect() {
        guard bufferQueue != nil else { return }
        CMIODeviceStopStream(device, stream)
        bufferQueue = nil
        device = CMIOObjectID(kCMIOObjectUnknown)
        stream = CMIOObjectID(kCMIOObjectUnknown)
        setState(.disconnected)
    }

    private func setState(_ state: State) { lock.withLock { currentState = state } }

    // MARK: Sending

    private func enqueue(_ buffer: CVPixelBuffer, duration: CMTime) {
        // If the extension can't keep up, drop the frame instead of building up latency
        guard let bufferQueue, CMSimpleQueueGetCount(bufferQueue) < CMSimpleQueueGetCapacity(bufferQueue),
              let sample = makeSample(buffer, duration: duration) else { return }
        let reference = Unmanaged.passRetained(sample)
        if CMSimpleQueueEnqueue(bufferQueue, element: reference.toOpaque()) != noErr { reference.release() }
    }

    private func makeSample(_ buffer: CVPixelBuffer, duration: CMTime) -> CMSampleBuffer? {
        if format.map({ !CMVideoFormatDescriptionMatchesImageBuffer($0, imageBuffer: buffer) }) ?? true {
            CMVideoFormatDescriptionCreateForImageBuffer(
                allocator: nil, imageBuffer: buffer, formatDescriptionOut: &format)
        }
        guard let format else { return nil }
        var timing = CMSampleTimingInfo(
            duration: duration,
            presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(
            allocator: nil, imageBuffer: buffer, formatDescription: format, sampleTiming: &timing, sampleBufferOut: &sample)
        return sample
    }
}

/// Reads properties through the CoreMediaIO C API.
enum CMIOProperties {
    static func devices() -> [CMIOObjectID] {
        array(CMIOObjectID(kCMIOObjectSystemObject), kCMIOHardwarePropertyDevices)
    }

    static func streams(of device: CMIOObjectID) -> [CMIOObjectID] { array(device, kCMIODevicePropertyStreams) }

    static func direction(of stream: CMIOObjectID) -> UInt32? { array(stream, kCMIOStreamPropertyDirection).first }

    static func uid(ofDevice device: CMIOObjectID) -> String? {
        var address = address(kCMIODevicePropertyDeviceUID)
        var value: Unmanaged<CFString>?
        var used: UInt32 = 0
        let size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard CMIOObjectGetPropertyData(device, &address, 0, nil, size, &used, &value) == noErr else { return nil }
        return value?.takeRetainedValue() as String?
    }

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(selector),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func array(_ object: CMIOObjectID, _ selector: Int) -> [UInt32] {
        var address = address(selector)
        var size: UInt32 = 0
        guard CMIOObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr, size >= 4 else { return [] }
        var values = [UInt32](repeating: 0, count: Int(size) / 4)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(object, &address, 0, nil, size, &used, &values) == noErr else { return [] }
        return Array(values.prefix(Int(used) / 4))
    }
}
