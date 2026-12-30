import MinamoCore
import SwiftUI

/// 上にシーンのタブと OBS と同じプレビュー、下に Blender と同じノード編集を並べる。
struct MainView: View {
    @Bindable var studio: Studio

    var body: some View {
        VStack(spacing: 0) {
            CameraNotice(studio: studio)
            VSplitView {
                VStack(spacing: 0) {
                    SceneTabs(studio: studio)
                    Divider()
                    PreviewView(studio: studio)
                }
                .frame(minHeight: 280, idealHeight: 420)
                NodeEditor(studio: studio)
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

/// 仮想カメラを使うために、してもらうことがあるときだけ出す知らせ。
struct CameraNotice: View {
    let studio: Studio

    var body: some View {
        if let message {
            HStack(spacing: 10) {
                Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "video.slash")
                    .foregroundStyle(isWarning ? .orange : .secondary)
                Text(message).fixedSize(horizontal: false, vertical: true)
                Spacer()
                button
            }
            .padding(.horizontal, 14).padding(.vertical, 9)
            Divider()
        }
    }

    @ViewBuilder private var button: some View {
        switch studio.cameraExtension.state {
        case .notInstalled, .failed: Button("仮想カメラを入れる") { studio.cameraExtension.install() }
        case .needsApproval: Button("システム設定を開く") { studio.cameraExtension.openSystemSettings() }
        case .installed where studio.needsRelaunch: Button("開き直す") { studio.relaunch() }
        default: EmptyView()
        }
    }

    private var isWarning: Bool {
        switch studio.cameraExtension.state {
        case .notInstalled, .installing, .removing: false
        default: true
        }
    }

    private var message: String? {
        switch studio.cameraExtension.state {
        case .checking: return nil
        case .notInstalled: return "仮想カメラがまだ入っていません"
        case .installing: return "仮想カメラを入れています"
        case .needsApproval:
            return "システム設定の「一般」→「ログイン項目」→「機能拡張」で、\(AppInfo.name)の ⓘ を押してオンにしてください"
        case .removing: return "仮想カメラを削除しています"
        case .needsRestart: return "Macを再起動すると完了します"
        case .failed(let reason): return "仮想カメラを入れられませんでした: \(reason)"
        case .installed:
            switch studio.cameraState {
            case .connected: return nil
            case _ where studio.isCameraDenied:
                return "システム設定の「プライバシーとセキュリティ」→「カメラ」で、\(AppInfo.name)をオンにしてください"
            case .disconnected:
                return studio.needsRelaunch ? "仮想カメラが新しくなりました。\(AppInfo.name)を開き直すとつながります" : nil
            case .failed(let reason): return reason
            }
        }
    }
}

/// タイトルバーの右端に出すフレームレート。仮想カメラに出ていない間は消える。
struct FrameRateLabel: View {
    static let size = CGSize(width: 180, height: 28)
    let studio: Studio

    var body: some View {
        HStack(spacing: 6) {
            if studio.cameraExtension.state == .installed, studio.cameraState == .connected {
                // 流したままになっているのに気づけるようにする
                if studio.showsTestPattern { Text("テスト映像").foregroundStyle(.orange) }
                Text("\(studio.frameInfo.framesPerSecond) fps").monospacedDigit().foregroundStyle(.secondary)
            }
        }
        .font(.callout)
        .padding(.trailing, 14)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .trailing)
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
                .onAppear { draft = name }
                // ダブルクリックの処理が終わってからでないと、焦点が当たらない
                .task {
                    try? await Task.sleep(for: .milliseconds(50))
                    isFocused = true
                }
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

/// アイコンだけのボタン。「−」のような細い絵でも押しやすいように、範囲を広く取る。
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
