import Foundation
import Combine

final class Store: ObservableObject {
    static let shared = Store()

    @Published var sources: [BookSource] = [] { didSet { save(sources, "sources") } }
    @Published var books: [Book] = [] { didSet { save(books, "books") } }
    @Published var subscriptions: [Subscription] = [] { didSet { save(subscriptions, "subs") } }
    @Published var replaceRules: [ReplaceRule] = [] { didSet { save(replaceRules, "replace") } }
    @Published var settings = ReaderSettings() { didSet { save(settings, "settings") } }
    @Published var progress: [String: Int] = [:] { didSet { save(progress, "progress") } }
    @Published var favorites: [String] = [] { didSet { save(favorites, "favorites") } }

    private let dir: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        dir = base.appendingPathComponent("Reader", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        sources = load("sources") ?? []
        books = load("books") ?? []
        subscriptions = load("subs") ?? []
        replaceRules = load("replace") ?? [
            ReplaceRule(name: "去广告词", pattern: "(本章由.{0,20}?提供|请记住.{0,20}?|手机用户请浏览.{0,30}?阅读)", replacement: "", isRegex: true)
        ]
        settings = load("settings") ?? ReaderSettings()
        progress = load("progress") ?? [:]
        favorites = load("favorites") ?? []
    }

    // MARK: 持久化

    private func url(_ name: String) -> URL {
        dir.appendingPathComponent("\(name).json")
    }

    private func save<T: Encodable>(_ value: T, _ name: String) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        try? data.write(to: url(name), options: .atomic)
    }

    private func load<T: Decodable>(_ name: String) -> T? {
        guard let data = try? Data(contentsOf: url(name)) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }

    // MARK: 书源

    func setStatus(_ id: UUID, _ report: Validator.Report) {
        guard let i = sources.firstIndex(where: { $0.id == id }) else { return }
        sources[i].status = report.verdict.rawValue
        sources[i].statusDetail = report.text
        sources[i].checkedAt = Date()
    }

    func validateAll() {
        let list = sources.filter { $0.enabled }
        Validator.checkAll(list, onResult: { id, report in
            self.setStatus(id, report)
        }, completion: { })
    }


    @discardableResult
    func importSources(urlString: String) async -> Int {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), trimmed.hasPrefix("http") else { return -1 }
        guard let text = try? await Net.fetch(Net.Req(url: trimmed)) else { return -1 }
        let report = await MainActor.run { self.importReport(json: text) }
        let n = report.added + report.updated
        if n > 0 { UserDefaults.standard.set(trimmed, forKey: "lastSourceImportURL") }
        return n
    }

    struct ImportReport {
        var added = 0
        var updated = 0
        var failed = 0
        var extra: String?
        var message: String {
            if let extra { return extra }
            if added == 0 && updated == 0 && failed == 0 { return "没有识别到书源，检查 JSON 结构" }
            var parts: [String] = []
            if updated > 0 { parts.append("更新 \(updated)") }
            if added > 0 { parts.append("新增 \(added)") }
            if failed > 0 { parts.append("失败 \(failed)") }
            return parts.joined(separator: " · ")
        }
    }

    /// 宽容解析：单个对象 / 数组 / {"bookSources":[...]} / 其他键包一层 / 逐行 JSON
    func importReport(json text: String) -> ImportReport {
        var report = ImportReport()
        var raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("\u{FEFF}") { raw = String(raw.dropFirst()) }
        guard !raw.isEmpty else { report.extra = "内容为空"; return report }

        var dicts: [[String: Any]] = []
        if let data = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) {
            dicts = Self.sourceDicts(from: obj)
        }
        if dicts.isEmpty {
            for line in raw.components(separatedBy: "\n") {
                let l = line.trimmingCharacters(in: .whitespaces)
                guard l.hasPrefix("{"), let d = l.data(using: .utf8),
                      let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { continue }
                dicts.append(obj)
            }
        }
        guard !dicts.isEmpty else {
            report.extra = "不是可识别的书源 JSON（可能是网页链接，请用「链接」方式）"
            return report
        }

        for d in dicts {
            guard let data = try? JSONSerialization.data(withJSONObject: d),
                  var src = try? JSONDecoder().decode(BookSource.self, from: data),
                  !src.url.isEmpty else {
                report.failed += 1
                continue
            }
            if let i = sources.firstIndex(where: { $0.url == src.url }) {
                src.id = sources[i].id
                sources[i] = src
                report.updated += 1
            } else {
                src.id = UUID()
                sources.append(src)
                report.added += 1
            }
        }
        save(sources, "sources")
        return report
    }

    private static func sourceDicts(from obj: Any) -> [[String: Any]] {
        if let arr = obj as? [[String: Any]] { return arr }
        if let d = obj as? [String: Any] {
            if d["bookSourceUrl"] != nil || d["bookSourceName"] != nil { return [d] }
            for key in ["bookSources", "sources", "data", "list", "items", "result"] {
                if let arr = d[key] as? [[String: Any]] { return arr }
                if let inner = d[key], !(inner is NSNull) {
                    let nested = sourceDicts(from: inner)
                    if !nested.isEmpty { return nested }
                }
            }
            let mapped = d.values.compactMap { $0 as? [String: Any] }.filter { $0["bookSourceUrl"] != nil }
            if !mapped.isEmpty { return mapped }
        }
        if let arr = obj as? [Any] {
            return arr.compactMap { sourceDicts(from: $0).first }
        }
        return []
    }

    func importSources(json text: String) -> Int {
        guard let d = text.data(using: .utf8) else { return 0 }
        var parsed: [BookSource] = []
        if let arr = try? JSONDecoder().decode([BookSource].self, from: d) {
            parsed = arr
        } else if let one = try? JSONDecoder().decode(BookSource.self, from: d) {
            parsed = [one]
        } else if let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
                  let arr = obj["bookSources"] as? [[String: Any]] {
            for item in arr {
                if let dd = try? JSONSerialization.data(withJSONObject: item),
                   let s = try? JSONDecoder().decode(BookSource.self, from: dd) {
                    parsed.append(s)
                }
            }
        }
        guard !parsed.isEmpty else { return 0 }

        var added = 0
        for var s in parsed {
            if let i = sources.firstIndex(where: { $0.url == s.url && !s.url.isEmpty }) {
                s.id = sources[i].id
                sources[i] = s
            } else {
                s.id = UUID()
                sources.append(s)
            }
            added += 1
        }
        return added
    }

    func toggleSource(_ s: BookSource) {
        if let i = sources.firstIndex(where: { $0.id == s.id }) {
            sources[i].enabled.toggle()
        }
    }

    func deleteSource(_ s: BookSource) {
        sources.removeAll { $0.id == s.id }
    }

    var enabledSources: [BookSource] { sources.filter { $0.enabled } }

    // MARK: 书架

    func addBook(_ b: Book) {
        if let i = books.firstIndex(where: { $0.bookUrl == b.bookUrl }) {
            books[i].lastChapter = b.lastChapter
        } else {
            books.insert(b, at: 0)
        }
    }

    func removeBook(_ b: Book) {
        books.removeAll { $0.id == b.id }
    }

    func toggleFavorite(_ chapter: Chapter) {
        let key = chapter.url
        if favorites.contains(key) { favorites.removeAll { $0 == key } } else { favorites.append(key) }
    }

    // MARK: 净化

    func clean(_ text: String) -> String {
        var out = text
        for r in replaceRules where r.enabled {
            if r.isRegex {
                out = out.replacingOccurrences(of: r.pattern, with: r.replacement, options: .regularExpression)
            } else {
                out = out.replacingOccurrences(of: r.pattern, with: r.replacement)
            }
        }
        return out.clean
    }
}
