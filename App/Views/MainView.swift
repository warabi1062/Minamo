import MinamoCore
import SwiftUI

/// An OBS-style preview and a Blender-style node editor, in the chosen layout.
struct MainView: View {
    @Bindable var studio: Studio
    let layout: WindowLayout
    /// The preview's share when the divider was grabbed
    @State private var draggedFraction = 0.0

    var body: some View {
        VStack(spacing: 0) {
            CameraNotice(studio: studio)
            GeometryReader { panes(in: $0.size) }
        }
        .alert("お知らせ", isPresented: .init(get: { studio.notice != nil }, set: { if !$0 { studio.notice = nil } })) {
            Button("OK") {}
        } message: {
            Text(studio.notice ?? "")
        }
    }

    /// Keeps the same views and only moves them when the layout changes, so that the node editor's scroll position and so on survive.
    private func panes(in size: CGSize) -> some View {
        let arrangement = layout.arrangement
        let panes = arrangement.panes(in: size, fraction: layout.fraction)
        return ZStack(alignment: .topLeading) {
            if let frame = panes.preview { PreviewView(studio: studio).placed(in: frame) }
            if let frame = panes.nodes { NodeEditor(studio: studio, arrangement: arrangement).placed(in: frame) }
            if let frame = panes.divider, let axis = arrangement.axis {
                PaneDivider(axis: axis) {
                    draggedFraction = layout.fraction
                } onDrag: {
                    layout.fraction = arrangement.fraction(dragging: draggedFraction, by: $0, in: size)
                } onReset: {
                    layout.resetFraction()
                }
                .placed(in: frame.insetBy(
                    dx: axis == .horizontal ? -PaneDivider.reach : 0, dy: axis == .vertical ? -PaneDivider.reach : 0))
            }
        }
    }
}

private extension View {
    func placed(in frame: CGRect) -> some View {
        self.frame(width: frame.width, height: frame.height).offset(x: frame.minX, y: frame.minY)
    }
}

/// A notice shown only when the user has to do something to use the virtual camera.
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
        case .notInstalled, .failed: Button("仮想カメラをインストール") { studio.cameraExtension.install() }
        case .needsApproval: Button("システム設定を開く") { studio.cameraExtension.openSystemSettings() }
        default: EmptyView()
        }
    }

    private var isWarning: Bool {
        switch studio.cameraExtension.state {
        case .notInstalled, .installing: false
        default: true
        }
    }

    private var message: String? {
        switch studio.cameraExtension.state {
        case .checking: return nil
        case .notInstalled: return "仮想カメラがまだインストールされていません"
        case .installing: return "仮想カメラをインストールしています"
        case .needsApproval:
            return "システム設定の「一般」→「ログイン項目」→「機能拡張」で、\(AppInfo.name)の ⓘ を押してオンにしてください"
        case .needsRestart: return "Macを再起動すると完了します"
        case .failed(let reason): return "仮想カメラをインストールできませんでした。\(reason)"
        case .installed:
            switch studio.cameraState {
            case .connected: return nil
            case _ where studio.isCameraDenied:
                return "システム設定の「プライバシーとセキュリティ」→「カメラ」で、\(AppInfo.name)をオンにしてください"
            case .disconnected:
                return studio.needsRestart ? "仮想カメラを使うには、Macを再起動してください" : nil
            case .failed(let reason): return reason
            }
        }
    }
}

/// Buttons at the right end of the title bar: output size and frame rate, and window layout.
struct TitlebarStatus: View {
    static let size = CGSize(width: 190, height: 28)
    @Bindable var studio: Studio
    @Bindable var layout: WindowLayout

    var body: some View {
        HStack(spacing: 6) {
            Menu {
                Picker("大きさ", selection: $studio.outputSize) {
                    ForEach(OutputSize.allCases, id: \.self) { Text($0.label) }
                }
                .pickerStyle(.inline)
                Picker("コマ数", selection: $studio.outputRate) {
                    ForEach(OutputRate.allCases, id: \.self) { Text($0.label) }
                }
                .pickerStyle(.inline)
            } label: {
                Text("\(studio.outputSize.label)・\(studio.outputRate.label)")
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("仮想カメラに出す大きさとコマ数")
            Menu {
                Picker("レイアウト", selection: $layout.arrangement) {
                    ForEach(PaneArrangement.allCases, id: \.self) { Label($0.label, systemImage: $0.symbolName) }
                }
                .pickerStyle(.inline).labelStyle(.titleAndIcon)
            } label: {
                Label("レイアウト", systemImage: layout.arrangement.symbolName).labelStyle(.iconOnly)
            }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("レイアウト")
        }
        .font(.callout)
        .padding(.trailing, 14)
        .frame(width: Self.size.width, height: Self.size.height, alignment: .trailing)
    }
}

/// An icon-only button, with a large hit area so that thin icons such as "−" are easy to click.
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
