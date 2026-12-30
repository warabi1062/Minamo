import MinamoCore
import SwiftUI

/// シーンの切り替え。ダブルクリックで名前を変え、ドラッグで並べ替える。
struct SceneTabs: View {
    let studio: Studio
    @State private var renaming: UUID?
    @State private var removing: MinamoCore.Scene?

    var body: some View {
        HStack(spacing: 6) {
            Text("シーン").font(.headline).padding(.trailing, 4)
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) { ForEach(studio.document.scenes) { tab($0) } }
                }
                .scrollIndicators(.hidden)
                .onChange(of: studio.document.currentSceneID) { reader.scrollTo(studio.document.currentSceneID) }
            }
            IconButton("plus", "シーンを追加") { studio.document.addScene() }
            Menu { menu(for: studio.document.currentScene) } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help("今のシーンの操作").accessibilityLabel("今のシーンの操作")
        }
        .padding(.horizontal, 12).frame(height: 36)
        .confirmationDialog(
            "「\(removing?.name ?? "")」を削除しますか？",
            isPresented: .init(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
        ) { scene in
            Button("削除", role: .destructive) { studio.document.removeScene(scene.id) }
        } message: { _ in
            Text("ほかのシーンで使っていないソースも、一緒に消えます。")
        }
    }

    private func tab(_ scene: MinamoCore.Scene) -> some View {
        let isCurrent = scene.id == studio.document.currentSceneID
        return HStack(spacing: 6) {
            EditableName(name: scene.name, isEditing: editing(scene.id)) { name in update(scene.id) { $0.name = name } }
                .frame(minWidth: renaming == scene.id ? 100 : nil, maxWidth: 200)
        }
        .fixedSize()
        .padding(.horizontal, 12).frame(height: 24)
        .foregroundStyle(isCurrent && renaming != scene.id ? Color.white : .primary)
        .background(isCurrent && renaming != scene.id ? Color.accentColor : .primary.opacity(0.08), in: .rect(cornerRadius: 6))
        .contentShape(.rect)
        .onTapGesture { studio.selectScene(scene.id) }
        .simultaneousGesture(TapGesture(count: 2).onEnded { renaming = scene.id })
        .draggable(scene.id.uuidString)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first.flatMap(UUID.init(uuidString:)) else { return false }
            return move(id, to: scene.id)
        }
        .contextMenu { menu(for: scene) }
        .accessibilityElement(children: renaming == scene.id ? .contain : .combine)
        .accessibilityAddTraits(isCurrent ? [.isButton, .isSelected] : .isButton)
        .id(scene.id)
    }

    /// `id` を、`target` のある場所に動かす。
    private func move(_ id: UUID, to target: UUID) -> Bool {
        let scenes = studio.document.scenes
        guard let from = scenes.firstIndex(where: { $0.id == id }), let to = scenes.firstIndex(where: { $0.id == target }),
              from != to else { return false }
        studio.document.scenes.move(fromOffsets: [from], toOffset: to > from ? to + 1 : to)
        return true
    }

    @ViewBuilder private func menu(for scene: MinamoCore.Scene) -> some View {
        Button("名前を変更") { renaming = scene.id }
        Button("複製") { _ = studio.document.duplicateScene(scene.id) }
        Divider()
        Button("削除…", role: .destructive) { removing = scene }.disabled(studio.document.scenes.count < 2)
    }

    private func editing(_ id: UUID) -> Binding<Bool> {
        Binding { renaming == id } set: { renaming = $0 ? id : nil }
    }

    private func update(_ id: UUID, _ change: (inout MinamoCore.Scene) -> Void) {
        guard let index = studio.document.scenes.firstIndex(where: { $0.id == id }) else { return }
        change(&studio.document.scenes[index])
    }
}
