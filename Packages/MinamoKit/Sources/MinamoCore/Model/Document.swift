import Foundation

/// Everything that is saved.
///
/// Source contents and filter settings can be shared by all scenes. Each scene has its own placement and links (`Graph`).
public struct Document: Codable, Equatable, Sendable {
    /// Not checked when loading yet. Adding a non-optional property makes existing files unreadable,
    /// so when the structure changes, raise this number and migrate from the older versions.
    public static let currentVersion = 3

    public var version = Document.currentVersion
    public var sources: [Source] = []
    public var filters: [FilterInstance] = []
    public var scenes: [Scene]
    public var currentSceneID: UUID

    public init() {
        let scene = Scene(name: "シーン 1")
        scenes = [scene]
        currentSceneID = scene.id
    }

    public var currentScene: Scene { scenes[currentSceneIndex] }

    public var currentSceneIndex: Int {
        scenes.firstIndex { $0.id == currentSceneID } ?? 0
    }

    public func source(_ id: UUID) -> Source? { sources.first { $0.id == id } }
    public func filter(_ id: UUID) -> FilterInstance? { filters.first { $0.id == id } }

    /// Repairs dangling references in loaded settings. Goes back to the initial state if there are no scenes.
    public mutating func repair() {
        version = Self.currentVersion
        if scenes.isEmpty { self = Document() }
        let sourceIDs = Set(sources.map(\.id))
        let filterIDs = Set(filters.map(\.id))
        for index in scenes.indices {
            scenes[index].graph.repair { node in
                switch node.kind {
                case .source(let item): item.id == node.id && sourceIDs.contains(item.sourceID)
                case .effect(let effect): filterIDs.contains(effect.filterID)
                case .value, .cycle: node.number?.isFinite == true
                case .stack, .merge, .output, .switchCycle: true
                }
            }
        }
        if !scenes.contains(where: { $0.id == currentSceneID }) { currentSceneID = scenes[0].id }
        removeUnused()
    }

    /// Deletes sources and filter settings that no scene uses.
    public mutating func removeUnused() {
        let nodes = scenes.flatMap(\.graph.nodes)
        let sourceIDs = Set(nodes.compactMap { $0.item?.sourceID })
        let filterIDs = Set(nodes.compactMap(\.effect?.filterID))
        sources.removeAll { !sourceIDs.contains($0.id) }
        filters.removeAll { !filterIDs.contains($0.id) }
    }
}

public struct Source: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var kind: SourceKind

    public init(name: String, kind: SourceKind) {
        self.name = name
        self.kind = kind
    }
}

/// The kind of a source. To add one, add a case and its `SourceProvider`.
public enum SourceKind: Codable, Equatable, Sendable {
    case syphon(SyphonSettings)
    case image(ImageSettings)
    case color(ColorSettings)
    case text(TextSettings)
    /// Drawn by a filter file that declares `@source`
    case pattern(PatternSettings)

    public var label: String {
        switch self {
        case .syphon: "Syphon"
        case .image: "画像"
        case .color: "単色"
        case .text: "文字"
        case .pattern: "模様"
        }
    }

    public var symbolName: String {
        switch self {
        case .syphon: "dot.radiowaves.left.and.right"
        case .image: "photo"
        case .color: "paintpalette"
        case .text: "textformat"
        case .pattern: "swirl.circle.righthalf.filled"
        }
    }
}

public struct SyphonSettings: Codable, Equatable, Sendable {
    /// The names of the sending app and its server. Server IDs change at every launch, so names are used instead.
    public var appName: String
    public var serverName: String
    public var alpha: AlphaMode = .premultiplied
    public var flipsVertically = false

    public init(appName: String = "", serverName: String = "") {
        self.appName = appName
        self.serverName = serverName
    }

    public var isUnselected: Bool { appName.isEmpty && serverName.isEmpty }
}

public enum AlphaMode: String, Codable, CaseIterable, Sendable {
    /// The color is premultiplied, as in video rendered on a transparent background
    case premultiplied
    /// The color is not premultiplied
    case straight
    /// Transparency is ignored
    case opaque

    public var label: String {
        switch self {
        case .premultiplied: "標準"
        case .straight: "縁が明るく浮くとき"
        case .opaque: "透過しない"
        }
    }
}

public struct ImageSettings: Codable, Equatable, Sendable {
    public var path: String
    public init(path: String) { self.path = path }
}

public struct ColorSettings: Codable, Equatable, Sendable {
    /// 0 to 1 in sRGB
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double
    public var width: Int
    public var height: Int

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1, width: Int = 1920, height: Int = 1080) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
        self.width = width
        self.height = height
    }
}

public struct PatternSettings: Codable, Equatable, Sendable {
    /// The file name, including the extension
    public var file: String
    /// The values that were changed, as in `FilterInstance`
    public var values: [String: Double]

    public init(file: String, values: [String: Double] = [:]) {
        self.file = file
        self.values = values
    }
}

public struct TextSettings: Codable, Equatable, Sendable {
    public static let sizes = 8.0...1000.0

    /// May have several lines
    public var text: String
    /// The name of a font family. nil for the system font
    public var family: String?
    public var isBold: Bool
    /// The font size, in pixels
    public var size: Double
    /// 0 to 1 in sRGB
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(
        _ text: String, family: String? = nil, isBold: Bool = true, size: Double = 200,
        red: Double = 1, green: Double = 1, blue: Double = 1, alpha: Double = 1
    ) {
        self.text = text
        self.family = family
        self.isBold = isBold
        self.size = size
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

/// The settings of a filter. When used in several places, their values stay in sync.
public struct FilterInstance: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    /// The filter's file name, including the extension
    public var file: String
    /// The values that were changed. They stay even if a parameter disappears for a while, and apply again when one with the same name comes back.
    public var values: [String: Double] = [:]

    public init(file: String) { self.file = file }
}

public struct Scene: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var graph = Graph()

    public init(name: String) { self.name = name }

    /// The first is frontmost, as in the list
    public var items: [SceneItem] { graph.items }
}

public struct SceneItem: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var sourceID: UUID
    public var isVisible = true
    public var isLocked = false
    /// Where the video goes after cropping
    public var placement = Placement()
    /// Optional, because settings saved by earlier versions don't have it
    private var cropping: Crop?
    public var crop: Crop {
        get { cropping ?? Crop() }
        set { cropping = newValue == Crop() ? nil : newValue }
    }

    /// Optional for the same reason
    private var linkedValues: [String: UUID]?
    /// The number nodes connected to the parameters of a pattern, by `@param` name
    var valueInputs: [String: UUID] {
        get { linkedValues ?? [:] }
        set { linkedValues = newValue.isEmpty ? nil : newValue }
    }

    public init(sourceID: UUID) { self.sourceID = sourceID }
}

/// How much to cut off each edge, in pixels of the original video.
public struct Crop: Codable, Equatable, Sendable {
    public var left: Int
    public var top: Int
    public var right: Int
    public var bottom: Int

    public init(left: Int = 0, top: Int = 0, right: Int = 0, bottom: Int = 0) {
        self.left = left
        self.top = top
        self.right = right
        self.bottom = bottom
    }

    /// Leaves at least 1 pixel even if the original video gets smaller.
    public func clamped(to size: CGSize) -> Crop {
        func clamp(_ first: Int, _ second: Int, _ length: Int) -> (Int, Int) {
            let first = min(max(first, 0), max(length - 1, 0))
            return (first, min(max(second, 0), max(length - 1 - first, 0)))
        }
        let (left, right) = clamp(left, right, Int(size.width)), (top, bottom) = clamp(top, bottom, Int(size.height))
        return Crop(left: left, top: top, right: right, bottom: bottom)
    }

    /// The size left after cropping
    public func size(of size: CGSize) -> CGSize {
        let crop = clamped(to: size)
        return CGSize(width: size.width - CGFloat(crop.left + crop.right), height: size.height - CGFloat(crop.top + crop.bottom))
    }
}

/// Position and scale on the canvas (1920×1080, origin at the top left).
public struct Placement: Codable, Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var scaleX: Double
    public var scaleY: Double

    public init(x: Double = 0, y: Double = 0, scaleX: Double = 1, scaleY: Double = 1) {
        self.x = x
        self.y = y
        self.scaleX = scaleX
        self.scaleY = scaleY
    }

    public func frame(for size: CGSize) -> CGRect {
        CGRect(x: x, y: y, width: size.width * scaleX, height: size.height * scaleY)
    }

    public init(frame: CGRect, size: CGSize) {
        self.init(
            x: frame.minX, y: frame.minY,
            scaleX: size.width > 0 ? frame.width / size.width : 1,
            scaleY: size.height > 0 ? frame.height / size.height : 1
        )
    }
}
