import Foundation

/// 保存される設定のすべて。
///
/// ソースの中身とフィルターの設定は全シーンで共有できる。配置とつなぎ方（`Graph`）はシーンごとに持つ。
public struct Document: Codable, Equatable, Sendable {
    /// 読み込み時には、まだ見ていない。Optional でない項目を足すと今までの設定が読めなくなるので、
    /// 形を変えるときは、この番号を上げて古い版からの移行を用意する。
    public static let currentVersion = 2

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

    /// 読み込んだ設定の参照切れを直す。シーンが 1 つもなければ初期状態に戻す。
    public mutating func repair() {
        if scenes.isEmpty { self = Document() }
        let sourceIDs = Set(sources.map(\.id))
        let filterIDs = Set(filters.map(\.id))
        for index in scenes.indices {
            scenes[index].graph.repair { node in
                node.stages.removeAll { !filterIDs.contains($0.filterID) }
                return switch node.kind {
                case .source(let item): item.id == node.id && sourceIDs.contains(item.sourceID)
                case .filter: !node.stages.isEmpty
                case .value, .cycle: node.number?.isFinite == true
                case .merge, .output, .switchCycle: true
                }
            }
        }
        if !scenes.contains(where: { $0.id == currentSceneID }) { currentSceneID = scenes[0].id }
        removeUnused()
    }

    /// どのシーンにも置かれていないソースと、フィルターの設定を消す。
    public mutating func removeUnused() {
        let nodes = scenes.flatMap(\.graph.nodes)
        let sourceIDs = Set(nodes.compactMap { $0.item?.sourceID })
        let filterIDs = Set(nodes.flatMap(\.stages).map(\.filterID))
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

/// ソースの種類。種類を増やすときは case と、対応する `SourceProvider` を足す。
public enum SourceKind: Codable, Equatable, Sendable {
    case syphon(SyphonSettings)
    case image(ImageSettings)
    case color(ColorSettings)

    public var label: String {
        switch self {
        case .syphon: "Syphon"
        case .image: "画像"
        case .color: "単色"
        }
    }

    public var symbolName: String {
        switch self {
        case .syphon: "dot.radiowaves.left.and.right"
        case .image: "photo"
        case .color: "paintpalette"
        }
    }
}

public struct SyphonSettings: Codable, Equatable, Sendable {
    /// 出力元のアプリ名とサーバー名。サーバーの ID は起動のたびに変わるため、名前で覚える。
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
    /// 色にアルファが掛かっている（Glemir など、透明な背景に描いた映像）
    case premultiplied
    /// 色にアルファが掛かっていない
    case straight
    /// 透過を無視する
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
    /// sRGB の 0〜1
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

/// フィルターの設定。複数のところから使うと、値が連動する。
public struct FilterInstance: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    /// フィルターのファイル名（拡張子を含む）
    public var file: String
    /// 動かした設定値。項目が一時的に消えても値は残し、同じ名前の項目が戻れば引き継ぐ。
    public var values: [String: Double] = [:]

    public init(file: String) { self.file = file }
}

public struct Scene: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var name: String
    public var graph = Graph()

    public init(name: String) { self.name = name }

    /// 先頭が最前面（一覧の上が手前）
    public var items: [SceneItem] { graph.items }
}

public struct SceneItem: Codable, Equatable, Identifiable, Sendable {
    public var id = UUID()
    public var sourceID: UUID
    public var isVisible = true
    public var isLocked = false
    /// 切り抜いたあとの映像を置く場所
    public var placement = Placement()
    /// 前の版で保存した設定にはないので、Optional で持つ
    private var cropping: Crop?
    public var crop: Crop {
        get { cropping ?? Crop() }
        set { cropping = newValue == Crop() ? nil : newValue }
    }

    public init(sourceID: UUID) { self.sourceID = sourceID }
}

/// ソースの端から切り落とす量。元の映像の画素で数える。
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

    /// 元の映像が小さくなっても、1 画素は残るようにする。
    public func clamped(to size: CGSize) -> Crop {
        func clamp(_ first: Int, _ second: Int, _ length: Int) -> (Int, Int) {
            let first = min(max(first, 0), max(length - 1, 0))
            return (first, min(max(second, 0), max(length - 1 - first, 0)))
        }
        let (left, right) = clamp(left, right, Int(size.width)), (top, bottom) = clamp(top, bottom, Int(size.height))
        return Crop(left: left, top: top, right: right, bottom: bottom)
    }

    /// 切り抜いて残る大きさ
    public func size(of size: CGSize) -> CGSize {
        let crop = clamped(to: size)
        return CGSize(width: size.width - CGFloat(crop.left + crop.right), height: size.height - CGFloat(crop.top + crop.bottom))
    }
}

/// 出力（1920×1080、左上原点）の上での位置と拡大率。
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
