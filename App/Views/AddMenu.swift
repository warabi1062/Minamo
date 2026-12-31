import MinamoCore
import SwiftUI

/// 追加メニューの 1 項目。
struct AddEntry: Identifiable {
    enum Section: CaseIterable {
        case source, otherScenes, filter, sharedFilter, merge, value

        var title: String {
            switch self {
            case .source: "ソース"
            case .otherScenes: "ほかのシーンのソース"
            case .filter: "フィルター"
            case .sharedFilter: "既存のフィルターと設定を共有"
            case .merge: "合成"
            case .value: "値と周期"
            }
        }

        /// 数が増えやすいので、メニューでは 1 段下げる
        var isNested: Bool { self == .otherScenes || self == .sharedFilter }
    }

    let id = UUID()
    let title: String
    let section: Section
    /// 日本語入力にしなくても探せるように、名前のほかに照らす文字
    let keyword: String
    let action: () -> Void
}

/// 名前を打って絞り込める追加メニュー。↑↓ で選び、Return で決める。
struct AddMenu: View {
    let entries: [AddEntry]
    /// 選んだもの。Escape でやめたときは nil
    let onChoose: (AddEntry?) -> Void

    @State private var query = ""
    @State private var selection = 0
    @FocusState private var isFocused: Bool

    private var matches: [AddEntry] {
        AddEntry.Section.allCases.flatMap { section in
            entries.filter { $0.section == section && SearchText.matches(query, in: [$0.title, $0.keyword]) }
        }
    }

    var body: some View {
        let matches = matches
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField("名前で探す", text: $query)
                    .textFieldStyle(.plain).focused($isFocused)
                    .onSubmit { if matches.indices.contains(selection) { onChoose(matches[selection]) } }
                    .onKeyPress(.downArrow) { move(1, in: matches) }
                    .onKeyPress(.upArrow) { move(-1, in: matches) }
                    .onExitCommand { onChoose(nil) }
            }
            .padding(10)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(matches.enumerated()), id: \.element.id) { index, entry in
                            if index == 0 || matches[index - 1].section != entry.section {
                                Text(entry.section.title).font(.caption).foregroundStyle(.secondary)
                                    .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 2)
                            }
                            row(entry, isSelected: index == selection).onHover { if $0 { selection = index } }
                        }
                    }
                    .padding(.horizontal, 6).padding(.bottom, 6)
                }
                .onChange(of: selection) { if matches.indices.contains(selection) { reader.scrollTo(matches[selection].id) } }
            }
            .overlay { if matches.isEmpty { Text("見つかりません").foregroundStyle(.secondary) } }
        }
        .frame(width: 240, height: 320)
        .onAppear { isFocused = true }
        .onChange(of: query) { selection = 0 }
    }

    private func row(_ entry: AddEntry, isSelected: Bool) -> some View {
        Button { onChoose(entry) } label: {
            Text(entry.title).lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.vertical, 4)
                .foregroundStyle(isSelected ? Color.white : .primary)
                .background(isSelected ? Color.accentColor : .clear, in: .rect(cornerRadius: 5))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
    }

    private func move(_ offset: Int, in matches: [AddEntry]) -> KeyPress.Result {
        selection = min(max(selection + offset, 0), max(matches.count - 1, 0))
        return .handled
    }
}
