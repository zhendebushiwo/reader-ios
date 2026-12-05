import Foundation
import SwiftSoup
import JavaScriptCore
import CommonCrypto

/// 规则上下文：一次抓取里所有规则共享的环境
struct RuleContext {
    var base: String = ""
    var searchKey: String?
    var page: Int?
    var book: Book?
    var source: BookSource?
    var doc: Document?
    var json: Any?
    var html: String?
}

/// 阅读3.0 规则求值：选择器链 / 属性 / CSS / JSONPath / JS / 模板 / 正则替换
enum Rule {

    static let attributeNames: Set<String> = [
        "text", "content", "textcontent", "textnodes", "owntext",
        "html", "all", "outerhtml", "href", "src", "value", "title",
        "data-src", "data-original", "action"
    ]

    // MARK: - URL / 模板

    static func absolute(_ url: String, base: String) -> String {
        let u = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if u.isEmpty { return "" }
        if u.lowercased().hasPrefix("http") { return u }
        if u.hasPrefix("//") { return "https:" + u }
        guard !base.isEmpty else { return u }
        if u.hasPrefix("/"), var comps = URLComponents(string: base) {
            let pq = u.components(separatedBy: "?")
            comps.path = pq.first ?? u
            comps.query = pq.count > 1 ? pq.dropFirst().joined(separator: "?") : nil
            return comps.url?.absoluteString ?? u
        }
        guard let b = URL(string: base) else { return u }
        return URL(string: u, relativeTo: b)?.absoluteString ?? u
    }

    static func render(_ tpl: String, ctx: RuleContext) -> String {
        guard tpl.contains("{{") else { return tpl }
        var out = tpl
        var guardCount = 0
        while guardCount < 20,
              let s = out.range(of: "{{"),
              let e = out.range(of: "}}", range: s.upperBound..<out.endIndex) {
            guardCount += 1
            let key = String(out[s.upperBound..<e.lowerBound]).trimmingCharacters(in: .whitespaces)
            let v = value(key, ctx: ctx)
            out.replaceSubrange(s.lowerBound..<e.upperBound, with: v)
        }
        return out
    }

    private static func value(_ key: String, ctx: RuleContext) -> String {
        switch key {
        case "key", "searchKey": return ctx.searchKey ?? ""
        case "page": return String(ctx.page ?? 1)
        case "baseUrl": return ctx.base
        case "book.name": return ctx.book?.name ?? ""
        case "book.author": return ctx.book?.author ?? ""
        case "book.bookUrl": return ctx.book?.bookUrl ?? ""
        case "source.bookSourceUrl": return ctx.source?.url ?? ""
        case "source.bookSourceName": return ctx.source?.name ?? ""
        case "": return ""
        default:
            if key.hasPrefix("$") {
                if let json = ctx.json, let v = JSONPath.value(key, json: json) {
                    if let s = v as? String { return s }
                    if let n = v as? NSNumber { return n.stringValue }
                }
                return ""
            }
            let exprChars = CharacterSet(charactersIn: "()?+*'\":,")
            if key.rangeOfCharacter(from: exprChars) != nil || key.hasPrefix("java.") || key.hasPrefix("encodeURI") {
                return js("(" + key + ")", ctx: ctx) ?? ""
            }
            return ""
        }
    }

    private static func withResult(_ ctx: RuleContext, _ value: String?) -> RuleContext {
        var c = ctx
        c.html = value
        return c
    }

    // MARK: - 取值

    static func text(_ rule: String?, node: Element?, ctx: RuleContext) -> String? {
        guard var r = rule?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty else { return nil }
        r = render(r, ctx: ctx)
        if let rj = r.range(of: "@js:") {
            let prefix = String(r[..<rj.lowerBound]).trimmingCharacters(in: .whitespaces)
            let code = String(r[rj.upperBound...])
            let base = prefix.isEmpty ? ctx.html : text(prefix, node: node, ctx: ctx)
            var out = js(code, ctx: ctx, result: base)
            if let out, out.hasPrefix("[") || out.hasPrefix("{") { return out }
            return out
        }
        if let s1 = r.range(of: "<js>"), let e1 = r.range(of: "</js>", range: s1.upperBound..<r.endIndex) {
            let prefix = String(r[..<s1.lowerBound]).trimmingCharacters(in: .whitespaces)
            let code = String(r[s1.upperBound..<e1.lowerBound])
            let suffix = String(r[e1.upperBound...]).trimmingCharacters(in: .whitespaces)
            let base = prefix.isEmpty ? ctx.html : text(prefix, node: node, ctx: ctx)
            guard var out = js(code, ctx: ctx, result: base) else { return nil }
            if !suffix.isEmpty { out = Rule.text(suffix, node: node, ctx: withResult(ctx, out)) ?? out }
            return out
        }
        let (core, regex, repl) = splitRegex(r)
        var results: [String] = []
        for alt in core.components(separatedBy: "||") {
            var pieces: [String] = []
            for p in alt.components(separatedBy: "&&") {
                let s = p.trimmingCharacters(in: .whitespaces)
                if s.isEmpty { continue }
                if let v = eval(s, node: node, ctx: ctx), !v.isEmpty { pieces.append(v) }
            }
            if !pieces.isEmpty { results.append(pieces.joined(separator: " ")) }
        }
        guard var v = results.first else { return nil }
        if let regex { v = applyRegex(v, regex: regex, replacement: repl) }
        return v.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func elements(_ rule: String?, from root: Element) -> [Element] {
        guard let raw = rule?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return [] }
        let core = splitRegex(raw).0
        var out: [Element] = []
        for alt in core.components(separatedBy: "||") {
            let a = alt.trimmingCharacters(in: .whitespaces)
            if a.isEmpty || a.hasPrefix("$") || a.hasPrefix("<js>") { continue }
            var cur: [Element] = [root]
            for seg in segments(a) {
                let s = seg.trimmingCharacters(in: .whitespaces)
                if s.isEmpty { continue }
                if s.hasPrefix("@css:") || s.hasPrefix("css:") {
                    let q = s.hasPrefix("@css:") ? String(s.dropFirst(5)) : String(s.dropFirst(4))
                    cur = cur.flatMap { (try? $0.select(q).array()) ?? [] }
                } else if s.hasPrefix("@js:") || s.hasPrefix("js:") {
                    break
                } else if attributeNames.contains(s.lowercased()) {
                    continue
                } else {
                    cur = cur.flatMap { select(s, in: [$0]) }
                }
            }
            out = cur
            if !out.isEmpty { break }
        }
        return out
    }

    private static func eval(_ rule: String, node: Element?, ctx: RuleContext) -> String? {
        let r = rule.trimmingCharacters(in: .whitespaces)
        if r.isEmpty { return nil }
        if r.hasPrefix("$") || r.hasPrefix("@json:") { return jsonPath(r, node: node, ctx: ctx) }

        let segs = segments(r)
        var nodes: [Element] = node.map { [$0] } ?? ctx.doc.map { [$0] } ?? []
        var value: String?

        for rawSeg in segs {
            let s = rawSeg.trimmingCharacters(in: .whitespaces)
            if s.isEmpty { continue }
            if s.hasPrefix("@css:") || s.hasPrefix("css:") {
                let q = s.hasPrefix("@css:") ? String(s.dropFirst(5)) : String(s.dropFirst(4))
                nodes = nodes.flatMap { (try? $0.select(q).array()) ?? [] }
                continue
            }
            if s.hasPrefix("@js:") || s.hasPrefix("js:") {
                let code = s.hasPrefix("@js:") ? String(s.dropFirst(4)) : String(s.dropFirst(3))
                value = js(code, ctx: ctx, result: value)
                continue
            }
            if attributeNames.contains(s.lowercased()) {
                value = attribute(s, nodes: nodes)
                continue
            }
            nodes = select(s, in: nodes)
        }

        if let v = value, !v.isEmpty { return v }
        if nodes.isEmpty { return nil }
        return nodes.map { (try? $0.text()) ?? "" }.joined(separator: "\n")
    }

    private static func attribute(_ name: String, nodes: [Element]) -> String? {
        guard !nodes.isEmpty else { return nil }
        let n = name.lowercased()
        switch n {
        case "text", "textcontent", "content":
            return nodes.map { (try? $0.text()) ?? "" }.joined(separator: "\n")
        case "owntext", "textnodes":
            return nodes.map { ownText($0) }.joined(separator: "\n")
        case "html":
            return nodes.compactMap { try? $0.html() }.joined(separator: "\n")
        case "outerhtml", "all":
            return nodes.compactMap { try? $0.outerHtml() }.joined(separator: "\n")
        default:
            return nodes.compactMap { (try? $0.attr(name)) }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
    }

    private static func ownText(_ e: Element) -> String {
        var out = ""
        for child in e.getChildNodes() {
            if let t = child as? TextNode { out += t.getWholeText() }
        }
        return out.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func select(_ path: String, in roots: [Element]) -> [Element] {
        let p = path.trimmingCharacters(in: .whitespaces)
        if p.isEmpty || p == "." { return roots }

        if p.hasPrefix("text.") {
            let target = String(p.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            var out: [Element] = []
            for r in roots {
                let all = (try? r.getAllElements().array()) ?? []
                out += all.filter { (try? $0.text())?.trimmingCharacters(in: .whitespacesAndNewlines) == target }
            }
            return out
        }
        if p.hasPrefix("children") {
            let (_, range) = splitIndex(p)
            var out: [Element] = []
            for r in roots { out += (try? r.children().array()) ?? [] }
            return slice(out, range)
        }

        let (sel, range) = splitIndex(p)
        let q = normalize(sel)
        var out: [Element] = []
        for r in roots {
            if q.isEmpty { out.append(r); continue }
            out += (try? r.select(q).array()) ?? []
        }
        return slice(out, range)
    }

    private static func normalize(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("class.") {
            s = "." + String(s.dropFirst(6))
        } else if s.hasPrefix("id.") {
            s = "#" + String(s.dropFirst(3))
        } else if s.hasPrefix("tag.") {
            s = String(s.dropFirst(4))
        } else if s.hasPrefix("@") {
            s = String(s.dropFirst())
        }
        return s
    }

    private static func splitIndex(_ p: String) -> (String, ClosedRange<Int>?) {
        guard let re = try? NSRegularExpression(pattern: "\\.(-?\\d+)(?::(-?\\d+))?$") else { return (p, nil) }
        let ns = p as NSString
        guard let m = re.firstMatch(in: p, range: NSRange(location: 0, length: ns.length)) else { return (p, nil) }
        let base = ns.substring(to: m.range.location)
        let a = Int(ns.substring(with: m.range(at: 1))) ?? 0
        var b = a
        if m.range(at: 2).location != NSNotFound, let v = Int(ns.substring(with: m.range(at: 2))) { b = v }
        return (base, a <= b ? a...b : b...a)
    }

    private static func slice(_ list: [Element], _ range: ClosedRange<Int>?) -> [Element] {
        guard let r = range else { return list }
        let n = list.count
        guard n > 0 else { return [] }
        func idx(_ i: Int) -> Int { i < 0 ? n + i : i }
        let a = max(0, min(n - 1, idx(r.lowerBound)))
        let b = max(0, min(n - 1, idx(r.upperBound)))
        guard a <= b else { return [] }
        return Array(list[a...b])
    }

    private static func segments(_ rule: String) -> [String] {
        var out: [String] = []
        var cur = ""
        var i = rule.startIndex
        while i < rule.endIndex {
            let ch = rule[i]
            if ch == "@" {
                let rest = rule[rule.index(after: i)...]
                if rest.hasPrefix("css:") || rest.hasPrefix("js:") {
                    if !cur.isEmpty { out.append(cur); cur = "" }
                    out.append("@" + String(rest.prefix(4)))
                    i = rule.index(i, offsetBy: 5)
                    continue
                }
                if !cur.isEmpty { out.append(cur) }
                cur = ""
                i = rule.index(after: i)
                continue
            }
            cur.append(ch)
            i = rule.index(after: i)
        }
        if !cur.isEmpty { out.append(cur) }
        return out.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func splitRegex(_ rule: String) -> (String, String?, String?) {
        guard rule.contains("##") else { return (rule, nil, nil) }
        let parts = rule.components(separatedBy: "##")
        guard parts.count >= 2 else { return (rule, nil, nil) }
        let core = parts[0]
        let pattern = parts[1]
        let repl = parts.count >= 3 ? parts[2] : ""
        return (core, pattern, repl)
    }

    private static func applyRegex(_ text: String, regex: String, replacement: String?) -> String {
        guard let re = try? NSRegularExpression(pattern: regex, options: [.dotMatchesLineSeparators]) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        if let repl = replacement, !repl.isEmpty {
            return re.stringByReplacingMatches(in: text, range: range, withTemplate: repl)
        }
        return re.stringByReplacingMatches(in: text, range: range, withTemplate: "")
    }

    private static func jsonPath(_ rule: String, node: Element?, ctx: RuleContext) -> String? {
        var path = rule
        if path.hasPrefix("@json:") { path = String(path.dropFirst(6)) }
        var obj: Any? = ctx.json
        if obj == nil {
            let raw: String? = ctx.html ?? (try? node?.text())
            if let raw, let d = raw.data(using: .utf8) {
                obj = try? JSONSerialization.jsonObject(with: d)
            }
        }
        guard let obj else { return nil }
        let v = JSONPath.value(path, json: obj)
        if let s = v as? String { return s }
        if let arr = v as? [Any] { return arr.map { "\($0)" }.joined(separator: "\n") }
        if let v { return "\(v)" }
        return nil
    }

    // MARK: - JS 规则

    static func js(_ code: String, ctx: RuleContext, result: String? = nil) -> String? {
        guard let c = JSContext() else { return nil }
        c.exceptionHandler = { _, _ in }

        let ajax: @convention(block) (String) -> String = { url in
            Net.sync(url, referer: ctx.base) ?? ""
        }
        let ajaxAll: @convention(block) ([String]) -> [String] = { urls in
            urls.map { Net.sync($0, referer: ctx.base) ?? "" }
        }
        let b64e: @convention(block) (String) -> String = { s in
            Data(s.utf8).base64EncodedString()
        }
        let b64d: @convention(block) (String) -> String = { s in
            guard let d = Data(base64Encoded: s) else { return "" }
            return String(data: d, encoding: .utf8) ?? ""
        }
        let md5: @convention(block) (String) -> String = { s in
            md5Hex(s)
        }
        let cookie: @convention(block) (String) -> String = { url in
            Net.cookieHeader(Net.loginCookies(ctx.source?.loginInfo), for: url)
        }
        let getString: @convention(block) (String) -> String = { rule in
            Rule.text(rule, node: ctx.doc, ctx: ctx) ?? ""
        }
        let post: @convention(block) (String, String) -> String = { url, body in
            Net.syncPost(url, body: body, referer: ctx.base) ?? ""
        }
        let aes: @convention(block) (String, String, String, String) -> String = { data, key, mode, iv in
            aesDecodeToString(data, key: key, mode: mode, iv: iv) ?? ""
        }

        c.setObject(unsafeBitCast(ajax, to: AnyObject.self), forKeyedSubscript: "jsAjax" as NSString)
        c.setObject(unsafeBitCast(ajaxAll, to: AnyObject.self), forKeyedSubscript: "jsAjaxAll" as NSString)
        c.setObject(unsafeBitCast(b64e, to: AnyObject.self), forKeyedSubscript: "jsB64E" as NSString)
        c.setObject(unsafeBitCast(b64d, to: AnyObject.self), forKeyedSubscript: "jsB64D" as NSString)
        c.setObject(unsafeBitCast(md5, to: AnyObject.self), forKeyedSubscript: "jsMD5" as NSString)
        c.setObject(unsafeBitCast(cookie, to: AnyObject.self), forKeyedSubscript: "jsCookie" as NSString)
        c.setObject(unsafeBitCast(getString, to: AnyObject.self), forKeyedSubscript: "jsGetString" as NSString)
        c.setObject(unsafeBitCast(post, to: AnyObject.self), forKeyedSubscript: "jsPost" as NSString)
        c.setObject(unsafeBitCast(aes, to: AnyObject.self), forKeyedSubscript: "jsAes" as NSString)

        c.setObject(result ?? "", forKeyedSubscript: "__result" as NSString)
        c.setObject(ctx.base, forKeyedSubscript: "__baseUrl" as NSString)
        c.setObject(ctx.searchKey ?? "", forKeyedSubscript: "__key" as NSString)
        c.setObject(ctx.page ?? 1, forKeyedSubscript: "__page" as NSString)
        if let html = ctx.html { c.setObject(html, forKeyedSubscript: "__html" as NSString) }

        let preamble = """
        var __store = {};
        var java = {
            post: function(u, b){ return jsPost(String(u), String(b === undefined ? '' : b)); },
            getString: function(r){ return jsGetString(String(r)); },
            put: function(k, v){ __store[String(k)] = v; },
            get: function(k){ return __store[String(k)]; },
            aesBase64DecodeToString: function(s, k, t, iv){ return jsAes(String(s), String(k), String(t === undefined ? '' : t), String(iv === undefined ? '' : iv)); },
            ajax: function(u){ return jsAjax(String(u)); },
            ajaxAll: function(list){ return jsAjaxAll(list); },
            base64Encode: function(s){ return jsB64E(String(s)); },
            base64Decode: function(s){ return jsB64D(String(s)); },
            md5Encode: function(s){ return jsMD5(String(s)); },
            urlEncode: function(s){ return encodeURIComponent(String(s)); },
            timeFormat: function(t){ return String(t); },
            log: function(){}
        };
        var cookie = { getCookie: function(u){ return jsCookie(String(u)); } };
        var source = { getKey: function(){ return ""; }, getLoginInfo: function(){ return null; }, bookSourceUrl: "" };
        var result = __result;
        var baseUrl = __baseUrl;
        var key = __key;
        var page = __page;
        var html = __html;
        """
        c.evaluateScript(preamble)
            if let src = ctx.source, let d = try? JSONSerialization.data(withJSONObject: sourceJSON(src)),
               let s = String(data: d, encoding: .utf8) {
                c.evaluateScript("""
                var source = JSON.parse(\(jsStringLiteral(s)));
                source.getKey = function(){ return String(source.bookSourceUrl || ''); };
                """)
            }
        if let lib = ctx.source?.jsLib, !lib.isEmpty {
            c.evaluateScript(lib)
        }
        if let json = ctx.json, let d = try? JSONSerialization.data(withJSONObject: json),
           let s = String(data: d, encoding: .utf8) {
            c.evaluateScript("var json = JSON.parse(\(jsStringLiteral(s)));")
        }

        let v = c.evaluateScript(code)
        if let s = v?.toString(), s != "undefined", s != "null" { return s }
        return nil
    }

    private static func jsStringLiteral(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]),
              let arr = String(data: d, encoding: .utf8) else { return "\"\"" }
        return String(arr.dropFirst().dropLast())
    }

    static func sourceJSON(_ src: BookSource) -> [String: Any] {
        var d: [String: Any] = [
            "bookSourceUrl": src.url,
            "bookSourceName": src.name,
            "bookSourceGroup": src.group ?? "",
            "enabled": src.enabled,
            "searchUrl": src.searchUrl ?? "",
            "exploreUrl": src.exploreUrl ?? "",
            "header": src.header ?? "",
            "loginUrl": src.loginUrl ?? "",
            "bookSourceType": src.type
        ]
        if let search = try? JSONEncoder().encode(src.ruleSearch),
           let obj = try? JSONSerialization.jsonObject(with: search) { d["ruleSearch"] = obj }
        if let toc = try? JSONEncoder().encode(src.ruleToc),
           let obj = try? JSONSerialization.jsonObject(with: toc) { d["ruleToc"] = obj }
        if let info = try? JSONEncoder().encode(src.ruleBookInfo),
           let obj = try? JSONSerialization.jsonObject(with: info) { d["ruleBookInfo"] = obj }
        if let content = try? JSONEncoder().encode(src.ruleContent),
           let obj = try? JSONSerialization.jsonObject(with: content) { d["ruleContent"] = obj }
        return d
    }

    /// AES 解密（base64 输入），支持 ECB/CBC + PKCS5/7
    static func aesDecodeToString(_ data: String, key: String, mode: String, iv: String) -> String? {
        guard let cipher = Data(base64Encoded: data), !cipher.isEmpty,
              let keyData = key.data(using: .utf8) else { return nil }
        let isCBC = mode.uppercased().contains("CBC")
        var opts = CCOptions(kCCOptionPKCS7Padding)
        if !isCBC { opts = CCOptions(kCCOptionPKCS7Padding | kCCOptionECBMode) }
        let ivData = iv.isEmpty ? Data(count: 16) : (iv.data(using: .utf8) ?? Data(count: 16))
        let keyLen = keyData.count
        let keyBytes = [UInt8](keyData)
        var buffer = Data(count: cipher.count + 16)
        var numBytes: Int = 0
        let status: Int32 = buffer.withUnsafeMutableBytes { outPtr in
            cipher.withUnsafeBytes { inPtr in
                keyData.withUnsafeBytes { keyPtr in
                    ivData.withUnsafeBytes { ivPtr in
                        CCCrypt(CCOperation(kCCDecrypt), CCAlgorithm(kCCAlgorithmAES), opts,
                                keyPtr.baseAddress, keyLen,
                                isCBC ? ivPtr.baseAddress : nil,
                                inPtr.baseAddress, cipher.count,
                                outPtr.baseAddress, outPtr.count,
                                &numBytes)
                    }
                }
            }
        }
        guard status == CCCryptorStatus(kCCSuccess), numBytes > 0 else { return nil }
        let outData = buffer.prefix(numBytes)
        return String(data: outData, encoding: .utf8)
    }

    static func md5Hex(_ s: String) -> String {
        guard let d = s.data(using: .utf8) else { return "" }
        var digest = [UInt8](repeating: 0, count: Int(CC_MD5_DIGEST_LENGTH))
        d.withUnsafeBytes { bytes in
            _ = CC_MD5(bytes.baseAddress, CC_LONG(d.count), &digest)
        }
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 正文清洗

    static func plain(_ raw: String) -> String {
        guard !raw.isEmpty else { return "" }
        var s = raw
        s = s.replacingOccurrences(of: "<script[^>]*>[\\s\\S]*?</script>", with: "", options: [.regularExpression, .caseInsensitive], range: nil)
        s = s.replacingOccurrences(of: "<style[^>]*>[\\s\\S]*?</style>", with: "", options: [.regularExpression, .caseInsensitive], range: nil)
        s = s.replacingOccurrences(of: "<br\\s*/?>", with: "\n", options: [.regularExpression, .caseInsensitive], range: nil)
        s = s.replacingOccurrences(of: "</p>", with: "\n\n", options: [.regularExpression, .caseInsensitive], range: nil)
        s = s.replacingOccurrences(of: "</div>", with: "\n", options: [.regularExpression, .caseInsensitive], range: nil)
        s = s.replacingOccurrences(of: "</li>", with: "\n", options: [.regularExpression, .caseInsensitive], range: nil)
        s = s.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression, range: nil)
        s = s.replacingOccurrences(of: "&nbsp;", with: " ")
        s = s.replacingOccurrences(of: "&amp;", with: "&")
        s = s.replacingOccurrences(of: "&lt;", with: "<")
        s = s.replacingOccurrences(of: "&gt;", with: ">")
        s = s.replacingOccurrences(of: "&quot;", with: "\"")
        s = s.replacingOccurrences(of: "&#39;", with: "'")
        let lines = s.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    static func purify(_ text: String, rules: String?) -> String {
        guard let rules, !rules.isEmpty else { return text }
        var out = text
        for line in rules.components(separatedBy: .newlines) {
            let l = line.trimmingCharacters(in: .whitespaces)
            if l.isEmpty { continue }
            out = applyPurify(out, rule: l)
        }
        return out
    }

    private static func applyPurify(_ text: String, rule: String) -> String {
        if rule.hasPrefix("###") {
            return text.replacingOccurrences(of: String(rule.dropFirst(3)), with: "")
        }
        if rule.hasPrefix("/") {
            let parts = rule.components(separatedBy: "/")
            if parts.count >= 3, let re = try? NSRegularExpression(pattern: parts[1], options: [.dotMatchesLineSeparators]) {
                let range = NSRange(text.startIndex..<text.endIndex, in: text)
                return re.stringByReplacingMatches(in: text, range: range, withTemplate: parts.dropFirst(2).joined(separator: "/"))
            }
            return text
        }
        if rule.contains("##") {
            let (_, regex, repl) = splitRegex(rule)
            if let regex { return applyRegex(text, regex: regex, replacement: repl) }
        }
        return text.replacingOccurrences(of: rule, with: "")
    }
}
