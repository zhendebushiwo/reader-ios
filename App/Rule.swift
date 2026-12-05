import Foundation
import SwiftSoup
import JavaScriptCore

/// 规则上下文
struct RuleContext {
    var base: String = ""
    var searchKey: String = ""
    var page: Int = 1
    var book: Book? = nil
    var source: BookSource? = nil
    var json: Any? = nil
    var doc: Document? = nil
}

/// 阅读3.0 书源规则求值（CSS + 属性 + 正则 + JS + JSONPath）
enum Rule {

    static let attrNames: Set<String> = ["text", "content", "textcontent", "textnodes", "owntext",
                                         "html", "all", "outerhtml", "href", "src"]

    // MARK: - 单值

    static func text(_ rule: String?, node: Element?, ctx: RuleContext) -> String? {
        guard let raw = rule?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let normalized = raw.replacingOccurrences(of: "&&", with: "||")
        for alt in normalized.components(separatedBy: "||") {
            let a = alt.trimmingCharacters(in: .whitespaces)
            if a.isEmpty { continue }
            if let v = textOne(a, node: node, ctx: ctx), !v.isEmpty { return v }
        }
        return nil
    }

    static func textOne(_ rule: String, node: Element?, ctx: RuleContext) -> String? {
        var body = rule
        var regex: (String, String)?
        if let r = body.range(of: "##") {
            let parts = body.components(separatedBy: "##")
            body = parts[0].trimmingCharacters(in: .whitespaces)
            if parts.count >= 2 { regex = (parts[1], parts.count >= 3 ? parts[2] : "") }
        }

        var value: String?
        if body.isEmpty {
            value = safeText(node)
        } else if body.contains("{{") {
            value = render(body, node: node, ctx: ctx)
        } else if body.hasPrefix("@js:") || body.hasPrefix("<js>") {
            let code = stripJS(body)
            value = js(code, node: node, ctx: ctx)
        } else if body.hasPrefix("$") {
            value = JSONPath.string(body, json: ctx.json) ?? ""
        } else {
            value = pathValue(body, node: node, ctx: ctx)
        }

        if let (p, r) = regex, let v = value {
            value = v.replacingOccurrences(of: p, with: r, options: .regularExpression)
        }
        let out = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (out?.isEmpty ?? true) ? nil : out
    }

    /// 规则切成“选择器链 + 末尾属性”，例如 h3@a@text → (["h3","a"], "text")
    static func segments(_ rule: String) -> ([String], String?) {
        var body = rule.trimmingCharacters(in: .whitespaces)
        if body.hasPrefix("@css:") { body = String(body.dropFirst(5)) }
        var segs = body.components(separatedBy: "@").map { $0.trimmingCharacters(in: .whitespaces) }
        if let last = segs.last, attrNames.contains(last.lowercased()) {
            segs.removeLast()
            return (segs, last.lowercased())
        }
        return (segs, nil)
    }

    /// 逐级下沉选择：每级都在上一级结果里查找
    static func chain(_ segs: [String], from root: Element) -> [Element] {
        var cur: [Element] = [root]
        for seg in segs {
            if seg.isEmpty { continue }
            var next: [Element] = []
            for n in cur { next.append(contentsOf: select(seg, in: n)) }
            cur = next
            if cur.isEmpty { return [] }
        }
        return cur
    }

    private static func pathValue(_ rule: String, node: Element?, ctx: RuleContext) -> String? {
        let (segs, attr) = segments(rule)
        guard let root: Element = node ?? ctx.doc else { return nil }
        if segs.isEmpty { return attribute(root, attr, ctx: ctx) }
        let nodes = chain(segs, from: root)
        guard let first = nodes.first else { return nil }
        return attribute(first, attr, ctx: ctx)
    }

    private static func safeText(_ el: Element?) -> String {
        guard let el else { return "" }
        return (try? el.text()) ?? ""
    }

    private static func ownText(_ el: Element) -> String {
        el.getChildNodes().compactMap { $0 as? TextNode }
            .map { $0.getWholeText() }.joined()
    }

    private static func attribute(_ el: Element, _ attr: String?, ctx: RuleContext) -> String? {
        guard let attr, !attr.isEmpty else { return safeText(el) }
        switch attr.lowercased() {
        case "text", "content", "textcontent":
            return safeText(el)
        case "owntext":
            return ownText(el)
        case "textnodes":
            return el.textNodes().map { $0.text() }.joined(separator: "\n")
        case "html", "all":
            return (try? el.html()) ?? safeText(el)
        case "outerhtml":
            return (try? el.outerHtml()) ?? safeText(el)
        case "href", "src":
            let v = (try? el.attr(attr)) ?? ""
            return v.isEmpty ? nil : absolute(v, base: ctx.base)
        default:
            let v = (try? el.attr(attr)) ?? ""
            return v.isEmpty ? nil : v
        }
    }

    // MARK: - 节点

    static func elements(_ rule: String?, from root: Element?) -> [Element] {
        guard let raw = rule?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty, let root else { return [] }
        for alt in raw.components(separatedBy: "||") {
            var a = alt.trimmingCharacters(in: .whitespaces)
            if let r = a.range(of: "##") { a = String(a[..<r.lowerBound]) }
            if a.isEmpty { continue }
            let (segs, _) = segments(a)
            let list = segs.isEmpty ? [] : chain(segs, from: root)
            if !list.isEmpty { return list }
        }
        return []
    }

    static func select(_ path: String, in root: Element) -> [Element] {
        if path.hasPrefix("text.") {
            let target = String(path.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            guard !target.isEmpty, let all = try? root.getAllElements().array() else { return [] }
            return all.filter { (try? $0.text())?.trimmingCharacters(in: .whitespaces) == target }
        }
        let (sel, range) = normalize(path)
        guard !sel.isEmpty else { return [] }
        let all: [Element]
        do { all = try root.select(sel).array() } catch { return [] }
        guard let range else { return all }
        let start = range.0 < 0 ? all.count + range.0 : range.0
        let endIndex = range.1.map { $0 < 0 ? all.count + $0 : $0 } ?? start
        guard start >= 0, endIndex >= 0, start < all.count else { return [] }
        let stop = min(endIndex, all.count - 1)
        if start > stop { return [] }
        return Array(all[start...stop])
    }

    /// (CSS 选择器, 序号区间)：.0 → (0,0)；.-1 → (-1,-1)；.2:3 → (2,3)
    static func normalize(_ path: String) -> (String, (Int, Int?)?) {
        var p = path.trimmingCharacters(in: .whitespaces)
        var range: (Int, Int?)?
        if let r = p.range(of: "\\.(-?[0-9]+)(?::-?[0-9]+)?$", options: .regularExpression) {
            let nums = String(p[r]).dropFirst()
            let parts = nums.components(separatedBy: ":")
            if let first = Int(parts[0]) {
                range = (first, parts.count > 1 ? Int(parts[1]) : nil)
            }
            p.removeSubrange(r)
        }
        if p.hasPrefix("@css:") { p = String(p.dropFirst(5)) }
        let steps = p.components(separatedBy: " ").map { seg -> String in
            var s = seg
            if s.hasPrefix("class.") { s = "." + String(s.dropFirst(6)) }
            else if s.hasPrefix("id.") { s = "#" + String(s.dropFirst(3)) }
            else if s.hasPrefix("tag.") { s = String(s.dropFirst(4)) }
            return s
        }.filter { !$0.isEmpty }.joined(separator: " ")
        return (steps.isEmpty ? "*" : steps, range)
    }

    // MARK: - URL

    static func absolute(_ url: String, base: String) -> String {
        let t = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.isEmpty { return base }
        if t.hasPrefix("http://") || t.hasPrefix("https://") { return t }
        if t.hasPrefix("//") { return "https:" + t }
        guard !base.isEmpty, let b = URL(string: base) else { return t }
        if let u = URL(string: t, relativeTo: b) { return u.absoluteString }
        return t
    }

    // MARK: - 模板 {{ }}

    static func render(_ tpl: String, node: Element? = nil, ctx: RuleContext) -> String {
        var out = ""
        var rest = Substring(tpl)
        while let open = rest.range(of: "{{") {
            out += rest[..<open.lowerBound]
            guard let close = rest.range(of: "}}", range: open.upperBound..<rest.endIndex) else {
                out += rest[open.lowerBound...]
                return out
            }
            let expr = String(rest[open.upperBound..<close.lowerBound]).trimmingCharacters(in: .whitespaces)
            out += value(expr: expr, node: node, ctx: ctx)
            rest = rest[close.upperBound...]
        }
        out += rest
        return out
    }

    private static func value(expr: String, node: Element?, ctx: RuleContext) -> String {
        let e = expr.trimmingCharacters(in: .whitespaces)
        switch e {
        case "key", "searchKey":
            return ctx.searchKey.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ctx.searchKey
        case "page", "pageIndex":
            return "\(ctx.page)"
        case "baseUrl":
            return ctx.base
        case "result":
            return safeText(node)
        default:
            break
        }
        if let js = makeContext(node: node, ctx: ctx), let v = js.evaluateScript("(\(e))"), !v.isUndefined {
            return v.toString() ?? ""
        }
        return ""
    }

    // MARK: - JS 规则

    static func stripJS(_ s: String) -> String {
        var c = s
        if c.hasPrefix("@js:") { c = String(c.dropFirst(4)) }
        if c.hasPrefix("<js>") { c = String(c.dropFirst(4)) }
        if c.hasSuffix("</js>") { c = String(c.dropLast(5)) }
        return c
    }

    static func js(_ code: String, node: Element?, ctx: RuleContext) -> String? {
        guard let js = makeContext(node: node, ctx: ctx) else { return nil }
        let v = js.evaluateScript(code)
        if js.exception != nil { return nil }
        guard let v, !v.isUndefined, !v.isNull else { return nil }
        return v.toString()
    }

    private static func makeContext(node: Element?, ctx: RuleContext) -> JSContext? {
        guard let js = JSContext() else { return nil }
        js.exceptionHandler = { _, _ in }
        js.setObject(ctx.base, forKeyedSubscript: "baseUrl" as NSString)
        js.setObject(ctx.searchKey, forKeyedSubscript: "searchKey" as NSString)
        js.setObject(ctx.page, forKeyedSubscript: "page" as NSString)
        js.setObject(safeText(node), forKeyedSubscript: "result" as NSString)
        js.setObject(safeText(node), forKeyedSubscript: "html" as NSString)
        if let book = ctx.book {
            js.setObject(["name": book.name, "author": book.author, "url": book.bookUrl], forKeyedSubscript: "book" as NSString)
        }
        let java = JSValue(newObjectIn: js)
        let ajax: @convention(block) (String) -> String = { url in
            Net.sync(url) ?? ""
        }
        let ajaxWithOpts: @convention(block) (String, JSValue) -> String = { url, _ in
            Net.sync(url) ?? ""
        }
        let b64en: @convention(block) (String) -> String = { s in
            s.data(using: .utf8)?.base64EncodedString() ?? ""
        }
        let b64de: @convention(block) (String) -> String = { s in
            guard let d = Data(base64Encoded: s) else { return "" }
            return String(data: d, encoding: .utf8) ?? ""
        }
        let log: @convention(block) (JSValue) -> String = { _ in "" }
        java?.setObject(ajax, forKeyedSubscript: "ajax" as NSString)
        java?.setObject(ajaxWithOpts, forKeyedSubscript: "ajaxAll" as NSString)
        java?.setObject(b64en, forKeyedSubscript: "base64Encode" as NSString)
        java?.setObject(b64de, forKeyedSubscript: "base64Decode" as NSString)
        java?.setObject(log, forKeyedSubscript: "log" as NSString)
        js.setObject(java, forKeyedSubscript: "java" as NSString)
        if let d = ctx.json, let data = try? JSONSerialization.data(withJSONObject: d),
           let s = String(data: data, encoding: .utf8) {
            js.evaluateScript("var json = \(s);")
        }
        return js
    }

    // MARK: - 正文转纯文本（保留分段）

    static func plain(_ html: String) -> String {
        guard !html.isEmpty else { return "" }
        guard let doc = try? SwiftSoup.parseBodyFragment(html), let body = doc.body() else { return html }
        var out = ""
        func walk(_ node: Node) {
            if let t = node as? TextNode {
                out += t.text()
                return
            }
            guard let e = node as? Element else {
                for c in node.getChildNodes() { walk(c) }
                return
            }
            let tag = e.tagName().lowercased()
            if ["script", "style", "iframe", "noscript"].contains(tag) { return }
            if tag == "br" { out += "\n"; return }
            let block = ["p", "div", "li", "h1", "h2", "h3", "h4", "blockquote", "section", "article", "dd"].contains(tag)
            if block { out += "\n" }
            for c in e.getChildNodes() { walk(c) }
            if block { out += "\n" }
        }
        for c in body.getChildNodes() { walk(c) }
        return tidy(out)
    }

    static func tidy(_ s: String) -> String {
        let lines = s.replacingOccurrences(of: "\u{00A0}", with: " ")
            .components(separatedBy: "\n")
            .map { $0.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
                     .trimmingCharacters(in: .whitespaces) }
        var out: [String] = []
        var blanks = 0
        for l in lines {
            if l.isEmpty {
                blanks += 1
                if blanks <= 1 { out.append("") }
            } else {
                blanks = 0
                out.append(l)
            }
        }
        return out.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - 净化规则

    static func purify(_ text: String, rules: String?) -> String {
        guard let rules, !rules.isEmpty else { return text }
        var out = text
        for raw in rules.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { continue }
            var pattern = ""
            var repl = ""
            if line.contains("###") {
                let p = line.components(separatedBy: "###")
                pattern = p[0]; repl = p.count > 1 ? p[1] : ""
            } else if line.hasPrefix("/") {
                if let r = line.range(of: "/", options: [], range: line.index(after: line.startIndex)..<line.endIndex) {
                    pattern = String(line[line.index(after: line.startIndex)..<r.lowerBound])
                    let tail = String(line[r.upperBound...])
                    if let last = tail.range(of: "/", options: .backwards) {
                        repl = String(tail[..<last.lowerBound])
                    } else { repl = "" }
                }
            } else if line.contains("##") {
                let p = line.components(separatedBy: "##")
                pattern = p[0]; repl = p.count > 1 ? p[1] : ""
            } else {
                pattern = line
            }
            guard !pattern.isEmpty else { continue }
            out = out.replacingOccurrences(of: pattern, with: repl.replacingOccurrences(of: "\\n", with: "\n"),
                                           options: .regularExpression)
        }
        return out
    }
}
