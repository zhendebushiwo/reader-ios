import SwiftUI

/// 发现页：按书源的 exploreUrl 生成分类，翻页浏览
struct ExploreView: View {
    @EnvironmentObject var store: Store

    @State private var sourceID: UUID?
    @State private var categoryTitle: String?
    @State private var books: [Book] = []
    @State private var page = 1
    @State private var loading = false
    @State private var errorText: String?

    private var exploreSources: [BookSource] {
        store.enabledSources.filter { !Engine.exploreCategories($0).isEmpty }
    }

    private var current: BookSource? {
        exploreSources.first { $0.id == sourceID } ?? exploreSources.first
    }

    private var categories: [Engine.ExploreCategory] {
        current.map { Engine.exploreCategories($0) } ?? []
    }

    private var category: Engine.ExploreCategory? {
        categories.first { $0.title == categoryTitle } ?? categories.first
    }

    var body: some View {
        NavigationStack {
            ZStack {
                PageBackground()
                if exploreSources.isEmpty {
                    EmptyHint(icon: "sparkles", title: "没有可用的发现页",
                              detail: "导入的书源里没有配置 exploreUrl，或书源未启用")
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            header
                            chips
                            content
                            if !books.isEmpty { pager }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            }
            .navigationTitle("发现")
            .onAppear {
                if books.isEmpty, errorText == nil { load(reset: true) }
            }
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Menu {
                ForEach(exploreSources) { s in
                    Button(s.name) {
                        sourceID = s.id
                        categoryTitle = nil
                        load(reset: true)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(current?.name ?? "选择书源")
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10))
                }
                .foregroundColor(Color(white: 0.2))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Capsule().fill(Color.white))
                .overlay(Capsule().stroke(Color(white: 0.9), lineWidth: 1))
            }
            Spacer(minLength: 0)
            Button {
                load(reset: true)
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14))
                    .foregroundColor(Color(white: 0.35))
            }
        }
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(categories) { c in
                    Button {
                        categoryTitle = c.title
                        load(reset: true)
                    } label: {
                        Text(c.title)
                            .font(.system(size: 12, weight: category?.title == c.title ? .semibold : .regular))
                            .foregroundColor(category?.title == c.title ? .white : Color(white: 0.3))
                            .padding(.horizontal, 13)
                            .padding(.vertical, 7)
                            .background(
                                Capsule().fill(category?.title == c.title ? Color(white: 0.22) : Color.white)
                            )
                            .overlay(Capsule().stroke(Color(white: 0.9), lineWidth: category?.title == c.title ? 0 : 1))
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var content: some View {
        if loading {
            VStack(spacing: 10) {
                ProgressView()
                Text("正在加载…").font(.system(size: 12)).foregroundColor(.secondary)
            }
            .frame(maxWidth: .infinity, minHeight: 260)
        } else if let errorText {
            EmptyHint(icon: "wifi.exclamationmark", title: "加载失败", detail: errorText)
                .frame(height: 280)
        } else if books.isEmpty {
            EmptyHint(icon: "books.vertical", title: "这一类没有结果", detail: "换个分类，或换一个书源试试")
                .frame(height: 280)
        } else {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 16) {
                ForEach(books) { b in
                    NavigationLink {
                        BookDetailView(book: b)
                    } label: {
                        BookCoverCell(book: b)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var pager: some View {
        HStack(spacing: 24) {
            Button {
                if page > 1 { page -= 1; load(reset: false) }
            } label: {
                Label("上一页", systemImage: "chevron.left")
                    .font(.system(size: 12))
            }
            .disabled(page <= 1 || loading)

            Text("第 \(page) 页")
                .font(.system(size: 12))
                .foregroundColor(.secondary)

            Button {
                page += 1
                load(reset: false)
            } label: {
                Label("下一页", systemImage: "chevron.right")
                    .font(.system(size: 12))
            }
            .disabled(loading)
        }
        .foregroundColor(Color(white: 0.3))
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity)
    }

    private func load(reset: Bool) {
        guard let src = current, let c = category else { return }
        if reset {
            page = 1
            books = []
            errorText = nil
        }
        loading = true
        let target = page
        Task {
            do {
                let list = try await Engine.exploreAsync(src, category: c, page: target)
                await MainActor.run {
                    books = list
                    loading = false
                    errorText = list.isEmpty ? "规则没匹配到书籍（分类地址可能已变）" : nil
                }
            } catch {
                await MainActor.run {
                    loading = false
                    errorText = error.localizedDescription
                }
            }
        }
    }
}

struct BookCoverCell: View {
    let book: Book

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(white: 0.96))
                if let s = book.coverUrl, let url = URL(string: s) {
                    AsyncImage(url: url) { img in
                        img.resizable().scaledToFill()
                    } placeholder: {
                        Image(systemName: "book.closed")
                            .font(.system(size: 22))
                            .foregroundColor(Color(white: 0.6))
                    }
                } else {
                    Image(systemName: "book.closed")
                        .font(.system(size: 22))
                        .foregroundColor(Color(white: 0.6))
                }
            }
            .aspectRatio(3.0 / 4.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))

            Text(book.name)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(Color(white: 0.15))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            Text(book.author)
                .font(.system(size: 10))
                .foregroundColor(Color(white: 0.55))
                .lineLimit(1)
        }
    }
}
