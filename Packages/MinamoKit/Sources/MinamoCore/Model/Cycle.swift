import Foundation

/// The settings of the two kinds of cycle nodes.
///
/// A number cycle picks a new value at each interval. An on/off cycle switches on for a certain length at each interval.
public struct CycleSettings: Codable, Equatable, Sendable {
    /// Settings with a range are picked anew between the minimum and the maximum every time
    public private(set) var intervalMinimum: Double = 80
    public private(set) var intervalMaximum: Double = 100
    public private(set) var lengthMinimum: Double = 0.5
    public private(set) var lengthMaximum: Double = 2
    public private(set) var valueMinimum: Double = 0.4
    public private(set) var valueMaximum: Double = 0.9

    /// The defaults of an on/off cycle
    public init() {}

    /// The defaults of a number cycle. Follows the range of the connected parameter, if any.
    public init(for parameter: FilterDefinition.Parameter?) {
        intervalMinimum = 5
        intervalMaximum = 5
        guard let parameter else { return }
        // The range runs from 0, or the allowed value closest to it, toward the farther end
        let base = min(max(0, parameter.minimum), parameter.maximum)
        let end = base < parameter.maximum ? parameter.maximum : parameter.minimum
        let ends = [0.4, 0.9].map { base + (end - base) * $0 }
        valueMinimum = ends.min()!
        valueMaximum = ends.max()!
    }

    /// Names in the saved file. The value range keeps its original names so that scenes from earlier versions can be read
    private enum CodingKeys: String, CodingKey {
        case intervalMinimum, intervalMaximum, lengthMinimum, lengthMaximum
        case valueMinimum = "peakMinimum", valueMaximum = "peakMaximum"
    }

    public enum Field: CaseIterable, Sendable {
        /// Seconds from one start to the next
        case intervalMinimum, intervalMaximum
        /// Seconds it stays on
        case lengthMinimum, lengthMaximum
        /// The value to pick
        case valueMinimum, valueMaximum
    }

    static let shortestInterval = 0.1

    /// Clamps to the allowed range. When the minimum passes the maximum, the other one follows.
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

/// The progress of a cycle node. Never saved.
///
/// Remembers positions within the ranges, from 0 to 1, instead of the picked numbers. Changes to the settings then take effect right away.
struct CycleProgress {
    /// The start of the current turn, or when counting started if there has been none yet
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

    /// Starts the next turn if it is due.
    mutating func advance(to time: Double, _ settings: CycleSettings, using generator: inout some RandomNumberGenerator) {
        let next = start + seconds(settings)
        guard time >= next else { return }
        // If it is long overdue, for example after shortening the interval, start from now
        fire(at: time - next < 0.1 ? next : time, using: &generator)
    }

    /// Starts the next turn right now. The interval counts from here again.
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

/// A cycle node at a certain moment.
public struct CycleReading: Equatable, Sendable {
    /// The value of a number cycle
    public var value: Double
    /// Seconds until the next start
    public var remaining: Double
    /// Whether an on/off cycle is on
    public var isActive: Bool

    /// Rounded to the precision shown on screen, to avoid redrawing on every change
    public var rounded: CycleReading {
        CycleReading(value: (value * 1000).rounded() / 1000, remaining: remaining.rounded(.up), isActive: isActive)
    }
}

/// Advances the cycle nodes of all scenes. Used only on the rendering queue.
struct CycleClock {
    private var progress: [UUID: CycleProgress] = [:]
    private var generator = SystemRandomNumberGenerator()

    /// - Parameter fired: Nodes whose next turn starts right now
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
