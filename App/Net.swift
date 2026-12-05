import Foundation
import CoreFoundation

/// 网络层：async/await + POST + Cookie + 字符集探测 + 代理兜底
enum Net {
    static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    enum Method: String { case GET, POST }

    struct Req {
        var url: String
        var method: Method = .GET
        var body: String?
        var headers: [String: String] = [:]
        var referer: String?
        var timeout: TimeInterval = 20
        var charset: String?
    }

    enum Failure: LocalizedError {
        case badURL
        case status(Int)
        case network(String)
        case blocked

        var errorDescription: String? {
            switch self {
            case .badURL: return "地址无效"
            case .status(let c): return "站点返回 \(c)"
            case .network(let m): return m
            case .blocked: return "站点无法直连，且代理不可用"
            }
        }
    }

    /// 直连失败时依次尝试的公共 CORS 代理；{url} 会被替换为编码后的目标地址
    static var proxyTemplates: [String] {
        let custom = UserDefaults.standard.string(forKey: "net.proxies") ?? ""
        if !custom.isEmpty {
            return custom.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        }
        return [
            "https://api.allorigins.win/raw?url={url}",
            "https://api.codetabs.com/v1/proxy?quest={url}"
        ]
    }

    static func headers(_ raw: String?) -> [String: String] {
        guard let raw, !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return [:] }
        var out: [String: String] = [:]
        if let d = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
            for (k, v) in obj { out[k] = "\(v)" }
            return out
        }
        for line in raw.components(separatedBy: "\n") {
            let parts = line.components(separatedBy: ":")
            if parts.count >= 2 {
                let k = parts[0].trimmingCharacters(in: .whitespaces)
                let v = parts[1...].joined(separator: ":").trimmingCharacters(in: .whitespaces)
                if !k.isEmpty { out[k] = v }
            }
        }
        return out
    }

    static func fetch(_ r: Req) async throws -> String {
        do {
            return try await direct(r)
        } catch let e as Failure {
            // 站点明确回了状态码 / 地址错误，不走代理
            switch e {
            case .status, .badURL: throw e
            default: break
            }
        } catch {
            throw Failure.network(error.localizedDescription)
        }
        // 只有网络层失败才尝试代理，且每个代理不超过 12 秒
        guard r.method == .GET else { throw Failure.blocked }
        for p in proxyTemplates.prefix(2) {
            guard let enc = r.url.addingPercentEncoding(withAllowedCharacters: .alphanumerics) else { continue }
            var pr = r
            pr.url = p.replacingOccurrences(of: "{url}", with: enc)
            pr.timeout = 12
            if let text = try? await direct(pr) { return text }
        }
        throw Failure.blocked
    }

    // MARK: - Cookie（登录态）

    struct Cookie {
        var name: String
        var value: String
        var domain: String?
    }

    /// 解析书源 loginInfo：JSON 数组 / JSON 对象 / "k=v; k2=v2"
    static func loginCookies(_ raw: String?) -> [Cookie] {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        if let d = raw.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: d) {
            if let arr = obj as? [[String: Any]] {
                return arr.compactMap { item in
                    guard let n = item["name"] as? String, let v = item["value"] as? String else { return nil }
                    return Cookie(name: n, value: v, domain: item["domain"] as? String)
                }
            }
            if let dict = obj as? [String: Any] {
                return dict.compactMap { k, v in
                    guard let s = v as? String else { return nil }
                    return Cookie(name: k, value: s, domain: nil)
                }
            }
        }
        return raw.components(separatedBy: ";").compactMap { pair in
            let p = pair.components(separatedBy: "=")
            guard p.count >= 2 else { return nil }
            let k = p[0].trimmingCharacters(in: .whitespaces)
            let v = p.dropFirst().joined(separator: "=").trimmingCharacters(in: .whitespaces)
            guard !k.isEmpty else { return nil }
            return Cookie(name: k, value: v, domain: nil)
        }
    }

    static func cookieHeader(_ cookies: [Cookie], for url: String) -> String {
        guard !cookies.isEmpty else { return "" }
        let host = URL(string: url)?.host ?? ""
        let usable = cookies.filter { c in
            guard let d = c.domain, !d.isEmpty else { return true }
            let dom = d.hasPrefix(".") ? String(d.dropFirst()) : d
            return host.hasSuffix(dom)
        }
        return usable.map { "\($0.name)=\($0.value)" }.joined(separator: "; ")
    }

    private static func direct(_ r: Req) async throws -> String {
        let encoded = r.url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? r.url
        guard let url = URL(string: r.url) ?? URL(string: encoded) else { throw Failure.badURL }
        var req = URLRequest(url: url)
        req.timeoutInterval = r.timeout
        req.httpMethod = r.method.rawValue
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        if let referer = r.referer, !referer.isEmpty { req.setValue(referer, forHTTPHeaderField: "Referer") }
        for (k, v) in r.headers where !v.isEmpty { req.setValue(v, forHTTPHeaderField: k) }
        if let body = r.body {
            req.httpBody = body.data(using: .utf8)
            if req.value(forHTTPHeaderField: "Content-Type") == nil {
                req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
            }
        }
        do {
            let (data, resp) = try await URLSession.shared.data(for: req)
            if let http = resp as? HTTPURLResponse, http.statusCode >= 400 { throw Failure.status(http.statusCode) }
            guard let text = decode(data, resp: resp, hint: r.charset) else { throw Failure.network("返回内容无法解码") }
            return text
        } catch let e as Failure { throw e }
        catch { throw Failure.network(error.localizedDescription) }
    }

    /// 阻塞式抓取，供 JS 规则里的 java.ajax 使用
    static func sync(_ url: String, referer: String? = nil, headers: [String: String] = [:]) -> String? {
        var result: String?
        let sem = DispatchSemaphore(value: 0)
        Task {
            result = try? await fetch(Req(url: url, headers: headers, referer: referer))
            sem.signal()
        }
        if sem.wait(timeout: .now() + 30) == .timedOut { return nil }
        return result
    }

    /// 阻塞式 POST，供 JS 的 java.post 使用
    static func syncPost(_ url: String, body: String, referer: String? = nil) -> String? {
        var result: String?
        let sem = DispatchSemaphore(value: 0)
        Task {
            result = try? await fetch(Req(url: url, method: .POST, body: body, referer: referer))
            sem.signal()
        }
        if sem.wait(timeout: .now() + 30) == .timedOut { return nil }
        return result
    }

    static func decode(_ data: Data, resp: URLResponse?, hint: String? = nil) -> String? {
        var charset = ""
        if let http = resp as? HTTPURLResponse {
            let ct = http.value(forHTTPHeaderField: "Content-Type") ?? ""
            if let r = ct.range(of: "charset=", options: .caseInsensitive) {
                let tail = ct[r.upperBound...]
                charset = tail.components(separatedBy: CharacterSet(charactersIn: "; ,")).first ?? ""
            }
        }
        if charset.isEmpty {
            let head = String(data: data.prefix(3000), encoding: .isoLatin1) ?? ""
            if let r = head.range(of: "charset=", options: .caseInsensitive) {
                let tail = head[r.upperBound...]
                charset = tail.components(separatedBy: CharacterSet(charactersIn: "\"' ;/")).first ?? ""
            }
        }
        if let hint, !hint.isEmpty { charset = hint }
        let cs = charset.lowercased().trimmingCharacters(in: .whitespaces)
        if !cs.isEmpty, cs != "utf-8", cs != "utf8" {
            let cf = CFStringConvertIANACharSetNameToEncoding(cs as CFString)
            if cf != kCFStringEncodingInvalidId {
                let ns = CFStringConvertEncodingToNSStringEncoding(cf)
                if let s = String(data: data, encoding: String.Encoding(rawValue: ns)) { return s }
            }
        }
        if let s = String(data: data, encoding: .utf8) { return s }
        let gb = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String(data: data, encoding: String.Encoding(rawValue: gb))
    }
}
