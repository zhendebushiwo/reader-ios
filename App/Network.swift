import Foundation
import CoreFoundation

enum Net {
    static let ua = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"

    static func headers(_ raw: String?) -> [String: String] {
        guard let raw, let d = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: d) as? [String: String] else { return [:] }
        return obj
    }

    static func decode(_ data: Data) -> String? {
        if let s = String(data: data, encoding: .utf8) { return s }
        let enc = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let s = String(data: data, encoding: String.Encoding(rawValue: enc)) { return s }
        return String(data: data, encoding: .utf16)
    }

    static func fetch(_ urlString: String, headers: [String: String] = [:], timeout: TimeInterval = 20,
                      completion: @escaping (String?) -> Void) {
        guard let url = URL(string: urlString) else { completion(nil); return }
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data = data else {
                DispatchQueue.main.async { completion(nil) }
                return
            }
            let s = decode(data)
            DispatchQueue.main.async { completion(s) }
        }.resume()
    }

    static func fetchJSON(_ urlString: String, headers: [String: String] = [:],
                          completion: @escaping (Any?) -> Void) {
        fetch(urlString, headers: headers) { text in
            guard let t = text, let d = t.data(using: .utf8) else { completion(nil); return }
            completion(try? JSONSerialization.jsonObject(with: d))
        }
    }
}
