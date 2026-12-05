import SwiftUI

// MARK: - 书架

struct LibraryView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        NavigationStack {
            ZStack {
                PageBackground()
                if store.books.isEmpty {
                    EmptyHint(icon: "books.vertical", title: "书架还是空的", detail: "去「搜索」里输入书名，从书源中找一本加进来")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 12) {
                            ForEach(store.books) { book in
                                NavigationLink {
                                    BookDetailView(book: book)
                                } label: {
                                    BookRow(book: book)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        store.removeBook(book)
                                    } label: { Label("移出书架", systemImage: "trash") }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                    }
                }
            }
            .navigationTitle("书架")
            .navigationBarTitleDisplayMode(.large)
        }
    }
}

struct BookRow: View {
    let book: Book

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(LinearGradient(colors: [Color(white: 0.94), Color(white: 0.88)],
                                         startPoint: .top, endPoint: .bottom))
                if let c = book.coverUrl, let u = URL(string: c) {
                    AsyncImage(url: u) { img in
                        img.resizable().scaledToFill()
                    } placeholder: {
                        Image(systemName: "book.closed")
                            .font(.system(size: 20, weight: .light))
                            .foregroundColor(Color(white: 0.62))
                    }
                    .frame(width: 52, height: 72)
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    Image(systemName: "book.closed")
                        .font(.system(size: 20, weight: .light))
                        .foregroundColor(Color(white: 0.62))
                }
            }
            .frame(width: 52, height: 72)

            VStack(alignment: .leading, spacing: 6) {
                Text(book.name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundColor(Color(white: 0.13))
                    .lineLimit(1)
                Text(book.author.isEmpty ? book.sourceName : book.author)
                    .font(.system(size: 12))
                    .foregroundColor(Color(white: 0.55))
                    .lineLimit(1)
                if let lc = book.lastChapter, !lc.isEmpty {
                    Text(lc)
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.62))
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
            Text(book.sourceName)
                .font(.system(size: 10))
                .foregroundColor(Color(white: 0.58))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color(white: 0.96)))
        }
        .padding(12)
        .glassCard()
    }
}

// MARK: - 搜索

struct SearchView: View {
    @EnvironmentObject var store: Store
    @State private var query = ""
    @State private var results: [Book] = []
    @State private var searching = false
    @State private var searched = false

    var body: some View {
        NavigationStack {
            ZStack {
                PageBackground()
                VStack(spacing: 0) {
                    HStack(spacing: 10) {
                        HStack(spacing: 8) {
                            Image(systemName: "magnifyingglass")
                                .foregroundColor(Color(white: 0.6))
                            TextField("搜索书名 / 作者", text: $query)
                                .font(.system(size: 14))
                                .submitLabel(.search)
                                .onSubmit { runSearch() }
                            if !query.isEmpty {
                                Button { query = ""; results = []; searched = false } label: {
                                    Image(systemName: "xmark.circle.fill").foregroundColor(Color(white: 0.75))
                                }
                            }
                        }
                        .padding(.horizontal, 12)
                        .frame(height: 40)
                        .glassCard(radius: 20)

                        Button {
                            runSearch()
                        } label: {
                            Text("搜索")
                                .font(.system(size: 14, weight: .medium))
                                .foregroundColor(.white)
                                .padding(.horizontal, 16)
                                .frame(height: 40)
                                .background(Capsule().fill(Color(white: 0.16)))
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)

                    Text("已启用书源 \(store.enabledSources.count) 个")
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.6))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 20)
                        .padding(.top, 8)

                    if searching {
                        Spacer()
                        ProgressView("正在检索书源…")
                        Spacer()
                    } else if !results.isEmpty {
                        ScrollView {
                            LazyVStack(spacing: 10) {
                                ForEach(results) { book in
                                    HStack(spacing: 12) {
                                        NavigationLink {
                                            BookDetailView(book: book)
                                        } label: {
                                            BookRow(book: book)
                                        }
                                        .buttonStyle(.plain)

                                        Button {
                                            store.addBook(book)
                                        } label: {
                                            Image(systemName: store.books.contains(where: { $0.bookUrl == book.bookUrl }) ? "checkmark" : "plus")
                                                .font(.system(size: 13, weight: .semibold))
                                                .foregroundColor(Color(white: 0.2))
                                                .frame(width: 34, height: 34)
                                                .glassCard(radius: 17)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                        }
                    } else if searched {
                        EmptyHint(icon: "questionmark.circle", title: "没有找到结果", detail: "换个关键词，或检查书源是否可用")
                    } else {
                        EmptyHint(icon: "sparkle.magnifyingglass", title: "多源并行搜索", detail: "输入书名，在所有已启用书源里同时查找")
                    }
                }
            }
            .navigationTitle("搜索")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    private func runSearch() {
        let key = query.trimmingCharacters(in: .whitespaces)
        guard !key.isEmpty else { return }
        results = []
        searched = true
        searching = true
        let group = DispatchGroup()
        var all: [Book] = []
        let lock = NSLock()
        for src in store.enabledSources {
            group.enter()
            Engine.search(src, key: key) { books in
                lock.lock()
                all.append(contentsOf: books)
                lock.unlock()
                group.leave()
            }
        }
        group.notify(queue: .main) {
            results = all
            searching = false
        }
    }
}

// MARK: - 详情 / 目录

struct BookDetailView: View {
    @EnvironmentObject var store: Store
    let book: Book
    @State private var chapters: [Chapter] = []
    @State private var loading = true
    @State private var showSwitch = false

    private var source: BookSource? {
        store.sources.first { $0.id == book.sourceID }
    }

    var body: some View {
        ZStack {
            PageBackground()
            VStack(spacing: 0) {
                header
                if loading {
                    Spacer()
                    ProgressView("正在读取目录…")
                    Spacer()
                } else if chapters.isEmpty {
                    EmptyHint(icon: "list.bullet", title: "目录为空", detail: "该书源的目录规则可能不兼容，可换一个书源")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(chapters) { ch in
                                NavigationLink {
                                    ReaderView(book: book, chapters: chapters, startIndex: ch.index)
                                } label: {
                                    ChapterRow(chapter: ch)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("换源") { showSwitch = true }
                    .font(.system(size: 13, weight: .medium))
            }
        }
        .sheet(isPresented: $showSwitch) {
            SwitchSourceSheet(book: book).environmentObject(store)
        }
        .onAppear(perform: loadTOC)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 14) {
                Text(book.name)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundColor(Color(white: 0.12))
                Spacer()
                Button {
                    store.addBook(book)
                } label: {
                    Text(store.books.contains(where: { $0.bookUrl == book.bookUrl }) ? "已在书架" : "加入书架")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(.white)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(Capsule().fill(Color(white: 0.16)))
                }
            }
            Text("\(book.author.isEmpty ? "佚名" : book.author) · \(book.sourceName)")
                .font(.system(size: 12))
                .foregroundColor(Color(white: 0.55))
            if let intro = book.intro, !intro.isEmpty {
                Text(intro)
                    .font(.system(size: 12))
                    .foregroundColor(Color(white: 0.5))
                    .lineLimit(3)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func loadTOC() {
        guard chapters.isEmpty else { loading = false; return }
        guard let src = source else { loading = false; return }
        Engine.chapters(src, book: book) { list in
            chapters = list
            loading = false
        }
    }
}

struct ChapterRow: View {
    @EnvironmentObject var store: Store
    let chapter: Chapter

    var body: some View {
        HStack(spacing: 10) {
            Text(chapter.title)
                .font(.system(size: 13))
                .foregroundColor(Color(white: 0.25))
                .lineLimit(1)
            Spacer(minLength: 0)
            if store.favorites.contains(chapter.url) {
                Image(systemName: "star.fill")
                    .font(.system(size: 10))
                    .foregroundColor(Color(red: 0.85, green: 0.65, blue: 0.2))
            }
        }
        .padding(.vertical, 11)
        .padding(.horizontal, 4)
        .overlay(
            Rectangle().fill(Color(white: 0.93)).frame(height: 0.5),
            alignment: .bottom
        )
    }
}
