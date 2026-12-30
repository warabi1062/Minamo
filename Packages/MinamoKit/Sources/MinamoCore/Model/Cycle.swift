import Foundation

/// 「周期」ノードの設定。ときどき起きて、しばらく続き、ふだんの値に戻る。
public struct CycleSettings: Codable, Equatable, Sendable {
    /// 幅のある項目は、起きるたびに最小と最大の間から選び直す
    public private(set) var intervalMinimum: Double = 80
    public private(set) var intervalMaximum: Double = 100
    public private(set) var lengthMinimum: Double = 0.5
    public private(set) var lengthMaximum: Double = 2
    public private(set) var peakMinimum: Double = 0.4
    public private(set) var peakMaximum: Double = 0.9
    public private(set) var rest: Double = 0
    public private(set) var smoothness: Double = 0

    public init() {}

    /// つなぐ設定の範囲に合わせた初期値。0 か、なければ 0 にいちばん近い値から始める。
    public init(for parameter: FilterDefinition.Parameter) {
        rest = min(max(0, parameter.minimum), parameter.maximum)
        // 0 が上の端なら、下に向けて動かす
        let end = rest < parameter.maximum ? parameter.maximum : parameter.minimum
        let ends = [0.4, 0.9].map { rest + (end - rest) * $0 }
        peakMinimum = ends.min()!
        peakMaximum = ends.max()!
    }

    public enum Field: CaseIterable, Sendable {
        /// 始まりから、次の始まりまでの秒数
        case intervalMinimum, intervalMaximum
        /// 1 回が続く秒数
        case lengthMinimum, lengthMaximum
        /// 起きたときの値
        case peakMinimum, peakMaximum
        /// ふだんの値
        case rest
        /// 0 ならぱっと切り替わり、1 なら長さいっぱいを使って上がって下がる
        case smoothness
    }

    static let shortestInterval = 0.1

    /// 範囲に収めて入れる。最小が最大を追い越すときは、もう片方もそろえる。
    public subscript(field: Field) -> Double {
        get { self[keyPath: Self.path(field)] }
        set {
            guard newValue.isFinite else { return }
            let value = switch field {
            case .intervalMinimum, .intervalMaximum: min(max(newValue, Self.shortestInterval), 86400)
            case .lengthMinimum, .lengthMaximum: min(max(newValue, 0.05), 86400)
            case .smoothness: min(max(newValue, 0), 1)
            case .peakMinimum, .peakMaximum, .rest: newValue
            }
            self[keyPath: Self.path(field)] = value
            switch field {
            case .intervalMinimum: intervalMaximum = max(intervalMaximum, value)
            case .intervalMaximum: intervalMinimum = min(intervalMinimum, value)
            case .lengthMinimum: lengthMaximum = max(lengthMaximum, value)
            case .lengthMaximum: lengthMinimum = min(lengthMinimum, value)
            case .peakMinimum: peakMaximum = max(peakMaximum, value)
            case .peakMaximum: peakMinimum = min(peakMinimum, value)
            case .rest, .smoothness: break
            }
        }
    }

    private static func path(_ field: Field) -> WritableKeyPath<CycleSettings, Double> {
        switch field {
        case .intervalMinimum: \.intervalMinimum
        case .intervalMaximum: \.intervalMaximum
        case .lengthMinimum: \.lengthMinimum
        case .lengthMaximum: \.lengthMaximum
        case .peakMinimum: \.peakMinimum
        case .peakMaximum: \.peakMaximum
        case .rest: \.rest
        case .smoothness: \.smoothness
        }
    }
}

/// 「周期」ノードの進み具合。保存はしない。
///
/// 選んだ秒数ではなく、幅のどのあたりかを 0〜1 で覚える。途中で設定を変えても、すぐ今の設定に従う。
struct CycleProgress {
    /// 今の回の始まり。まだ起きていなければ、数え始めた時刻
    private var start: Double
    private var hasFired = false
    private var interval: Double
    private var length: Double
    private var peak: Double

    init(at time: Double, using generator: inout some RandomNumberGenerator) {
        start = time
        interval = .random(in: 0...1, using: &generator)
        length = .random(in: 0...1, using: &generator)
        peak = .random(in: 0...1, using: &generator)
    }

    private func next(_ settings: CycleSettings) -> Double {
        start + max(Self.pick(settings.intervalMinimum, settings.intervalMaximum, interval), CycleSettings.shortestInterval)
    }

    /// 次の回の時刻を過ぎていたら、始める。
    mutating func advance(to time: Double, _ settings: CycleSettings, using generator: inout some RandomNumberGenerator) {
        let next = next(settings)
        guard time >= next else { return }
        // 設定を短くしたときなど、とっくに過ぎていたら、今から始める
        fire(at: time - next < 0.1 ? next : time, using: &generator)
    }

    /// 今すぐ 1 回起こす。次までの間隔も、ここから数え直す。
    mutating func fire(at time: Double, using generator: inout some RandomNumberGenerator) {
        self = CycleProgress(at: time, using: &generator)
        hasFired = true
    }

    func reading(at time: Double, _ settings: CycleSettings) -> CycleReading {
        let elapsed = time - start
        let length = Self.pick(settings.lengthMinimum, settings.lengthMaximum, length)
        let isActive = hasFired && elapsed >= 0 && elapsed < length
        guard isActive else { return CycleReading(value: settings.rest, remaining: max(next(settings) - time, 0), isActive: false) }

        // 上がる時間と下がる時間。両方で長さいっぱいまで
        let ramp = length / 2 * settings.smoothness
        let position = ramp > 0 ? min(min(elapsed, length - elapsed) / ramp, 1) : 1
        let amount = position * position * (3 - 2 * position)
        let peak = Self.pick(settings.peakMinimum, settings.peakMaximum, peak)
        return CycleReading(
            value: settings.rest + (peak - settings.rest) * amount, remaining: max(next(settings) - time, 0), isActive: true)
    }

    private static func pick(_ minimum: Double, _ maximum: Double, _ position: Double) -> Double {
        minimum + (maximum - minimum) * position
    }
}

/// ある瞬間の「周期」ノード。
public struct CycleReading: Equatable, Sendable {
    public var value: Double
    /// 次に始まるまでの秒数
    public var remaining: Double
    public var isActive: Bool

    /// 画面に出す細かさに丸めたもの。変わるたびに描き直さなくて済むようにする
    public var rounded: CycleReading {
        CycleReading(value: (value * 1000).rounded() / 1000, remaining: remaining.rounded(.up), isActive: isActive)
    }
}

/// すべてのシーンの「周期」ノードを進める。描画キューからだけ使う。
struct CycleClock {
    private var progress: [UUID: CycleProgress] = [:]
    private var generator = SystemRandomNumberGenerator()

    /// - Parameter fired: 今すぐ起こすノード
    mutating func advance(_ document: Document, to time: Double, firing fired: Set<UUID>) -> [UUID: CycleReading] {
        var next: [UUID: CycleProgress] = [:], readings: [UUID: CycleReading] = [:]
        for node in document.scenes.flatMap(\.graph.nodes) {
            guard let settings = node.cycle else { continue }
            var item = progress[node.id] ?? CycleProgress(at: time, using: &generator)
            if fired.contains(node.id) {
                item.fire(at: time, using: &generator)
            } else {
                item.advance(to: time, settings, using: &generator)
            }
            next[node.id] = item
            readings[node.id] = item.reading(at: time, settings)
        }
        progress = next
        return readings
    }
}
