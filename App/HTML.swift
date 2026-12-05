import Foundation

// MARK: - 轻量 HTML 树

final class HTMLNode {
    var tag: String
    var attrs: [String: String]
    var children: [HTMLNode] = []
    var text: String = ""
    weak var parent: HTMLNode?

    init(tag: String, attrs: [String: String] = [:]) {
        self.tag = tag
        self.attrs = attrs
    }

    var allText: String {
        var out = text
        for c in children { out += c.allText }
        return out
    }

    func allNodes() -> [HTMLNode] {
        var out: [HTMLNode] = []
        for c in children {
            out.append(c)
            out.append(contentsOf: c.allNodes())
        }
        return out
    }
}

enum HTML {
    static func parse(_ html: String) -> HTMLNode {
        let root = HTMLNode(tag: "root")
        var stack: [HTMLNode] = [root]
        var buffer = ""
        var idx = html.startIndex

        func flush() {
            if !buffer.isEmpty {
                stack.last?.text += decode(buffer)
                buffer = ""
            }
        }

        while idx < html.endIndex {
            guard let lt = html[idx...].firstIndex(of: "<") else {
                buffer += String(html[idx...])
                break
            }
            buffer += String(html[idx..<lt])
            idx = lt
            guard let gt = html[idx...].firstIndex(of: ">") else {
                buffer += String(html[idx...])
                break
            }
            let inner = String(html[html.index(after: idx)..<gt])
            idx = html.index(after: gt)
            flush()

            if inner.hasPrefix("!") { continue }

            if inner.hasPrefix("/") {
                let name = inner.dropFirst().trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if let i = stack.lastIndex(where: { $0.tag == name }), i > 0 {
                    stack.removeSubrange(i...)
                }
                continue
            }

            var tagPart = inner
            var selfClose = false
            if tagPart.hasSuffix("/") {
                selfClose = true
                tagPart.removeLast()
            }
            let comps = tagPart.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard let first = comps.first else { continue }
            let tag = first.lowercased()
            let attrStr = comps.count > 1 ? String(comps[1]) : ""
            let attrs = attrsFrom(attrStr)

            if tag == "br" {
                stack.last?.text += "\n"
                continue
            }

            if tag == "script" || tag == "style" {
                if let r = html[idx...].range(of: "</\(tag)", options: .caseInsensitive) {
                    idx = r.lowerBound
                }
                continue
            }

            let node = HTMLNode(tag: tag, attrs: attrs)
            stack.last?.children.append(node)
            node.parent = stack.last

            if !selfClose && ["img", "input", "hr", "meta", "link"].contains(tag) == false {
                stack.append(node)
            }
        }
        flush()
        return root
    }

    private static func attrsFrom(_ s: String) -> [String: String] {
        var out: [String: String] = [:]
        guard let re = try? NSRegularExpression(pattern: "([A-Za-z_:][-A-Za-z0-9_:.]*)\\s*=\\s*(?:\"([^\"]*)\"|'([^']*)'|([^\\s>]+))") else { return out }
        let ns = s as NSString
        let ms = re.matches(in: s, range: NSRange(location: 0, length: ns.length))
        for m in ms {
            guard m.numberOfRanges >= 2 else { continue }
            let key = ns.substring(with: m.range(at: 1)).lowercased()
            var value = ""
            for gi in 2..<m.numberOfRanges where m.range(at: gi).location != NSNotFound {
                value = ns.substring(with: m.range(at: gi))
                break
            }
            out[key] = value
        }
        return out
    }

    static func decode(_ s: String) -> String {
        var out = s
        let map = ["&nbsp;": " ", "&amp;": "&", "&lt;": "<", "&gt;": ">", "&quot;": "\"", "&#39;": "'", "&apos;": "'"]
        for (k, v) in map { out = out.replacingOccurrences(of: k, with: v) }
        return out
    }
}

// MARK: - 规则求值

enum RuleEval {
    static func string(_ rule: String?, node: HTMLNode?) -> String? {
        guard var r = rule?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty, let node = node else { return nil }

        if r.contains("||") {
            for alt in r.components(separatedBy: "||") {
                if let v = string(alt, node: node), !v.isEmpty { return v }
            }
            return nil
        }

        var replacePairs: [String] = []
        if r.contains("##") {
            replacePairs = r.components(separatedBy: "##")
            r = replacePairs[0]
        }

        if r.hasPrefix("@css:") { r = String(r.dropFirst(5)) }

        var cur = [node]
        var result: String?

        let steps = r.split(separator: "@").map(String.init)
        for (i, st) in steps.enumerated() {
            let step = st.trimmingCharacters(in: .whitespaces)
            switch step.lowercased() {
            case "text", "textnodes", "owntext":
                result = cur.first?.allText.clean
            case "href":
                result = cur.first?.attrs["href"]
            case "src":
                result = cur.first?.attrs["src"]
            case "html", "content", "all":
                result = cur.first?.allText.clean
            default:
                if i == steps.count - 1 {
                    cur = select(step, from: cur)
                    result = cur.first?.allText.clean
                } else {
                    cur = select(step, from: cur)
                }
            }
            if result != nil { break }
        }

        var out = result?.clean
        if out == nil, steps.count == 1, steps[0] != "text" {
            out = node.allText.clean
        }

        if replacePairs.count > 1, var v = out {
            var k = 1
            while k + 1 < replacePairs.count {
                v = v.replacingOccurrences(of: replacePairs[k], with: replacePairs[k + 1], options: .regularExpression)
                k += 2
            }
            if replacePairs.count % 2 == 1, let extra = replacePairs.last {
                v = v.replacingOccurrences(of: extra, with: "", options: .regularExpression)
            }
            out = v
        }
        return out?.isEmpty == true ? nil : out
    }

    static func nodes(_ rule: String?, from input: [HTMLNode]) -> [HTMLNode] {
        guard var r = rule?.trimmingCharacters(in: .whitespacesAndNewlines), !r.isEmpty else { return [] }
        if r.contains("||") {
            var out: [HTMLNode] = []
            for alt in r.components(separatedBy: "||") {
                out.append(contentsOf: nodes(alt, from: input))
            }
            return out
        }
        if r.hasPrefix("@css:") { r = String(r.dropFirst(5)) }
        let steps = r.split(separator: "@").map(String.init)
        var cur = input
        for st in steps {
            let step = st.trimmingCharacters(in: .whitespaces)
            let low = step.lowercased()
            if ["text", "href", "src", "html", "content"].contains(low) { continue }
            cur = select(step, from: cur)
        }
        return cur
    }

    static func select(_ sel: String, from nodes: [HTMLNode]) -> [HTMLNode] {
        var s = sel.trimmingCharacters(in: .whitespaces)
        if s.isEmpty { return nodes }

        var index: Int?
        if let r = s.range(of: "\\.(-?[0-9]+)$", options: .regularExpression) {
            let num = String(s[r].dropFirst())
            if let v = Int(num) {
                index = v
                s.removeSubrange(r)
            }
        }

        var out: [HTMLNode] = []
        for n in nodes { out.append(contentsOf: match(s, in: n)) }

        guard let idx = index else { return out }
        let real = idx < 0 ? out.count + idx : idx
        if real >= 0 && real < out.count { return [out[real]] }
        return []
    }

    private static func match(_ sel: String, in node: HTMLNode) -> [HTMLNode] {
        let all = node.allNodes()
        let s = sel.trimmingCharacters(in: .whitespaces).lowercased()

        func hasClass(_ node: HTMLNode, _ v: String) -> Bool {
            let cls = (node.attrs["class"] ?? "").lowercased()
            return cls.split(whereSeparator: { $0 == " " }).map(String.init).contains(v)
        }

        if s.hasPrefix("class.") { let v = String(s.dropFirst(6)); return all.filter { hasClass($0, v) } }
        if s.hasPrefix("tag.") { let v = String(s.dropFirst(4)); return all.filter { $0.tag == v } }
        if s.hasPrefix("id.") { let v = String(s.dropFirst(3)); return all.filter { $0.attrs["id"] == v } }
        if s.hasPrefix(".") { let v = String(s.dropFirst()); return all.filter { hasClass($0, v) } }
        if s.hasPrefix("#") { let v = String(s.dropFirst()); return all.filter { $0.attrs["id"] == v } }
        return all.filter { $0.tag == s }
    }
}

extension String {
    var clean: String {
        var s = self
        s = s.replacingOccurrences(of: "\u{00A0}", with: " ")
        s = s.replacingOccurrences(of: "\r\n", with: "\n")
        s = s.replacingOccurrences(of: "\r", with: "\n")
        while s.contains("\n\n\n") { s = s.replacingOccurrences(of: "\n\n\n", with: "\n\n") }
        let lines = s.components(separatedBy: "\n").map {
            $0.replacingOccurrences(of: "[ \\t]+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

// MARK: - 简易 JSONPath

enum JSONPath {
    static func value(_ path: String, json: Any) -> Any? {
        var p = path.trimmingCharacters(in: .whitespaces)
        if p.hasPrefix("$") { p = String(p.dropFirst()) }
        if p.hasPrefix(".") { p = String(p.dropFirst()) }
        if p.isEmpty { return json }

        var cur: Any? = json
        for seg in p.components(separatedBy: ".") {
            guard let c = cur else { return nil }
            if seg.isEmpty { continue }

            var key = seg
            var indexes: [Int?] = []
            while let r = key.range(of: "\\[[0-9]*\\]", options: .regularExpression) {
                let inner = String(key[r]).replacingOccurrences(of: "[", with: "").replacingOccurrences(of: "]", with: "")
                indexes.append(inner.isEmpty ? nil : Int(inner))
                key.removeSubrange(r)
            }

            if !key.isEmpty {
                if key == "*" {
                    cur = c
                } else if let dict = c as? [String: Any] {
                    cur = dict[key]
                } else {
                    return nil
                }
            }

            for idx in indexes {
                guard let arr = cur as? [Any] else { return nil }
                if let i = idx {
                    if i >= 0 && i < arr.count { cur = arr[i] } else { return nil }
                } else {
                    cur = arr
                }
            }
        }
        return cur
    }

    static func string(_ path: String, json: Any) -> String? {
        if let v = value(path, json: json) {
            if let s = v as? String { return s.clean }
            if let n = v as? NSNumber { return n.stringValue }
            if let d = v as? [String: Any], let t = d["text"] as? String { return t.clean }
        }
        return nil
    }
}
