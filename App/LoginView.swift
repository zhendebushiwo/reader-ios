import SwiftUI
import WebKit

/// 书源登录页：内置网页，登录完抓 Cookie 存进书源 loginInfo
struct LoginSheet: View {
    @Environment(\.dismiss) private var dismiss
    let source: BookSource
    let onDone: ([Net.Cookie]) -> Void

    @State private var webView: WKWebView?
    @State private var host = ""

    var body: some View {
        NavigationStack {
            ZStack {
                Color.white.ignoresSafeArea()
                if let url = URL(string: LoginSheet.loginURL(source)) {
                    LoginWebView(url: url, webView: $webView)
                        .ignoresSafeArea(edges: .bottom)
                } else {
                    EmptyHint(icon: "link.badge.plus", title: "登录地址无效", detail: "该书源没有可用的登录地址")
                }
            }
            .navigationTitle("登录 · \(source.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { collect() }
                        .fontWeight(.semibold)
                }
            }
        }
    }

    private func collect() {
        guard let wv = webView else { dismiss(); return }
        let srcHost = URL(string: LoginSheet.loginURL(source))?.host ?? ""
        wv.configuration.websiteDataStore.httpCookieStore.getAllCookies { list in
            let mapped = list
                .filter { c in
                    guard !srcHost.isEmpty else { return true }
                    let d = c.domain.hasPrefix(".") ? String(c.domain.dropFirst()) : c.domain
                    return srcHost.hasSuffix(d) || d.hasSuffix(srcHost)
                }
                .map { Net.Cookie(name: $0.name, value: $0.value, domain: $0.domain) }
            DispatchQueue.main.async {
                onDone(mapped)
                dismiss()
            }
        }
    }
}

extension LoginSheet {
    /// loginUrl 可能是 JS（java.startBrowserAwait("https://…")），从中抽出真实地址
    static func loginURL(_ source: BookSource) -> String {
        let raw = (source.loginUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if raw.hasPrefix("http") { return raw }
        if let r = raw.range(of: "https?://[^\"'\\)\\s]+", options: .regularExpression) {
            return String(raw[r])
        }
        return source.url
    }
}

struct LoginWebView: UIViewRepresentable {
    let url: URL
    @Binding var webView: WKWebView?

    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.defaultWebpagePreferences.allowsContentJavaScript = true
        let wv = WKWebView(frame: .zero, configuration: config)
        wv.allowsBackForwardNavigationGestures = true
        wv.load(URLRequest(url: url))
        DispatchQueue.main.async { webView = wv }
        return wv
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
