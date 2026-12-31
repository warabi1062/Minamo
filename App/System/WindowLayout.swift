import Foundation
import MinamoCore
import Observation

/// The layout of the editor window. Remembered across launches.
@MainActor
@Observable
final class WindowLayout {
    private static let arrangementKey = "layout"
    private static let fractionKey = "layoutFraction."
    private static let defaultFraction = 0.52

    var arrangement: PaneArrangement {
        didSet { UserDefaults.standard.set(arrangement.rawValue, forKey: Self.arrangementKey) }
    }

    /// The preview's share of the window, kept separately for vertical and horizontal layouts
    private var fractions: [PaneArrangement.Axis: Double]

    init() {
        let defaults = UserDefaults.standard
        arrangement = defaults.string(forKey: Self.arrangementKey).flatMap(PaneArrangement.init) ?? .previewTop
        fractions = PaneArrangement.Axis.allCases.reduce(into: [:]) {
            $0[$1] = defaults.object(forKey: Self.fractionKey + $1.rawValue) as? Double
        }
    }

    /// The preview's share in the current layout
    var fraction: Double {
        get { arrangement.axis.flatMap { fractions[$0] } ?? Self.defaultFraction }
        set {
            guard let axis = arrangement.axis else { return }
            fractions[axis] = newValue
            UserDefaults.standard.set(newValue, forKey: Self.fractionKey + axis.rawValue)
        }
    }

    func resetFraction() {
        guard let axis = arrangement.axis else { return }
        fractions[axis] = nil
        UserDefaults.standard.removeObject(forKey: Self.fractionKey + axis.rawValue)
    }
}

extension PaneArrangement {
    var label: String {
        switch self {
        case .previewTop: "プレビューを上に"
        case .previewBottom: "プレビューを下に"
        case .previewLeft: "プレビューを左に"
        case .previewRight: "プレビューを右に"
        case .previewOnly: "プレビューだけ"
        case .nodesOnly: "ノードだけ"
        }
    }

    var symbolName: String {
        switch self {
        case .previewTop: "rectangle.tophalf.inset.filled"
        case .previewBottom: "rectangle.bottomhalf.inset.filled"
        case .previewLeft: "rectangle.lefthalf.inset.filled"
        case .previewRight: "rectangle.righthalf.inset.filled"
        case .previewOnly: "rectangle.inset.filled"
        case .nodesOnly: "point.3.connected.trianglepath.dotted"
        }
    }
}
