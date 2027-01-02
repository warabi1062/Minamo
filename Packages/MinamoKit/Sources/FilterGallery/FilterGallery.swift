import MinamoCore
import SwiftUI

/// Moving samples of all filters side by side, for checking how they look. Updates when a filter file is saved.
struct FilterGallery: View {
    let engine: RenderEngine

    @State private var entries: [FilterLibrary.Entry] = []
    @State private var query = ""
    @State private var showsOriginal = false

    private struct Section: Identifiable {
        let title: String
        let entries: [FilterLibrary.Entry]
        var id: String { title }
    }

    /// Patterns first, and then the filters by category
    private var sections: [Section] {
        let matches = entries.filter {
            SearchText.matches(query, in: [$0.name, $0.id, $0.definition?.category ?? "", $0.definition?.about ?? "", $0.isPattern ? "模様" : ""])
        }
        let patterns = matches.filter(\.isPattern)
        let groups = Dictionary(grouping: matches.filter { !$0.isPattern }) { $0.definition?.category }
        return (patterns.isEmpty ? [] : [Section(title: "模様（ソース）", entries: patterns)])
            + FilterLibrary.orderedCategories(Array(groups.keys)).map { Section(title: "フィルター › \($0 ?? "その他")", entries: groups[$0] ?? []) }
    }

    var body: some View {
        let sections = sections
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                TextField("名前や効果で探す", text: $query).textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                Toggle("かける前を表示", isOn: $showsOriginal)
                Spacer()
                Text("\(sections.map(\.entries.count).reduce(0, +))件").foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(12)
            Divider()
            ScrollView {
                // Lazy, so that only the filters on screen are drawn
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 16, alignment: .top)], alignment: .leading, spacing: 16) {
                    ForEach(sections) { section in
                        SwiftUI.Section {
                            ForEach(section.entries) { FilterTile(engine: engine, entry: $0, showsOriginal: showsOriginal) }
                        } header: {
                            Text(section.title).font(.title3.bold())
                        }
                    }
                }
                .padding(16)
            }
            .overlay { if sections.isEmpty { Text("見つかりません").foregroundStyle(.secondary) } }
        }
        .onAppear {
            engine.filters.start { entries in Task { @MainActor in self.entries = entries } }
        }
    }
}

private struct FilterTile: View {
    let engine: RenderEngine
    let entry: FilterLibrary.Entry
    let showsOriginal: Bool

    /// Each tile has its own, because a sampler draws one filter at a time
    @State private var sampler: FilterSampler?

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Color.primary.opacity(0.06)
                .aspectRatio(CGFloat(FilterSampler.width) / CGFloat(FilterSampler.height), contentMode: .fit)
                .overlay {
                    if entry.definition == nil {
                        Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.secondary)
                    } else if let sampler {
                        FilterSampleView(sampler: sampler, shows: showsOriginal && !entry.isPattern ? \.original : \.filtered)
                    }
                }
                .clipShape(.rect(cornerRadius: 6))
            Text(entry.name).font(.headline).lineLimit(1)
            Text(entry.id).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            if let error = entry.error {
                Text(error).font(.caption).foregroundStyle(.red).textSelection(.enabled)
            } else if let about = entry.definition?.about {
                Text(about).font(.caption).foregroundStyle(.secondary).lineLimit(2).help(about)
            }
        }
        .task {
            // Compiling the shaders takes a moment, so keep it off the main thread
            let engine = engine
            let made = await Task.detached { try? engine.makeSampler() }.value
            guard !Task.isCancelled else { return }
            made?.show(entry.id)
            sampler = made
        }
        .onDisappear {
            sampler?.show(nil)
            sampler = nil
        }
    }
}
