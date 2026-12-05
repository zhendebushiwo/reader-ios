import SwiftUI

// MARK: - 书源管理

struct SourcesView: View {
    @EnvironmentObject var store: Store
    @State private var showImport = false
    @State private var pasteText = ""
    @State private var importURL = ""
    @State private var importMode: ImportMode = .text
    @State private var importMsg: String?
    @State private var showFile = false
    @State private var results: [UUID: String] = [:]
    @State private var alertMsg: String?
    @State private var loginTarget: BookSource?

    var body: some View {
        ZStack {
            PageBackground()
            ScrollView {
                LazyVStack(spacing: 10) {
                    if store.sources.isEmpty {
                        EmptyHint(icon: "tray.and.arrow.down", title: "还没有书源", detail: "粘贴阅读3.0（legado）书源 JSON，或从文件导入")
                            .frame(height: 340)
                    }
                    ForEach(store.sources) { s in
                        sourceCard(s)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
        }
        .navigationTitle("书源管理")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button {
                        results = [:]
                        store.validateAll()
                    } label: { Label("全部校验", systemImage: "checkmark.seal") }
                    Button { showImport = true; importMsg = nil } label: { Label("导入书源（文本/链接/文件）", systemImage: "square.and.arrow.down") }
                    Button { showFile = true } label: { Label("从文件导入", systemImage: "folder") }
                } label: {
                    Image(systemName: "plus")
                }
            }
        }
        .sheet(isPresented: $showImport) { importSheet }
        .sheet(item: $loginTarget) { src in
            LoginSheet(source: src) { cookies in
                store.setLogin(src.id, cookies: cookies)
                alertMsg = cookies.isEmpty ? "没有捕获到登录 Cookie" : "登录态已保存（\(cookies.count) 个 Cookie）"
            }
        }
        .fileImporter(isPresented: $showFile, allowedContentTypes: [.json, .text, .data]) { result in
            switch result {
            case .success(let url):
                _ = url.startAccessingSecurityScopedResource()
                if let data = try? Data(contentsOf: url),
                   let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .nonLossyASCII) {
                    let r = store.importReport(json: text)
                    importMsg = r.message
                    alertMsg = r.message
                } else {
                    alertMsg = "文件读取失败"
                }
                url.stopAccessingSecurityScopedResource()
            case .failure:
                alertMsg = "文件选择失败"
            }
        }
        .alert(item: Binding(get: { alertMsg.map { AlertItem(text: $0) } }, set: { if $0 == nil { alertMsg = nil } })) { item in
            Alert(title: Text(item.text))
        }
    }

    private func sourceCard(_ s: BookSource) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(s.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundColor(Color(white: 0.15))
                    Text(s.url)
                        .font(.system(size: 10))
                        .foregroundColor(Color(white: 0.58))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Toggle("", isOn: Binding(
                    get: { s.enabled },
                    set: { _ in store.toggleSource(s) }
                ))
                .labelsHidden()
                .tint(Color(white: 0.3))
            }
            HStack(spacing: 8) {
                if let group = s.group, !group.isEmpty {
                    Text(group)
                        .font(.system(size: 10))
                        .foregroundColor(Color(white: 0.5))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(Capsule().fill(Color(white: 0.95)))
                }
                if let r = results[s.id] ?? s.statusDetail.map({ $0 }) {
                    Text(r)
                        .font(.system(size: 10))
                        .foregroundColor(color(for: results[s.id] == nil ? s.status : nil))
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if s.loginUrl?.isEmpty == false {
                    Button(s.loginInfo?.isEmpty == false ? "已登录" : "登录") {
                        loginTarget = s
                    }
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(Color(red: 0.15, green: 0.45, blue: 0.75))
                }

                Button("校验") {
                    results[s.id] = "校验中…"
                    Task {
                        let report = await Validator.check(s)
                        results[s.id] = report.text
                        store.setStatus(s.id, report)
                    }
                }
                .font(.system(size: 11, weight: .medium))
                .foregroundColor(Color(white: 0.25))

                Button {
                    store.deleteSource(s)
                } label: {
                    Image(systemName: "trash")
                        .font(.system(size: 11))
                        .foregroundColor(Color(white: 0.6))
                }
            }
        }
        .padding(12)
        .glassCard(radius: 16)
    }

    private func color(for status: String?) -> Color {
        switch status {
        case "ready": return Color(red: 0.18, green: 0.55, blue: 0.30)
        case "limited": return Color(red: 0.75, green: 0.52, blue: 0.10)
        case "unreachable": return Color(red: 0.55, green: 0.45, blue: 0.75)
        default: return Color(white: 0.45)
        }
    }

    private var importSheet: some View {
        NavigationStack {
            VStack(spacing: 14) {
                Picker("来源", selection: $importMode) {
                    ForEach(ImportMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                if importMode == .text {
                    TextEditor(text: $pasteText)
                        .font(.system(size: 12, design: .monospaced))
                        .frame(maxHeight: 300)
                        .padding(6)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(white: 0.9), lineWidth: 1))
                    Text("粘贴书源 JSON：单个 {...}、合集 [...]、{\"bookSources\":[...]} 都支持")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if importMode == .link {
                    TextField("https://… 书源合集 / 订阅地址", text: $importURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .font(.system(size: 13))
                        .padding(11)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(white: 0.9), lineWidth: 1))
                    Text("粘贴合集地址后点右上角「抓取」，会自动下载并解析")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Button {
                        showFile = true
                    } label: {
                        Label("选择文件（.json / .txt）", systemImage: "folder")
                            .font(.system(size: 14, weight: .medium))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 16)
                            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(white: 0.9), lineWidth: 1))
                    }
                    Text("从「文件」App 里选书源文件，几 MB 的大合集走这里最稳")
                        .font(.system(size: 11))
                        .foregroundColor(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if let msg = importMsg {
                    Text(msg)
                        .font(.system(size: 12))
                        .foregroundColor(Color(white: 0.35))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle("导入书源")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { showImport = false; pasteText = ""; importURL = ""; importMsg = nil }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button(importMode == .link ? "抓取" : importMode == .file ? "选择文件" : "导入") {
                        runImport()
                    }
                    .fontWeight(.semibold)
                }
            }
        }
    }

    private func runImport() {
        switch importMode {
        case .text:
            let r = store.importReport(json: pasteText)
            importMsg = r.message
            if r.added + r.updated > 0 { pasteText = "" }
        case .link:
            let url = importURL
            importMsg = "正在抓取…"
            Task {
                let n = await store.importSources(urlString: url)
                if n > 0 {
                    importMsg = "已从链接导入 \(n) 个书源"
                    importURL = ""
                } else if n == 0 {
                    importMsg = "链接可访问，但里面没有识别到书源"
                } else {
                    importMsg = "链接抓取失败，检查地址或换个网络"
                }
            }
        case .file:
            showFile = true
        }
    }
}

enum ImportMode: String, CaseIterable, Identifiable {
    case text = "文本"
    case link = "链接"
    case file = "文件"
    var id: String { rawValue }
}

struct AlertItem: Identifiable {
    let id = UUID()
    let text: String
}

// MARK: - 订阅源

struct SubscriptionsView: View {
    @EnvironmentObject var store: Store
    @State private var showAdd = false
    @State private var name = ""
    @State private var url = ""
    @State private var opened: Subscription?
    @State private var items: [FeedItem] = []
    @State private var loading = false

    var body: some View {
        NavigationStack {
            ZStack {
                PageBackground()
                if store.subscriptions.isEmpty {
                    EmptyHint(icon: "dot.radiowaves.left.and.right", title: "还没有订阅源", detail: "添加 RSS / Atom 地址，随时看更新")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(store.subscriptions) { s in
                                Button {
                                    open(s)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(s.name)
                                            .font(.system(size: 14, weight: .semibold))
                                            .foregroundColor(Color(white: 0.15))
                                        Text(s.url)
                                            .font(.system(size: 10))
                                            .foregroundColor(Color(white: 0.58))
                                            .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(12)
                                    .glassCard(radius: 16)
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) {
                                        store.subscriptions.removeAll { $0.id == s.id }
                                    } label: { Label("删除", systemImage: "trash") }
                                }
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                }
            }
            .navigationTitle("订阅")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                }
            }
            .sheet(isPresented: $showAdd) {
                NavigationStack {
                    Form {
                        TextField("名称", text: $name)
                        TextField("RSS 地址", text: $url)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                    }
                    .navigationTitle("添加订阅源")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("取消") { showAdd = false }
                        }
                        ToolbarItem(placement: .topBarTrailing) {
                            Button("添加") {
                                guard !url.isEmpty else { return }
                                store.subscriptions.append(Subscription(name: name.isEmpty ? "订阅" : name, url: url))
                                name = ""; url = ""; showAdd = false
                            }
                        }
                    }
                }
                .presentationDetents([.height(220)])
            }
            .sheet(item: $opened) { s in
                FeedView(sub: s)
            }
        }
    }

    private func open(_ s: Subscription) {
        opened = s
        items = []
        loading = true
        Engine.feed(s.url) { list in
            items = list
            loading = false
        }
    }
}

struct FeedView: View {
    let sub: Subscription
    @Environment(\.dismiss) private var dismiss
    @State private var items: [FeedItem] = []
    @State private var loading = true

    var body: some View {
        NavigationStack {
            ZStack {
                PageBackground()
                if loading {
                    ProgressView("加载中…")
                } else if items.isEmpty {
                    EmptyHint(icon: "doc.text", title: "没有解析到条目", detail: "该地址可能不是标准 RSS/Atom")
                } else {
                    ScrollView {
                        LazyVStack(spacing: 10) {
                            ForEach(items) { it in
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(it.title)
                                        .font(.system(size: 14, weight: .semibold))
                                    if !it.summary.isEmpty {
                                        Text(it.summary)
                                            .font(.system(size: 12))
                                            .foregroundColor(.secondary)
                                            .lineLimit(4)
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(12)
                                .glassCard(radius: 16)
                            }
                        }
                        .padding(16)
                    }
                }
            }
            .navigationTitle(sub.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button("关闭") { dismiss() } }
            }
        }
        .onAppear {
            Engine.feed(sub.url) { list in items = list; loading = false }
        }
    }
}

// MARK: - 替换净化

struct ReplaceRulesView: View {
    @EnvironmentObject var store: Store
    @State private var showAdd = false
    @State private var name = ""
    @State private var pattern = ""
    @State private var replacement = ""

    var body: some View {
        ZStack {
            PageBackground()
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(store.replaceRules) { r in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(r.name)
                                    .font(.system(size: 13, weight: .semibold))
                                Spacer()
                                Toggle("", isOn: Binding(
                                    get: { r.enabled },
                                    set: { v in
                                        if let i = store.replaceRules.firstIndex(where: { $0.id == r.id }) {
                                            store.replaceRules[i].enabled = v
                                        }
                                    }
                                ))
                                .labelsHidden()
                                .tint(Color(white: 0.3))
                            }
                            Text(r.pattern)
                                .font(.system(size: 10, design: .monospaced))
                                .foregroundColor(.secondary)
                                .lineLimit(2)
                        }
                        .padding(12)
                        .glassCard(radius: 16)
                        .contextMenu {
                            Button(role: .destructive) {
                                store.replaceRules.removeAll { $0.id == r.id }
                            } label: { Label("删除", systemImage: "trash") }
                        }
                    }
                }
                .padding(16)
            }
        }
        .navigationTitle("替换净化")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { showAdd = true } label: { Image(systemName: "plus") }
            }
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                Form {
                    TextField("规则名称", text: $name)
                    TextField("匹配内容（正则）", text: $pattern)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    TextField("替换为（空则删除）", text: $replacement)
                        .textInputAutocapitalization(.never)
                }
                .navigationTitle("新增净化规则")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) { Button("取消") { showAdd = false } }
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("保存") {
                            guard !pattern.isEmpty else { return }
                            store.replaceRules.append(ReplaceRule(name: name.isEmpty ? "规则" : name,
                                                                  pattern: pattern,
                                                                  replacement: replacement))
                            name = ""; pattern = ""; replacement = ""; showAdd = false
                        }
                    }
                }
            }
            .presentationDetents([.medium])
        }
    }
}
