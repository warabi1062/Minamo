import CoreMedia

/// 仮想カメラの映像の大きさとコマ数。
///
/// 選べる組み合わせはアプリが決める。拡張は、届いた映像に合わせるだけにする。
public struct OutputFormat: Hashable, Codable, Sendable {
    public var width: Int
    public var height: Int
    public var framesPerSecond: Int

    public init(width: Int, height: Int, framesPerSecond: Int) {
        self.width = width
        self.height = height
        self.framesPerSecond = framesPerSecond
    }

    public static let standard = OutputFormat(width: 1920, height: 1080, framesPerSecond: 30)

    public var frameDuration: CMTime { CMTime(value: 1, timescale: CMTimeScale(framesPerSecond)) }

    /// 届いた映像から読み取る。カメラとして出せない値なら nil
    public init?(of sample: CMSampleBuffer) {
        guard let description = CMSampleBufferGetFormatDescription(sample) else { return nil }
        let size = CMVideoFormatDescriptionGetDimensions(description)
        let duration = CMSampleBufferGetDuration(sample).seconds
        guard duration.isFinite, duration > 0 else { return nil }
        self.init(width: Int(size.width), height: Int(size.height), framesPerSecond: Int((1 / duration).rounded()))
        guard isValid else { return nil }
    }

    public var isValid: Bool {
        (16...8192).contains(width) && (16...8192).contains(height) && (1...240).contains(framesPerSecond)
    }
}
