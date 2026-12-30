import MinamoCore
import SwiftUI

/// 上に OBS と同じ一覧とプレビュー、下に Blender と同じノード編集を並べる。
struct MainView: View {
    @Bindable var studio: Studio

    var body: some View {
        VStack(spacing: 0) {
            CameraBar(studio: studio)
            Divider()
            VSplitView {
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        SceneList(studio: studio).frame(height: 150)
                        Divider()
                        SourceList(studio: studio)
                    }
                    .frame(width: 260)
                    Divider()
                    PreviewView(studio: studio)
                }
                .frame(minHeight: 280, idealHeight: 420)
                HStack(spacing: 0) {
                    NodeEditor(studio: studio)
                    Divider()
                    Inspector(studio: studio).frame(width: 290)
                }
                .frame(minHeight: 220, idealHeight: 380)
            }
        }
        .alert("お知らせ", isPresented: .init(get: { studio.notice != nil }, set: { if !$0 { studio.notice = nil } })) {
            Button("OK") {}
        } message: {
            Text(studio.notice ?? "")
        }
    }
}

/// 仮想カメラの状態と、インストールの操作。
struct CameraBar: View {
    @Bindable var studio: Studio
    @State private var asksRemoval = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol.name).foregroundStyle(symbol.color)
            Text(message).fixedSize(horizontal: false, vertical: true)
            Spacer()
            buttons
            Menu {
                Toggle("テスト映像を流す", isOn: $studio.showsTestPattern)
                Divider()
                Button("仮想カメラを入れ直す") { studio.cameraExtension.install() }
                Button("仮想カメラを削除…") { asksRemoval = true }
                    .disabled(studio.cameraExtension.state == .notInstalled)
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .accessibilityLabel("仮想カメラのメニュー")
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .confirmationDialog("仮想カメラを削除しますか？", isPresented: $asksRemoval) {
            Button("削除", role: .destructive) { studio.cameraExtension.remove() }
        } message: {
            Text("Web会議アプリのカメラ一覧から\(AppInfo.name)が消えます。シーンやソースの設定は残ります。")
        }
    }

    @ViewBuilder private var buttons: some View {
        switch studio.cameraExtension.state {
        case .notInstalled, .failed: Button("仮想カメラを入れる") { studio.cameraExtension.install() }
        case .needsApproval: Button("システム設定を開く") { studio.cameraExtension.openSystemSettings() }
        default: EmptyView()
        }
    }

    private var isSending: Bool { studio.cameraState == .connected }

    private var symbol: (name: String, color: Color) {
        switch studio.cameraExtension.state {
        case .failed: ("exclamationmark.triangle.fill", .orange)
        case .needsApproval, .needsRestart: ("hand.raised.fill", .orange)
        case .installed where isSending: ("video.fill", .green)
        default: ("video.slash", .secondary)
        }
    }

    private var message: String {
        switch studio.cameraExtension.state {
        case .checking: return "仮想カメラを確認しています"
        case .notInstalled: return "仮想カメラがまだ入っていません"
        case .installing: return "仮想カメラを入れています"
        case .needsApproval:
            return "システム設定の「一般」→「ログイン項目と機能拡張」→「カメラ機能拡張」で、\(AppInfo.name)をオンにしてください"
        case .removing: return "仮想カメラを削除しています"
        case .needsRestart: return "Macを再起動すると完了します"
        case .failed(let reason): return "仮想カメラを入れられませんでした: \(reason)"
        case .installed:
            switch studio.cameraState {
            case .connected:
                let pattern = studio.showsTestPattern ? "（テスト映像）" : ""
                return "仮想カメラに出力中\(pattern) \(studio.frameInfo.framesPerSecond)fps"
            case _ where studio.isCameraDenied:
                return "システム設定の「プライバシーとセキュリティ」→「カメラ」で、\(AppInfo.name)をオンにしてください"
            case .disconnected: return "仮想カメラにつないでいます"
            case .failed(let reason): return reason
            }
        }
    }
}

/// 下の欄に共通する、見出しと追加・削除ボタンの並び。
struct Dock<Content: View, Actions: View>: View {
    let title: String
    @ViewBuilder let content: Content
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(spacing: 0) {
            Text(title).font(.headline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12).padding(.vertical, 7)
            Divider()
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            HStack(spacing: 4) { actions }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 7).frame(height: 30)
        }
    }
}

/// メニューから名前を変えられる文字。
struct EditableName: View {
    let name: String
    @Binding var isEditing: Bool
    let onCommit: (String) -> Void

    @State private var draft = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        if isEditing {
            TextField("名前", text: $draft)
                .textFieldStyle(.plain).focused($isFocused)
                .onAppear { draft = name; isFocused = true }
                .onSubmit(commit)
                .onExitCommand { isEditing = false }
                .onChange(of: isFocused) { if !isFocused, isEditing { commit() } }
        } else {
            Text(name).lineLimit(1).truncationMode(.middle)
        }
    }

    private func commit() {
        let trimmed = draft.trimmingCharacters(in: .whitespaces)
        if !trimmed.isEmpty { onCommit(trimmed) }
        isEditing = false
    }
}

/// 欄の下に並べる、アイコンだけのボタン。「−」のような細い絵でも押しやすいように、範囲を広く取る。
struct IconButton: View {
    let symbol: String
    let label: String
    let action: () -> Void

    init(_ symbol: String, _ label: String, action: @escaping () -> Void) {
        self.symbol = symbol
        self.label = label
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol).frame(width: 22, height: 22).contentShape(.rect)
        }
        .buttonStyle(.borderless).help(label).accessibilityLabel(label)
    }
}
