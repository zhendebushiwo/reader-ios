import Foundation
import SwiftSoup

/// 书源引擎：搜索 / 详情 / 目录 / 正文 / 校验 / 订阅
enum Engine {

    // MARK: - 基础

    static func baseURL(_ src: BookSource) -> String {
        var b = src.url
        if let r = b.range(of: "#") { b = String(b[..<r.lowerBound]) }
        while b.hasSuffix("/") { b.removeLast() }
        return b
    }

    static func jsonOf(_ text: String) -> Any? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix("[") || t.hasPrefix("{") else { return nil }
        guard let d = t.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }

    /// 构造请求：支持 URL 里带 ,{"method":"POST","body":"..."} 的写法
    static func request(template: String, ctx: RuleContext, src: BookSource) -> Net.Req {
        var raw = Rule.render(template, ctx: ctx)
        var method = Net.Method.GET
        var body: String?

        if let r = raw.firstRange(of: ",{") {
            let head = String(raw[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            let tail = String(raw[r.lowerBound...].dropFirst())
            if let d = tail.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                if let m = obj["method"] as? String { method = m.uppercased() == "POST" ? .POST : .GET }
                if let b = obj["body"] as? String { body = Rule.render(b, ctx: ctx) }
                raw = head
            }
        }

        let url = Rule.absolute(raw, base: baseURL(src))
        var headers = Net.headers(src.header)
        if headers["Referer"] == nil { headers["Referer"] = baseURL(src) }
        return Net.Req(url: url, method: method, body: body, headers: headers, referer: baseURL(src))
    }

    // MARK: - 搜索

    static func search(_ src: BookSource, key: String, completion: @escaping ([Book]) -> Void) {
        Task {
            var list: [Book] = []
            do { list = try await searchAsync(src, key: key, page: 1) }
            catch { list = [] }
            await MainActor.run { completion(list) }
        }
    }

    static func searchAsync(_ src: BookSource, key: String, page: Int) async throws -> [Book] {
        guard let tpl = src.searchUrl, !tpl.trimmingCharacters(in: .whitespaces).isEmpty else {
            throw Net.Failure.network("该书源没有配置搜索地址")
        }
        var ctx = RuleContext(base: baseURL(src), searchKey: key, page: page, source: src)
        let req = request(template: tpl, ctx: ctx, src: src)
        let html = try await Net.fetch(req)
        ctx.base = req.url
        let r = src.ruleSearch
        var books: [Book] = []

        if let lr = r.bookList, lr.hasPrefix("$"), let root = jsonOf(html) {
            let items = (JSONPath.value(lr, json: root) as? [Any]) ?? []
            for item in items {
                var itemCtx = ctx
                itemCtx.json = item
                if let b = makeBook(src, node: nil, ctx: itemCtx, rules: r) { books.append(b) }
            }
            return books
        }

        let doc = try SwiftSoup.parse(html)
        ctx.doc = doc
        var nodes = Rule.elements(r.bookList, from: doc)
        if nodes.isEmpty {
            // 兜底：整页作为一条结果
            if let name = Rule.text(r.name ?? "tag.a@text", node: doc, ctx: ctx), !name.isEmpty {
                nodes = [doc]
            }
        }
        for n in nodes {
            if let b = makeBook(src, node: n, ctx: ctx, rules: r) { books.append(b) }
        }
        return books
    }

    private static func makeBook(_ src: BookSource, node: Element?, ctx: RuleContext, rules r: RuleSearch) -> Book? {
        let name = Rule.text(r.name ?? "tag.a@text", node: node, ctx: ctx)
        guard let n = name, !n.isEmpty else { return nil }
        let bookURL = Rule.text(r.bookUrl ?? "tag.a@href", node: node, ctx: ctx) ?? ""
        let absolute = Rule.absolute(bookURL, base: ctx.base)
        let cover = Rule.text(r.coverUrl, node: node, ctx: ctx).map { Rule.absolute($0, base: ctx.base) }
        return Book(name: n,
                    author: Rule.text(r.author, node: node, ctx: ctx) ?? "",
                    intro: Rule.text(r.intro, node: node, ctx: ctx),
                    coverUrl: cover,
                    bookUrl: absolute,
                    sourceID: src.id,
                    sourceName: src.name,
                    lastChapter: Rule.text(r.lastChapter, node: node, ctx: ctx))
    }

    // MARK: - 详情 + 目录

    static func chapters(_ src: BookSource, book: Book, completion: @escaping ([Chapter]) -> Void) {
        Task {
            var list: [Chapter] = []
            do { list = try await chaptersAsync(src, book: book) }
            catch { list = [] }
            await MainActor.run { completion(list) }
        }
    }

    static func chaptersAsync(_ src: BookSource, book: Book) async throws -> [Chapter] {
        var ctx = RuleContext(base: book.bookUrl, book: book, source: src)
        let pageReq = Net.Req(url: book.bookUrl, headers: Net.headers(src.header), referer: baseURL(src))
        let html = try await Net.fetch(pageReq)
        let doc = try SwiftSoup.parse(html)
        ctx.doc = doc

        var tocURL = book.bookUrl
        if let rule = src.ruleBookInfo.tocUrl, !rule.isEmpty {
            if let v = Rule.text(rule, node: doc, ctx: ctx), !v.isEmpty {
                tocURL = Rule.absolute(v, base: book.bookUrl)
            }
        }

        var pageHTML = html
        if tocURL != book.bookUrl {
            pageHTML = try await Net.fetch(Net.Req(url: tocURL, headers: Net.headers(src.header), referer: book.bookUrl))
        }
        var chapters: [Chapter] = []
        for round in 0..<2 {
            let pageDoc = try SwiftSoup.parse(pageHTML)
            var pctx = ctx
            pctx.doc = pageDoc
            pctx.base = tocURL
            let r = src.ruleToc
            var listRule = r.chapterList ?? ""
            if listRule.isEmpty || Rule.elements(listRule, from: pageDoc).isEmpty {
                listRule = "tag.li"
            }
            let nodes = Rule.elements(listRule, from: pageDoc)
            var start = chapters.count
            for n in nodes {
                let title = Rule.text(r.chapterName ?? "tag.a@text", node: n, ctx: pctx)
                    ?? Rule.text("@text", node: n, ctx: pctx)
                    ?? "第 \(start + 1) 章"
                let url = Rule.text(r.chapterUrl ?? "tag.a@href", node: n, ctx: pctx) ?? ""
                guard !url.isEmpty else { continue }
                chapters.append(Chapter(title: title, url: Rule.absolute(url, base: tocURL), index: start))
                start += 1
            }
            guard round == 0, let nextRule = r.nextTocUrl, !nextRule.isEmpty,
                  let next = Rule.text(nextRule, node: pageDoc, ctx: pctx), !next.isEmpty else { break }
            let nextURL = Rule.absolute(next, base: tocURL)
            guard nextURL != tocURL, let p = try? await Net.fetch(Net.Req(url: nextURL, headers: Net.headers(src.header), referer: tocURL)) else { break }
            pageHTML = p
            tocURL = nextURL
        }
        return chapters
    }

    // MARK: - 正文

    static func content(_ src: BookSource, chapter: Chapter, completion: @escaping (String) -> Void) {
        Task {
            var body = ""
            do { body = try await contentAsync(src, chapter: chapter, book: nil) }
            catch { body = "正文加载失败：\(error.localizedDescription)" }
            await MainActor.run { completion(body) }
        }
    }

    static func contentAsync(_ src: BookSource, chapter: Chapter, book: Book?) async throws -> String {
        var ctx = RuleContext(base: chapter.url, book: book, source: src)
        var url = chapter.url
        var pieces: [String] = []
        for round in 0..<5 {
            let html = try await Net.fetch(Net.Req(url: url, headers: Net.headers(src.header), referer: baseURL(src)))
            let doc = try SwiftSoup.parse(html)
            ctx.doc = doc
            ctx.base = url
            let r = src.ruleContent
            var raw = Rule.text(r.content, node: doc, ctx: ctx) ?? ""
            if raw.count < 20 {
                let fallback = ["id.content@html", "#content@html", ".content@html", ".showtxt@html",
                                "tag.article@html", "#chaptercontent@html", ".read-content@html",
                                ".font_max@html", "#booktxt@html", "#nr1@html", ".txt@html", "tag.body@html"]
                for f in fallback where raw.count < 20 {
                    raw = Rule.text(f, node: doc, ctx: ctx) ?? ""
                }
            }
            if raw.count < 20 {
                let ps = (try? doc.select("p").array()) ?? []
                raw = ps.map { (try? $0.text()) ?? "" }.filter { $0.count > 8 }.joined(separator: "\n\n")
            }
            if raw.count < 20, let dense = denseBlock(doc), let html = try? dense.html() {
                raw = html
            }
            if raw.count < 20 {
                throw Net.Failure.network("正文解析为空（规则：\(r.content ?? "空") · 页面 \(html.count / 1024)KB · 可能是该源规则已失效）")
            }
            let text = Rule.plain(raw)
            if !text.isEmpty { pieces.append(text) }
            guard let nextRule = r.nextContentUrl, !nextRule.isEmpty,
                  let next = Rule.text(nextRule, node: doc, ctx: ctx), !next.isEmpty else { break }
            let nextURL = Rule.absolute(next, base: url)
            guard nextURL != url else { break }
            url = nextURL
        }
        var body = Rule.purify(pieces.joined(separator: "\n"), rules: src.replaceRule)
        body = Rule.purify(body, rules: src.ruleContent.replaceRegex)
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw Net.Failure.network("正文解析为空，书源规则可能不适用于当前页面")
        }
        return body
    }

    /// 兜底：挑页面里“文字最多、链接最少”的块
    static func denseBlock(_ doc: Document) -> Element? {
        let cands = (try? doc.select("div, article, section").array()) ?? []
        var best: Element?
        var bestScore = 0.0
        for e in cands {
            let len = ((try? e.text()) ?? "").count
            if len < 200 { continue }
            let linkLen = ((try? e.select("a").array()) ?? []).reduce(0) { $0 + ((try? $1.text()) ?? "").count }
            let score = Double(len) - Double(linkLen) * 2.5
            if score > bestScore { bestScore = score; best = e }
        }
        return best
    }

    // MARK: - 校验

    static func validate(_ src: BookSource, completion: @escaping (Bool, String) -> Void) {
        Task {
            let result = await validateAsync(src)
            await MainActor.run { completion(result.0, result.1) }
        }
    }

    static func validateAsync(_ src: BookSource) async -> (Bool, String) {
        let started = Date()
        do {
            let books = try await searchAsync(src, key: "我的", page: 1)
            guard let first = books.first else {
                return (false, "搜索无结果（站点可能失效或需登录）")
            }
            var tocCount = 0, len = 0
            do {
                let chapters = try await chaptersAsync(src, book: first)
                tocCount = chapters.count
                if !chapters.isEmpty {
                    let probe = chapters.count > 1 ? chapters[1] : chapters[0]
                    len = try await contentAsync(src, chapter: probe, book: first).count
                }
            } catch { }
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            if tocCount > 0 && len > 0 {
                return (true, "通过 · \(books.count)条 · \(tocCount)章 · \(len)字 · \(ms)ms")
            }
            return (false, "搜索\(books.count)条，但目录/正文失败（规则不兼容）")
        } catch {
            return (false, "失败：\(error.localizedDescription)")
        }
    }

    // MARK: - 订阅源（RSS/Atom）

    static func feed(_ url: String, completion: @escaping ([FeedItem]) -> Void) {
        Task {
            var items: [FeedItem] = []
            if let text = try? await Net.fetch(Net.Req(url: url)) {
                if let doc = try? SwiftSoup.parse(text) {
                    let nodes = ((try? doc.select("item").array()) ?? []) + ((try? doc.select("entry").array()) ?? [])
                    for n in nodes {
                        let title = (try? n.select("title").first()?.text()) ?? ""
                        var link = (try? n.select("link").first()?.text()) ?? ""
                        if link.isEmpty { link = (try? n.select("link").first()?.attr("href")) ?? "" }
                        let summary = (try? n.select("description").first()?.text())
                            ?? (try? n.select("summary").first()?.text())
                            ?? (try? n.select("content").first()?.text())
                            ?? ""
                        if !title.isEmpty {
                            items.append(FeedItem(title: title, link: link.isEmpty ? nil : link, summary: summary))
                        }
                    }
                }
            }
            await MainActor.run { completion(items) }
        }
    }
}
