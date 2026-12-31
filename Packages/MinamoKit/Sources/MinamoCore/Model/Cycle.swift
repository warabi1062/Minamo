import Foundation

/// 2 つの「周期」ノードの設定。
///
/// 「数値の周期」は、間隔ごとに値を選び直す。「オン・オフの周期」は、間隔ごとに長さのぶんだけオンになる。
public struct CycleSettings: Codable, Equatable, Sendable {
    /// 幅のある項目は、毎回、最小と最大の間から選び直す
    public private(set) var intervalMinimum: Double = 80
    public private(set) var intervalMaximum: Double = 100
    public private(set) var lengthMinimum: Double = 0.5
    public private(set) var lengthMaximum: Double = 2
    public private(set) var valueMinimum: Double = 0.4
    public private(set) var valueMaximum: Double = 0.9

    /// 「オン・オフの周期」の初期値
    public init() {}

    /// 「数値の周期」の初期値。つなぐ設定があれば、その範囲に合わせる。
    public init(for parameter: FilterDefinition.Parameter?) {
        intervalMinimum = 5
        intervalMaximum = 5
        guard let parameter else { return }
        // 0 か、なければ 0 にいちばん近い値から、広いほうの端に向けて幅を取る
        let base = min(max(0, parameter.minimum), parameter.maximum)
        let end = base < parameter.maximum ? parameter.maximum : parameter.minimum
        let ends = [0.4, 0.9].map { base + (end - base) * $0 }
        valueMinimum = ends.min()!
        valueMaximum = ends.max()!
    }

    /// 保存したファイルでの名前。値の幅は、前の版のシーンも読めるように、はじめの名前のままにする
    private enum CodingKeys: String, CodingKey {
        case intervalMinimum, intervalMaximum, lengthMinimum, lengthMaximum
        case valueMinimum = "peakMinimum", valueMaximum = "peakMaximum"
    }

    public enum Field: CaseIterable, Sendable {
        /// 始まりから、次の始まりまでの秒数
        case intervalMinimum, intervalMaximum
        /// オンが続く秒数
        case lengthMinimum, lengthMaximum
        /// 選ぶ値
        case valueMinimum, valueMaximum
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
            case .valueMinimum, .valueMaximum: newValue
            }
            self[keyPath: Self.path(field)] = value
            switch field {
            case .intervalMinimum: intervalMaximum = max(intervalMaximum, value)
            case .intervalMaximum: intervalMinimum = min(intervalMinimum, value)
            case .lengthMinimum: lengthMaximum = max(lengthMaximum, value)
            case .lengthMaximum: lengthMinimum = min(lengthMinimum, value)
            case .valueMinimum: valueMaximum = max(valueMaximum, value)
            case .valueMaximum: valueMinimum = min(valueMinimum, value)
            }
        }
    }

    private static func path(_ field: Field) -> WritableKeyPath<CycleSettings, Double> {
        switch field {
        case .intervalMinimum: \.intervalMinimum
        case .intervalMaximum: \.intervalMaximum
        case .lengthMinimum: \.lengthMinimum
        case .lengthMaximum: \.lengthMaximum
        case .valueMinimum: \.valueMinimum
        case .valueMaximum: \.valueMaximum
        }
    }
}

/// 「周期」ノードの進み具合。保存はしない。
///
/// 選んだ数そのものではなく、幅のどのあたりかを 0〜1 で覚える。途中で設定を変えても、すぐ今の設定に従う。
struct CycleProgress {
    /// 今の回の始まり。まだ 1 回も来ていなければ、数え始めた時刻
    private var start: Double
    private var hasFired = false
    private var interval: Double
    private var length: Double
    private var value: Double

    init(at time: Double, using generator: inout some RandomNumberGenerator) {
        start = time
        interval = .random(in: 0...1, using: &generator)
        length = .random(in: 0...1, using: &generator)
        value = .random(in: 0...1, using: &generator)
    }

    private func seconds(_ settings: CycleSettings) -> Double {
        max(Self.pick(settings.intervalMinimum, settings.intervalMaximum, interval), CycleSettings.shortestInterval)
    }

    /// 次の回の時刻を過ぎていたら、始める。
    mutating func advance(to time: Double, _ settings: CycleSettings, using generator: inout some RandomNumberGenerator) {
        let next = start + seconds(settings)
        guard time >= next else { return }
        // 設定を短くしたときなど、とっくに過ぎていたら、今から始める
        fire(at: time - next < 0.1 ? next : time, using: &generator)
    }

    /// 今すぐ次の回を始める。次までの間隔も、ここから数え直す。
    mutating func fire(at time: Double, using generator: inout some RandomNumberGenerator) {
        self = CycleProgress(at: time, using: &generator)
        hasFired = true
    }

    func reading(at time: Double, _ settings: CycleSettings) -> CycleReading {
        let elapsed = time - start
        return CycleReading(
            value: Self.pick(settings.valueMinimum, settings.valueMaximum, value),
            remaining: max(seconds(settings) - elapsed, 0),
            isActive: hasFired && elapsed >= 0 && elapsed < Self.pick(settings.lengthMinimum, settings.lengthMaximum, length))
    }

    private static func pick(_ minimum: Double, _ maximum: Double, _ position: Double) -> Double {
        minimum + (maximum - minimum) * position
    }
}

/// ある瞬間の「周期」ノード。
public struct CycleReading: Equatable, Sendable {
    /// 「数値の周期」の値
    public var value: Double
    /// 次に始まるまでの秒数
    public var remaining: Double
    /// 「オン・オフの周期」がオンか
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

    /// - Parameter fired: 今すぐ次の回を始めるノード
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
