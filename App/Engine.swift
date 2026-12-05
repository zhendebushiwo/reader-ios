import Foundation
import SwiftSoup

/// 书源引擎：搜索 / 发现 / 详情 / 目录 / 正文 / 校验 / 订阅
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

    /// URL 里可带 `,{"method":"POST","body":"...","charset":"gbk"}`
    static func request(template: String, ctx: RuleContext, src: BookSource) -> Net.Req {
        let trimmed = template.trimmingCharacters(in: .whitespacesAndNewlines)
        var raw: String
        if trimmed.hasPrefix("@js:") || trimmed.hasPrefix("<js>") {
            raw = Rule.text(template, node: nil, ctx: ctx) ?? ""
        } else {
            raw = Rule.render(template, ctx: ctx)
        }
        if raw.isEmpty { raw = Rule.render(template, ctx: ctx) }
        var method = Net.Method.GET
        var body: String?
        var charset: String?
        var extraHeaders: [String: String] = [:]

        if let r = raw.firstRange(of: ",{") {
            let head = String(raw[..<r.lowerBound]).trimmingCharacters(in: .whitespaces)
            let tail = "{" + String(raw[r.lowerBound...].dropFirst(2))
            if let d = tail.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                if let m = obj["method"] as? String { method = m.uppercased() == "POST" ? .POST : .GET }
                if let b = obj["body"] as? String { body = Rule.render(b, ctx: ctx) }
                if let c = obj["charset"] as? String { charset = c }
                if let hs = obj["headers"] as? [String: Any] {
                    for (k, v) in hs { extraHeaders[k] = "\(v)" }
                }
                raw = head
            }
        }

        let url = Rule.absolute(raw, base: baseURL(src))
        var headers = Net.headers(src.header)
        for (k, v) in extraHeaders where headers[k] == nil { headers[k] = v }
        if headers["Referer"] == nil { headers["Referer"] = baseURL(src) }
        let cookie = loginCookieHeader(src, for: url)
        if !cookie.isEmpty, headers["Cookie"] == nil { headers["Cookie"] = cookie }
        return Net.Req(url: url, method: method, body: body, headers: headers, referer: baseURL(src), charset: charset)
    }

    static func loginCookieHeader(_ src: BookSource, for url: String) -> String {
        Net.cookieHeader(Net.loginCookies(src.loginInfo), for: url)
    }

    // MARK: - 搜索

    static func search(_ src: BookSource, key: String, completion: @escaping ([Book]) -> Void) {
        Task {
            var list: [Book] = []
            do { list = try await searchAsync(src, key: key, page: 1) } catch { list = [] }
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
        ctx.html = html
        let r = src.ruleSearch
        let books = try parseBookList(html: html, src: src, rules: r, ctx: &ctx)
        return books
    }

    /// 搜索 / 发现共用的书单解析
    static func parseBookList(html: String, src: BookSource, rules r: RuleSearch, ctx: inout RuleContext) throws -> [Book] {
        var books: [Book] = []
        var jsonRule: String?
        if let lr = r.bookList, lr.hasPrefix("@json:") { jsonRule = String(lr.dropFirst(6)) }
        else if let lr = r.bookList, lr.hasPrefix("$") { jsonRule = lr }
        if let jr = jsonRule, let root = jsonOf(html), let path = JSONPath.value(jr, json: root) {
            let items: [Any]
            if let arr = path as? [Any] { items = arr } else { items = [path] }
            for item in items {
                var ictx = ctx
                ictx.json = item
                if let b = makeBook(src, node: nil, ctx: ictx, rules: r) { books.append(b) }
            }
            return books
        }

        let doc = try SwiftSoup.parse(html)
        ctx.doc = doc
        let listRule = r.bookList ?? ""
        var nodes = Rule.elements(listRule, from: doc)
        if nodes.isEmpty, let root = jsonOf(html), !listRule.isEmpty, !listRule.hasPrefix("@css") {
            let path = listRule.hasPrefix("@json:") ? String(listRule.dropFirst(6)) : listRule
            if let v = JSONPath.value(path, json: root) {
                let items = flatten(v)
                for item in items {
                    var ictx = ctx
                    ictx.json = item
                    if let b = makeBook(src, node: nil, ctx: ictx, rules: r) { books.append(b) }
                }
                return books
            }
        }
        if nodes.isEmpty {
            // 兜底：按常见书单结构再试一次
            for alt in [".book-item", ".bookbox", ".result-item", "li.item", ".grid tr", "article"] {
                nodes = (try? doc.select(alt).array()) ?? []
                if !nodes.isEmpty { break }
            }
        }
        if nodes.isEmpty {
            if let name = Rule.text(r.name ?? "tag.a@text", node: doc, ctx: ctx), !name.isEmpty, name.count < 40 {
                nodes = [doc]
            }
        }
        for n in nodes {
            if let b = makeBook(src, node: n, ctx: ctx, rules: r) { books.append(b) }
        }
        return books
    }

    static func makeBook(_ src: BookSource, node: Element?, ctx: RuleContext, rules r: RuleSearch) -> Book? {
        let name = Rule.text(r.name ?? "tag.a@text", node: node, ctx: ctx)
        guard let n = name?.trimmingCharacters(in: .whitespacesAndNewlines), !n.isEmpty, n.count <= 80 else { return nil }
        let bookURLRaw = Rule.text(r.bookUrl ?? "tag.a@href", node: node, ctx: ctx) ?? ""
        let bookURL = Rule.absolute(bookURLRaw, base: ctx.base)
        let cover = Rule.text(r.coverUrl, node: node, ctx: ctx).map { Rule.absolute($0, base: ctx.base) }
        return Book(name: n,
                    author: Rule.text(r.author, node: node, ctx: ctx) ?? "",
                    intro: Rule.text(r.intro, node: node, ctx: ctx),
                    coverUrl: cover,
                    bookUrl: bookURL.isEmpty ? ctx.base : bookURL,
                    sourceID: src.id,
                    sourceName: src.name,
                    lastChapter: Rule.text(r.lastChapter, node: node, ctx: ctx))
    }

    // MARK: - 发现

    struct ExploreCategory: Identifiable, Hashable {
        var id: String { title + "|" + url }
        var title: String
        var url: String
    }

    /// 解析 exploreUrl：JSON 数组 / 带 list 的对象 / `标题::链接` 行 / 单链接
    static func exploreCategories(_ src: BookSource) -> [ExploreCategory] {
        guard let raw = src.exploreUrl?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return [] }
        var out: [ExploreCategory] = []

        if raw.hasPrefix("[") || raw.hasPrefix("{"), let d = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: d) {
            var items: [[String: Any]] = []
            if let arr = obj as? [[String: Any]] {
                items = arr
            } else if let dict = obj as? [String: Any] {
                for key in ["list", "data", "categories", "items"] {
                    if let arr = dict[key] as? [[String: Any]] {
                        items = arr
                        break
                    }
                }
            }
            for it in items {
                let title = (it["title"] as? String) ?? (it["name"] as? String) ?? ""
                var url = (it["url"] as? String) ?? ""
                if url.isEmpty, let u = it["url"] as? [String: Any] { url = (u["url"] as? String) ?? "" }
                if title.isEmpty || url.isEmpty { continue }
                out.append(ExploreCategory(title: title, url: url))
            }
            if !out.isEmpty { return out }
        }

        for line in raw.components(separatedBy: .newlines) {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            if l.contains("::") {
                let parts = l.components(separatedBy: "::")
                let title = parts[0].trimmingCharacters(in: .whitespaces)
                let url = parts.dropFirst().joined(separator: "::").trimmingCharacters(in: .whitespaces)
                if title.isEmpty || url.isEmpty { continue }
                out.append(ExploreCategory(title: title, url: url))
            } else if l.hasPrefix("http") {
                out.append(ExploreCategory(title: "全部", url: l))
            }
        }
        return out
    }

    static func exploreAsync(_ src: BookSource, category: ExploreCategory, page: Int) async throws -> [Book] {
        var ctx = RuleContext(base: baseURL(src), page: page, source: src)
        let req = request(template: category.url, ctx: ctx, src: src)
        let html = try await Net.fetch(req)
        ctx.base = req.url
        ctx.html = html
        let rules = src.ruleExplore.bookList == nil ? src.ruleSearch : src.ruleExplore
        return try parseBookList(html: html, src: src, rules: rules, ctx: &ctx)
    }

    // MARK: - 详情 + 目录

    static func chapters(_ src: BookSource, book: Book, completion: @escaping ([Chapter]) -> Void) {
        Task {
            var list: [Chapter] = []
            do { list = try await chaptersAsync(src, book: book) } catch { list = [] }
            await MainActor.run { completion(list) }
        }
    }

    static func chaptersAsync(_ src: BookSource, book: Book) async throws -> [Chapter] {
        var ctx = RuleContext(base: book.bookUrl, book: book, source: src)
        var html = try await Net.fetch(Net.Req(url: book.bookUrl, headers: headers(src, url: book.bookUrl), referer: baseURL(src)))
        var doc = try SwiftSoup.parse(html)
        ctx.doc = doc
        ctx.html = html

        var tocURL = book.bookUrl
        if let rule = src.ruleBookInfo.tocUrl, !rule.isEmpty,
           let v = Rule.text(rule, node: doc, ctx: ctx), !v.isEmpty {
            tocURL = Rule.absolute(v, base: book.bookUrl)
        }
        var pageHTML = html
        if tocURL != book.bookUrl {
            pageHTML = try await Net.fetch(Net.Req(url: tocURL, headers: headers(src, url: tocURL), referer: book.bookUrl))
        }

        var chapters: [Chapter] = []
        var visited: Set<String> = []
        var current = tocURL
        var rounds = 0
        while rounds < 20 {
            rounds += 1
            let pageDoc = try SwiftSoup.parse(pageHTML)
            var pctx = ctx
            pctx.doc = pageDoc
            pctx.html = pageHTML
            pctx.base = current
            let r = src.ruleToc
            let listRule = r.chapterList ?? ""
            if !listRule.isEmpty, let root = jsonOf(pageHTML), Rule.elements(listRule, from: pageDoc).isEmpty {
                let path = listRule.hasPrefix("@json:") ? String(listRule.dropFirst(6)) : listRule
                if let v = JSONPath.value(path, json: root) {
                    let items = flatten(v)
                    for item in items {
                        var ictx = pctx
                        ictx.json = item
                        var title = Rule.text(r.chapterName ?? "$.title", node: nil, ctx: ictx) ?? ""
                        var url = Rule.text(r.chapterUrl ?? "$.url", node: nil, ctx: ictx) ?? ""
                        if title.isEmpty && url.isEmpty { continue }
                        if url.isEmpty, let id = JSONPath.value("$.id", json: item) { url = "\(id)" }
                        url = Rule.absolute(url, base: current)
                        if title.isEmpty { title = "第 \(chapters.count + 1) 章" }
                        chapters.append(Chapter(title: title, url: url, index: chapters.count))
                    }
                    if !chapters.isEmpty { break }
                }
            }
            var nodesRule = listRule
            var nodes = Rule.elements(nodesRule, from: pageDoc)
            if nodes.isEmpty && !listRule.isEmpty && Rule.elements(listRule, from: pageDoc).isEmpty {
                nodesRule = "tag.li"
                nodes = Rule.elements(nodesRule, from: pageDoc)
            }
            if nodes.isEmpty { break }
            for n in nodes {
                let title = Rule.text(r.chapterName ?? "tag.a@text", node: n, ctx: pctx)
                    ?? Rule.text("@text", node: n, ctx: pctx)
                    ?? ""
                var url = Rule.text(r.chapterUrl ?? "tag.a@href", node: n, ctx: pctx) ?? ""
                if url.isEmpty { url = Rule.text("href", node: n, ctx: pctx) ?? "" }
                guard !title.isEmpty || !url.isEmpty else { continue }
                let abs = Rule.absolute(url, base: current)
                if abs.isEmpty { continue }
                chapters.append(Chapter(title: title.isEmpty ? "第 \(chapters.count + 1) 章" : title, url: abs, index: chapters.count))
            }
            guard let nextRule = r.nextTocUrl, !nextRule.isEmpty,
                  let next = Rule.text(nextRule, node: pageDoc, ctx: pctx), !next.isEmpty else { break }
            let nextURL = Rule.absolute(next, base: current)
            guard !nextURL.isEmpty, !visited.contains(nextURL), nextURL != current else { break }
            visited.insert(current)
            guard let p = try? await Net.fetch(Net.Req(url: nextURL, headers: headers(src, url: nextURL), referer: current)) else { break }
            pageHTML = p
            current = nextURL
        }
        if chapters.isEmpty {
            chapters = genericChapters(html: pageHTML, base: current)
        }
        if chapters.isEmpty, let id = bookID(from: book.bookUrl) {
            let pageURL = "https://fanqienovel.com/page/\(id)"
            if let p = try? await Net.fetch(Net.Req(url: pageURL, headers: headers(src, url: pageURL), referer: baseURL(src))) {
                chapters = genericChapters(html: p, base: pageURL)
            }
        }
        return chapters
    }

    /// 目录兜底：扫描页面里的章节链接
    static func genericChapters(html: String, base: String) -> [Chapter] {
        guard let doc = try? SwiftSoup.parse(html) else { return [] }
        let anchors = (try? doc.select("a[href]").array()) ?? []
        var seen: Set<String> = []
        var out: [Chapter] = []
        for a in anchors {
            let href = (try? a.attr("href")) ?? ""
            let title = ((try? a.text()) ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !href.isEmpty, !title.isEmpty, title.count <= 60 else { continue }
            let abs = Rule.absolute(href, base: base)
            guard !abs.isEmpty, !seen.contains(abs) else { continue }
            let isChapter = href.contains("/reader/") || href.contains("chapter") || href.contains("book") ||
                title.contains("章") || title.contains("节") || title.contains("回") || title.contains("卷")
            guard isChapter else { continue }
            seen.insert(abs)
            out.append(Chapter(title: title, url: abs, index: out.count))
        }
        return out.count > 2 ? out : []
    }

    static func bookID(from url: String) -> String? {
        if let r = url.range(of: "bookId=[0-9]+", options: .regularExpression) {
            return String(url[r]).replacingOccurrences(of: "bookId=", with: "")
        }
        if let r = url.range(of: "/page/[0-9]+", options: .regularExpression) {
            return String(url[r]).replacingOccurrences(of: "/page/", with: "")
        }
        return nil
    }

    static func flatten(_ v: Any) -> [Any] {
        if let arr = v as? [Any] {
            var out: [Any] = []
            for x in arr {
                if let inner = x as? [Any] { out += inner } else { out.append(x) }
            }
            return out
        }
        return [v]
    }

    static func headers(_ src: BookSource, url: String) -> [String: String] {
        var h = Net.headers(src.header)
        let cookie = loginCookieHeader(src, for: url)
        if !cookie.isEmpty { h["Cookie"] = cookie }
        return h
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
        var visited: Set<String> = []
        var firstDiagnostic = ""

        for _ in 0..<6 {
            guard !visited.contains(url) else { break }
            visited.insert(url)
            let html = try await Net.fetch(Net.Req(url: url, headers: headers(src, url: url), referer: baseURL(src)))
            let doc = try SwiftSoup.parse(html)
            ctx.doc = doc
            ctx.html = html
            ctx.base = url
            let r = src.ruleContent

            var raw = Rule.text(r.content, node: doc, ctx: ctx) ?? ""
            if raw.count < 20 {
                let fallback = ["id.content@html", "#content@html", ".content@html", ".showtxt@html",
                                "tag.article@html", "#chaptercontent@html", ".read-content@html",
                                ".font_max@html", "#booktxt@html", "#nr1@html", ".txt@html",
                                "#chapterContent@html", ".content_txt@html", "tag.body@html"]
                for f in fallback where raw.count < 20 {
                    raw = Rule.text(f, node: doc, ctx: ctx) ?? ""
                }
            }
            if raw.count < 20 {
                let ps = (try? doc.select("p").array()) ?? []
                raw = ps.map { (try? $0.text()) ?? "" }.filter { $0.count > 8 }.joined(separator: "\n\n")
            }
            if raw.count < 20, let dense = denseBlock(doc), let h = try? dense.html() {
                raw = h
            }
            if raw.count < 20 {
                if firstDiagnostic.isEmpty {
                    firstDiagnostic = "规则：\(r.content ?? "空") · 页面 \(html.count / 1024)KB"
                }
                guard let nextRule = r.nextContentUrl, !nextRule.isEmpty,
                      let next = Rule.text(nextRule, node: doc, ctx: ctx), !next.isEmpty else { break }
                let nextURL = Rule.absolute(next, base: url)
                guard !nextURL.isEmpty, nextURL != url else { break }
                url = nextURL
                continue
            }
            let text = Rule.plain(raw)
            if !text.isEmpty { pieces.append(text) }

            guard let nextRule = r.nextContentUrl, !nextRule.isEmpty,
                  let next = Rule.text(nextRule, node: doc, ctx: ctx), !next.isEmpty else { break }
            let nextURL = Rule.absolute(next, base: url)
            guard !nextURL.isEmpty, nextURL != url else { break }
            url = nextURL
        }

        var body = Rule.purify(pieces.joined(separator: "\n"), rules: src.replaceRule)
        body = Rule.purify(body, rules: src.ruleContent.replaceRegex)
        if body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw Net.Failure.network("正文解析为空（\(firstDiagnostic.isEmpty ? "未取到正文块" : firstDiagnostic)）")
        }
        return body
    }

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
            guard let first = books.first else { return (false, "搜索无结果（站点可能失效或需登录）") }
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

    // MARK: - 订阅源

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
