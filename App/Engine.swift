import Foundation

enum Engine {
    static func baseURL(_ src: BookSource) -> String {
        var b = src.url
        if let r = b.range(of: "#") { b = String(b[..<r.lowerBound]) }
        while b.hasSuffix("/") { b.removeLast() }
        return b
    }

    static func full(_ u: String, base: String) -> String {
        let t = u.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return base }
        if t.hasPrefix("//") { return "https:" + t }
        if t.lowercased().hasPrefix("http") { return t }
        if t.hasPrefix("/") { return base + t }
        return base + "/" + t
    }

    static func buildSearchURL(_ src: BookSource, key: String, page: Int = 1) -> String? {
        guard var tpl = src.searchUrl, !tpl.isEmpty else { return nil }
        let enc = key.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? key
        tpl = tpl.replacingOccurrences(of: "{{key}}", with: enc)
        tpl = tpl.replacingOccurrences(of: "{{page}}", with: "\(page)")
        tpl = tpl.replacingOccurrences(of: "searchKey", with: enc)
        tpl = tpl.replacingOccurrences(of: "%s", with: enc)
        return full(tpl, base: baseURL(src))
    }

    static func json(_ text: String) -> Any? {
        guard let d = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: d)
    }

    static func field(_ rule: String?, node: HTMLNode?, json j: Any?) -> String? {
        guard let rule, !rule.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        if rule.hasPrefix("$") {
            guard let j = j else { return nil }
            return JSONPath.string(rule, json: j)
        }
        return RuleEval.string(rule, node: node)
    }

    // MARK: 搜索

    static func search(_ src: BookSource, key: String, completion: @escaping ([Book]) -> Void) {
        guard let u = buildSearchURL(src, key: key) else { completion([]); return }
        Net.fetch(u, headers: Net.headers(src.header)) { text in
            guard let t = text else { completion([]); return }
            let j = json(t)
            let root = HTML.parse(t)
            let r = src.ruleSearch
            var books: [Book] = []

            var items: [Any] = []
            if let lr = r.bookList, lr.hasPrefix("$") {
                items = (JSONPath.value(lr, json: j as Any) as? [Any]) ?? []
            }

            if !items.isEmpty {
                for it in items {
                    guard let name = field(r.name ?? "$.name", node: nil, json: it), !name.isEmpty else { continue }
                    let burl = field(r.bookUrl ?? "$.url", node: nil, json: it) ?? src.url
                    books.append(Book(name: name,
                                      author: field(r.author, node: nil, json: it) ?? "",
                                      intro: field(r.intro, node: nil, json: it),
                                      coverUrl: field(r.coverUrl, node: nil, json: it),
                                      bookUrl: full(burl, base: baseURL(src)),
                                      sourceID: src.id,
                                      sourceName: src.name,
                                      lastChapter: field(r.lastChapter, node: nil, json: it)))
                }
            } else {
                let nodes = RuleEval.nodes(r.bookList, from: [root])
                for n in nodes {
                    guard let name = field(r.name ?? "tag.a@text", node: n, json: nil), !name.isEmpty else { continue }
                    let burl = field(r.bookUrl ?? "tag.a@href", node: n, json: nil) ?? src.url
                    books.append(Book(name: name,
                                      author: field(r.author, node: n, json: nil) ?? "",
                                      intro: field(r.intro, node: n, json: nil),
                                      coverUrl: field(r.coverUrl, node: n, json: nil).map { full($0, base: baseURL(src)) },
                                      bookUrl: full(burl, base: baseURL(src)),
                                      sourceID: src.id,
                                      sourceName: src.name,
                                      lastChapter: field(r.lastChapter, node: n, json: nil)))
                }
            }
            completion(books)
        }
    }

    // MARK: 目录

    static func chapters(_ src: BookSource, book: Book, completion: @escaping ([Chapter]) -> Void) {
        let headers = Net.headers(src.header)
        Net.fetch(book.bookUrl, headers: headers) { text in
            guard let t = text else { completion([]); return }
            let root = HTML.parse(t)
            let base = baseURL(src)
            var tocURL = book.bookUrl
            if let rule = src.ruleBookInfo.tocUrl, !rule.isEmpty,
               let v = RuleEval.string(rule, node: root), !v.isEmpty, v.count < 300 {
                tocURL = full(v, base: base)
            }

            let handleTOC: (String) -> Void = { page in
                let pageRoot = HTML.parse(page)
                let pj = json(page)
                var chapters: [Chapter] = []
                if let lr = src.ruleToc.chapterList, lr.hasPrefix("$") {
                    let arr = (JSONPath.value(lr, json: pj as Any) as? [Any]) ?? []
                    for (i, it) in arr.enumerated() {
                        guard let title = field(src.ruleToc.chapterName ?? "$.name", node: nil, json: it), !title.isEmpty else { continue }
                        let cu = field(src.ruleToc.chapterUrl ?? "$.url", node: nil, json: it) ?? ""
                        chapters.append(Chapter(title: title, url: full(cu, base: base), index: i))
                    }
                } else {
                    let nodes = RuleEval.nodes(src.ruleToc.chapterList, from: [pageRoot])
                    for (i, n) in nodes.enumerated() {
                        let title = field(src.ruleToc.chapterName ?? "tag.a@text", node: n, json: nil) ?? "第 \(i + 1) 章"
                        let cu = field(src.ruleToc.chapterUrl ?? "tag.a@href", node: n, json: nil) ?? ""
                        chapters.append(Chapter(title: title, url: full(cu, base: base), index: i))
                    }
                }
                completion(chapters)
            }

            if tocURL == book.bookUrl {
                handleTOC(t)
            } else {
                Net.fetch(tocURL, headers: headers) { page in
                    handleTOC(page ?? "")
                }
            }
        }
    }

    // MARK: 正文

    static func content(_ src: BookSource, chapter: Chapter, completion: @escaping (String) -> Void) {
        Net.fetch(chapter.url, headers: Net.headers(src.header)) { text in
            guard let t = text else { completion("正文加载失败，请检查网络或书源规则"); return }
            let root = HTML.parse(t)
            var body = RuleEval.string(src.ruleContent.content, node: root) ?? ""
            if body.count < 20 {
                let ps = root.allNodes().filter { $0.tag == "p" }.map { $0.allText.clean }.filter { $0.count > 8 }
                body = ps.joined(separator: "\n\n")
            }
            if body.count < 20 { body = root.allText.clean }
            completion(body)
        }
    }

    // MARK: 书源校验

    static func validate(_ src: BookSource, completion: @escaping (Bool, String) -> Void) {
        guard let u = buildSearchURL(src, key: "剑来") else {
            completion(false, "缺少搜索 URL，无法校验")
            return
        }
        Net.fetch(u, headers: Net.headers(src.header), timeout: 15) { text in
            guard let t = text else { completion(false, "请求失败（网络或站点不可达）"); return }
            var count = 0
            if let lr = src.ruleSearch.bookList, lr.hasPrefix("$") {
                count = (JSONPath.value(lr, json: json(t) as Any) as? [Any])?.count ?? 0
            } else {
                count = RuleEval.nodes(src.ruleSearch.bookList, from: [HTML.parse(t)]).count
            }
            if count > 0 {
                completion(true, "通过 · 解析到 \(count) 条搜索结果")
            } else {
                completion(false, "未解析到结果，规则可能不兼容")
            }
        }
    }

    // MARK: 订阅源

    static func feed(_ url: String, completion: @escaping ([FeedItem]) -> Void) {
        Net.fetch(url) { text in
            guard let t = text else { completion([]); return }
            let root = HTML.parse(t)
            var items: [FeedItem] = []
            let nodes = root.allNodes().filter { $0.tag == "item" || $0.tag == "entry" }
            for n in nodes {
                let title = n.children.first(where: { $0.tag == "title" })?.allText.clean ?? ""
                var link = n.children.first(where: { $0.tag == "link" })?.allText.clean ?? ""
                if link.isEmpty {
                    link = n.children.first(where: { $0.tag == "link" })?.attrs["href"] ?? ""
                }
                let summary = n.children.first(where: { $0.tag == "description" || $0.tag == "summary" || $0.tag == "content" })?.allText.clean ?? ""
                if !title.isEmpty {
                    items.append(FeedItem(title: title, link: link.isEmpty ? nil : link, summary: summary))
                }
            }
            completion(items)
        }
    }
}
