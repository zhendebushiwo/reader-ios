import SwiftUI

extension Color {
    init(hex: String) {
        var s = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("#") { s.removeFirst() }
        var v: UInt64 = 0
        Scanner(string: s).scanHexInt64(&v)
        let r = Double((v >> 16) & 0xFF) / 255
        let g = Double((v >> 8) & 0xFF) / 255
        let b = Double(v & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}

struct ReaderView: View {
    @EnvironmentObject var store: Store
    let book: Book
    let chapters: [Chapter]

    @State private var index: Int
    @State private var text: String = ""
    @State private var loading = true
    @State private var showSettings = false

    init(book: Book, chapters: [Chapter], startIndex: Int) {
        self.book = book
        self.chapters = chapters
        _index = State(initialValue: max(0, min(startIndex, max(0, chapters.count - 1))))
    }

    private var theme: ReaderTheme { ReaderTheme.named(store.settings.theme) }
    private var chapter: Chapter { chapters[index] }

    var body: some View {
        ZStack {
            Color(hex: theme.background).ignoresSafeArea()

            ScrollView {
                VStack(alignment: .leading, spacing: store.settings.paragraphSpacing) {
                    Text(chapter.title)
                        .font(.system(size: store.settings.fontSize + 3, weight: .semibold))
                        .foregroundColor(Color(hex: theme.text))
                        .padding(.bottom, 6)

                    if loading {
                        HStack {
                            Spacer()
                            ProgressView().padding(.top, 40)
                            Spacer()
                        }
                    } else {
                        Text(text)
                            .font(readerFont(store.settings.fontStyle, store.settings.fontSize))
                            .lineSpacing(store.settings.lineSpacing)
                            .foregroundColor(Color(hex: theme.text))
                            .textSelection(.enabled)
                    }
                }
                .padding(.horizontal, store.settings.padding)
                .padding(.top, 18)
                .padding(.bottom, 110)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack {
                Spacer()
                bottomBar
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showSettings = true } label: {
                    Image(systemName: "textformat.size")
                        .foregroundColor(Color(hex: theme.secondary))
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    store.toggleFavorite(chapter)
                } label: {
                    Image(systemName: store.favorites.contains(chapter.url) ? "star.fill" : "star")
                        .foregroundColor(store.favorites.contains(chapter.url) ? Color(red: 0.85, green: 0.65, blue: 0.2) : Color(hex: theme.secondary))
                }
            }
        }
        .sheet(isPresented: $showSettings) {
            ReaderSettingsPanel()
                .presentationDetents([.height(380), .medium])
                .presentationBackground(.ultraThinMaterial)
        }
        .onAppear { load() }
        .onChange(of: index) { _, _ in load() }
    }

    private var bottomBar: some View {
        HStack(spacing: 14) {
            Button { go(-1) } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 44, height: 40)
            }
            .disabled(index == 0)

            VStack(spacing: 2) {
                Text("\(index + 1) / \(chapters.count)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color(hex: theme.secondary))
                Slider(value: Binding(
                    get: { Double(index) },
                    set: { if Int($0) != index { index = Int($0) } }
                ), in: 0...Double(max(1, chapters.count - 1)))
                    .tint(Color(hex: theme.secondary))
                    .frame(height: 16)
            }

            Button { go(1) } label: {
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 44, height: 40)
            }
            .disabled(index >= chapters.count - 1)
        }
        .foregroundColor(Color(hex: theme.text))
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .glassCard(radius: 22)
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
    }

    private func go(_ delta: Int) {
        let next = index + delta
        guard next >= 0, next < chapters.count else { return }
        index = next
    }

    private func load() {
        loading = true
        text = ""
        store.progress[book.bookUrl] = index
        guard let src = store.sources.first(where: { $0.id == book.sourceID }) else {
            loading = false
            text = "找不到该书源，可能已被删除。"
            return
        }
        let ch = chapters[index]
        Engine.content(src, chapter: ch) { body in
            text = store.clean(body)
            loading = false
        }
    }
}

// MARK: - 阅读设置面板

struct ReaderSettingsPanel: View {
    @EnvironmentObject var store: Store

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("阅读排版")
                .font(.system(size: 15, weight: .semibold))
                .padding(.top, 16)

            sliderRow("字号", value: Binding(
                get: { store.settings.fontSize },
                set: { store.settings.fontSize = $0 }
            ), range: 13...28, suffix: "px")

            sliderRow("行距", value: Binding(
                get: { store.settings.lineSpacing },
                set: { store.settings.lineSpacing = $0 }
            ), range: 2...20, suffix: "px")

            sliderRow("段距", value: Binding(
                get: { store.settings.paragraphSpacing },
                set: { store.settings.paragraphSpacing = $0 }
            ), range: 4...28, suffix: "px")

            HStack(spacing: 8) {
                themeChip("原始白", "white")
                themeChip("微信", "wechat")
                themeChip("番茄", "tomato")
                themeChip("夜间", "dark")
            }

            HStack(spacing: 8) {
                fontChip("系统", "system")
                fontChip("宋体", "song")
                fontChip("黑体", "hei")
                fontChip("楷体", "kai")
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
    }

    private func sliderRow(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, suffix: String) -> some View {
        VStack(spacing: 4) {
            HStack {
                Text(title).font(.system(size: 12)).foregroundColor(.secondary)
                Spacer()
                Text("\(Int(value.wrappedValue))\(suffix)")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundColor(.secondary)
            }
            Slider(value: value, in: range)
                .tint(Color(white: 0.25))
        }
    }

    private func themeChip(_ title: String, _ key: String) -> some View {
        Button {
            store.settings.theme = key
        } label: {
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundColor(store.settings.theme == key ? .white : Color(white: 0.25))
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(store.settings.theme == key ? Color(white: 0.16) : Color.white)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color(white: 0.88), lineWidth: 0.8))
                )
        }
        .buttonStyle(.plain)
    }

    private func fontChip(_ title: String, _ key: String) -> some View {
        Button {
            store.settings.fontStyle = key
        } label: {
            Text(title)
                .font(readerFont(key, 12))
                .foregroundColor(store.settings.fontStyle == key ? .white : Color(white: 0.25))
                .frame(maxWidth: .infinity)
                .frame(height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(store.settings.fontStyle == key ? Color(white: 0.16) : Color.white)
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color(white: 0.88), lineWidth: 0.8))
                )
        }
        .buttonStyle(.plain)
    }
}
