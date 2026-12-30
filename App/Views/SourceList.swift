import MinamoCore
import SwiftUI

/// 今のシーンに置いたソース。上にあるものほど手前に映る。
struct SourceList: View {
    @Bindable var studio: Studio
    @State private var renaming: UUID?

    var body: some View {
        Dock(title: "ソース") {
            List(selection: $studio.selectedItemID) {
                ForEach(studio.document.currentScene.items) { item in
                    if let source = studio.document.source(item.sourceID) {
                        row(item, source).tag(item.id).contextMenu { menu(for: item) }
                    }
                }
                .onMove(perform: move)
            }
            .listStyle(.plain)
            .overlay {
                if studio.document.currentScene.items.isEmpty {
                    Text("＋ からソースを追加してください").font(.callout).foregroundStyle(.secondary)
                }
            }
        } actions: {
            Menu { addMenu } label: { Image(systemName: "plus").frame(width: 22, height: 22).contentShape(.rect) }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("ソースを追加").accessibilityLabel("ソースを追加")
            IconButton("minus", "ソースを削除") { if let id = studio.selectedItemID { studio.document.removeItem(id) } }
                .disabled(studio.selectedItem == nil)
            IconButton("chevron.up", "手前へ") { move(by: -1) }
                .disabled(!canMove(by: -1))
            IconButton("chevron.down", "後ろへ") { move(by: 1) }
                .disabled(!canMove(by: 1))
        }
    }

    private func row(_ item: SceneItem, _ source: Source) -> some View {
        HStack(spacing: 7) {
            Image(systemName: source.kind.symbolName).frame(width: 18).foregroundStyle(.secondary)
            EditableName(name: source.name, isEditing: .init(get: { renaming == item.id }, set: { renaming = $0 ? item.id : nil })) { name in
                studio.document.updateSource(source.id) { $0.name = name }
            }
            .opacity(item.isVisible ? 1 : 0.45)
            Spacer(minLength: 4)
            if !studio.document.currentScene.graph.usedNodes.contains(item.id) {
                Image(systemName: "point.topleft.down.to.point.bottomright.curvepath").foregroundStyle(.secondary)
                    .help("出力につながっていません").accessibilityLabel("出力につながっていません")
            }
            if let status = studio.frameInfo.statuses[source.id], let message = status.message {
                Image(systemName: "exclamationmark.circle").foregroundStyle(.orange).help(message)
                    .accessibilityLabel(message)
            }
            toggle(item.isVisible ? "eye" : "eye.slash", item.isVisible ? "隠す" : "表示する") {
                studio.document.updateItem(item.id) { $0.isVisible.toggle() }
            }
            toggle(item.isLocked ? "lock.fill" : "lock.open", item.isLocked ? "ロックを解除" : "ロック") {
                studio.document.updateItem(item.id) { $0.isLocked.toggle() }
            }
        }
    }

    private func toggle(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).frame(width: 18, height: 18).contentShape(.rect) }
            .buttonStyle(.borderless).help(label).accessibilityLabel(label)
    }

    @ViewBuilder private var addMenu: some View {
        Button("Syphon") { studio.addSyphon() }
        Button("画像…") { studio.addImage() }
        Button("単色") { studio.addColor() }
        let placed = Set(studio.document.currentScene.items.map(\.sourceID))
        let others = studio.document.sources.filter { !placed.contains($0.id) }
        if !others.isEmpty {
            Divider()
            Menu("ほかのシーンのソース") {
                ForEach(others) { source in
                    Button(source.name) { studio.selectedItemID = studio.document.place(source.id).id }
                }
            }
        }
    }

    @ViewBuilder private func menu(for item: SceneItem) -> some View {
        Button("名前を変更") { renaming = item.id }
        Button("複製") { studio.duplicate(item) }
        Divider()
        Group {
            Button("画面に合わせる") { studio.fitToScreen(item) }
            Button("中央に置く") { studio.center(item) }
            Button("位置と大きさをリセット") { studio.resetPlacement(item) }
        }
        .disabled(item.isLocked)
        Divider()
        Button(item.isVisible ? "隠す" : "表示する") { studio.document.updateItem(item.id) { $0.isVisible.toggle() } }
        Button(item.isLocked ? "ロックを解除" : "ロック") { studio.document.updateItem(item.id) { $0.isLocked.toggle() } }
        Divider()
        Button("削除", role: .destructive) { studio.document.removeItem(item.id) }
    }

    /// 選択中のソースと、`offset` だけ離れた隣のソース。
    private func neighbor(by offset: Int) -> (item: UUID, other: UUID)? {
        let items = studio.document.currentScene.items
        guard let index = items.firstIndex(where: { $0.id == studio.selectedItemID }),
              items.indices.contains(index + offset) else { return nil }
        return (items[index].id, items[index + offset].id)
    }

    private func canMove(by offset: Int) -> Bool {
        neighbor(by: offset).map { studio.document.currentScene.graph.canReorder($0.item, $0.other) } ?? false
    }

    private func move(by offset: Int) {
        guard let (item, other) = neighbor(by: offset) else { return }
        studio.document.updateGraph {
            if offset < 0 { $0.move(item, inFrontOf: other) } else { $0.move(item, behind: other) }
        }
    }

    private func move(from offsets: IndexSet, to destination: Int) {
        let items = studio.document.currentScene.items
        guard let index = offsets.first, destination != index, destination != index + 1 else { return }
        studio.document.updateGraph {
            if destination > index {
                $0.move(items[index].id, behind: items[destination - 1].id)
            } else {
                $0.move(items[index].id, inFrontOf: items[destination].id)
            }
        }
    }
}
