import SwiftUI

/// 换源：用书名在其它已启用书源里再搜一遍，挑能读的那本
struct SwitchSourceSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    let book: Book

    @State private var candidates: [Book] = []
    @State private var loading = true
    @State private var progress = ""

    var body: some View {
        NavigationStack {
            ZStack {
                PageBackground()
                VStack(spacing: 0) {
                    if loading {
                        VStack(spacing: 10) {
                            ProgressView()
                            Text(progress.isEmpty ? "正在搜索其它书源…" : progress)
                                .font(.system(size: 12))
                                .foregroundColor(.secondary)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else if candidates.isEmpty {
                        EmptyHint(icon: "arrow.triangle.swap",
                                  title: "没有找到可换的源",
                                  detail: "书名在其它书源里没搜到，或那些源都读不了。可以回书源管理多启用几个源。")
                            .frame(maxHeight: .infinity)
                    } else {
                        List {
                            ForEach(candidates) { b in
                                NavigationLink {
                                    BookDetailView(book: b)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(b.name)
                                            .font(.system(size: 14, weight: .medium))
                                        HStack(spacing: 8) {
                                            Text(b.sourceName)
                                                .font(.system(size: 11))
                                                .foregroundColor(Color(red: 0.16, green: 0.45, blue: 0.72))
                                            if let c = b.lastChapter, !c.isEmpty {
                                                Text(c)
                                                    .font(.system(size: 11))
                                                    .foregroundColor(.secondary)
                                                    .lineLimit(1)
                                            }
                                        }
                                    }
                                    .padding(.vertical, 4)
                                }
                            }
                        }
                        .listStyle(.plain)
                        .scrollContentBackground(.hidden)
                    }
                }
            }
            .navigationTitle("换源 · \(book.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") { dismiss() }
                }
            }
            .task { await run() }
        }
    }

    private func run() async {
        let sources = store.enabledSources.filter { $0.id != book.sourceID }
        let target = normalize(book.name)
        var found: Set<UUID> = [book.sourceID]
        candidates = []
        loading = true
        for (i, src) in sources.enumerated() {
            if Task.isCancelled { break }
            await MainActor.run { progress = "已搜 \(i)/\(sources.count)：\(src.name)" }
            guard let list = try? await Engine.searchAsync(src, key: book.name, page: 1) else { continue }
            if let hit = list.first(where: { b in
                let n = normalize(b.name)
                return n == target || n.contains(target) || target.contains(n)
            }) {
                guard !found.contains(hit.sourceID) else { continue }
                found.insert(hit.sourceID)
                await MainActor.run {
                    var b = hit
                    b.intro = b.intro ?? book.intro
                    candidates.append(b)
                }
            }
        }
        await MainActor.run {
            loading = false
            progress = ""
        }
    }

    private func normalize(_ s: String) -> String {
        var t = s
        for c in ["《", "》", "（", "）", "(", ")", "【", "】", "·", " ", "\u{3000}"] {
            t = t.replacingOccurrences(of: c, with: "")
        }
        return t.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
