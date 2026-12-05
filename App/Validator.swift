import Foundation

/// 五阶段书源校验：结构 → 必填字段 → 搜索 → 目录 → 正文
enum Validator {

    enum Verdict: String {
        case ready        // 可用
        case limited      // 能搜不能读 / 规则部分失效
        case unreachable  // 网络或站点不可达
        case invalid      // 规则结构有问题

        var label: String {
            switch self {
            case .ready: return "可用"
            case .limited: return "受限"
            case .unreachable: return "网络受限"
            case .invalid: return "不可用"
            }
        }

        var rank: Int {
            switch self {
            case .ready: return 0
            case .limited: return 1
            case .unreachable: return 2
            case .invalid: return 3
            }
        }
    }

    struct Report {
        var verdict: Verdict
        var stage: String
        var detail: String

        var text: String { "\(verdict.label) · \(detail)" }
    }

    static func check(_ src: BookSource, key: String = "我的") async -> Report {
        // ① 结构：地址与搜索入口
        let base = Engine.baseURL(src)
        guard base.hasPrefix("http") else {
            return Report(verdict: .invalid, stage: "结构", detail: "书源地址无效")
        }
        // ② 必填字段
        var missing: [String] = []
        if (src.searchUrl ?? "").isEmpty { missing.append("搜索地址") }
        let rs = src.ruleSearch
        if (rs.bookList ?? "").isEmpty { missing.append("搜索结果规则") }
        if (rs.name ?? "").isEmpty { missing.append("书名规则") }
        if (src.ruleToc.chapterList ?? "").isEmpty { missing.append("目录规则") }
        if (src.ruleContent.content ?? "").isEmpty { missing.append("正文规则") }
        if !missing.isEmpty {
            return Report(verdict: .invalid, stage: "字段", detail: "缺少：" + missing.joined(separator: "、"))
        }

        // ③ 搜索试跑
        let started = Date()
        let books: [Book]
        do {
            books = try await Engine.searchAsync(src, key: key, page: 1)
        } catch {
            let msg = error.localizedDescription
            if msg.contains("站点返回") || msg.contains("代理") || msg.contains("超时") || msg.contains("无法") {
                return Report(verdict: .unreachable, stage: "搜索", detail: msg)
            }
            return Report(verdict: .unreachable, stage: "搜索", detail: msg)
        }
        guard let first = books.first else {
            return Report(verdict: .limited, stage: "搜索", detail: "0 条结果，规则可能已失效")
        }
        guard !first.bookUrl.isEmpty else {
            return Report(verdict: .limited, stage: "搜索", detail: "命中书籍但没有详情链接")
        }

        // ④ 目录试跑
        var chapters: [Chapter] = []
        do {
            chapters = try await Engine.chaptersAsync(src, book: first)
        } catch {
            return Report(verdict: .limited, stage: "目录", detail: "目录打不开：\(error.localizedDescription)")
        }
        guard chapters.count >= 3 else {
            return Report(verdict: .limited, stage: "目录", detail: "只解析到 \(chapters.count) 章")
        }

        // ⑤ 正文试跑
        let probe = chapters.count > 1 ? chapters[1] : chapters[0]
        var length = 0, sample = ""
        do {
            let body = try await Engine.contentAsync(src, chapter: probe, book: first)
            length = body.count
            sample = String(body.prefix(40)).replacingOccurrences(of: "\n", with: " ")
        } catch {
            return Report(verdict: .limited, stage: "正文", detail: "正文解析失败：\(error.localizedDescription)")
        }
        guard length >= 100 else {
            return Report(verdict: .limited, stage: "正文", detail: "正文只有 \(length) 字")
        }

        let ms = Int(Date().timeIntervalSince(started) * 1000)
        return Report(verdict: .ready, stage: "完成",
                      detail: "\(books.count)条 · \(chapters.count)章 · \(length)字 · \(ms)ms · \(sample)")
    }

    /// 批量校验，边跑边回调
    static func checkAll(_ sources: [BookSource],
                         onResult: @escaping (UUID, Report) -> Void,
                         completion: @escaping () -> Void) {
        Task {
            for src in sources {
                let report = await check(src)
                await MainActor.run { onResult(src.id, report) }
            }
            await MainActor.run { completion() }
        }
    }
}
