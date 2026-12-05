import Foundation

// MARK: - 书源（兼容 legado「阅读3.0」JSON 字段）

struct RuleSearch: Codable, Hashable {
    var bookList: String?
    var name: String?
    var author: String?
    var intro: String?
    var kind: String?
    var lastChapter: String?
    var updateTime: String?
    var coverUrl: String?
    var bookUrl: String?
    var wordCount: String?
}

struct RuleBookInfo: Codable, Hashable {
    var name: String?
    var author: String?
    var intro: String?
    var coverUrl: String?
    var lastChapter: String?
    var tocUrl: String?
    var initRule: String?

    enum CodingKeys: String, CodingKey {
        case name, author, intro, coverUrl, lastChapter, tocUrl
        case initRule = "init"
    }
}

struct RuleToc: Codable, Hashable {
    var chapterList: String?
    var chapterName: String?
    var chapterUrl: String?
    var nextTocUrl: String?
}

struct RuleContent: Codable, Hashable {
    var content: String?
    var nextContentUrl: String?
    var replaceRegex: String?
}

struct BookSource: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var url: String
    var group: String?
    var enabled: Bool
    var type: Int
    var searchUrl: String?
    var exploreUrl: String?
    var header: String?
    var ruleSearch: RuleSearch
    var ruleBookInfo: RuleBookInfo
    var ruleToc: RuleToc
    var ruleContent: RuleContent
    var ruleExplore: RuleSearch
    var replaceRule: String?
    var loginUrl: String?
    var loginUi: String?
    var loginCheckJs: String?
    var loginInfo: String?
    var jsLib: String?
    var charset: String?
    var status: String?
    var statusDetail: String?
    var checkedAt: Date?

    enum CodingKeys: String, CodingKey {
        case id
        case name = "bookSourceName"
        case url = "bookSourceUrl"
        case group = "bookSourceGroup"
        case enabled
        case type = "bookSourceType"
        case searchUrl
        case exploreUrl
        case header
        case ruleSearch
        case ruleBookInfo
        case ruleToc
        case ruleContent
        case ruleExplore
        case replaceRule
        case loginUrl
        case loginUi
        case loginCheckJs
        case loginInfo
        case jsLib
        case charset = "bookSourceCharset"
        case status
        case statusDetail
        case checkedAt
    }

    init(name: String, url: String) {
        self.id = UUID()
        self.name = name
        self.url = url
        self.enabled = true
        self.type = 0
        self.ruleSearch = RuleSearch()
        self.ruleBookInfo = RuleBookInfo()
        self.ruleToc = RuleToc()
        self.ruleContent = RuleContent()
        self.ruleExplore = RuleSearch()
        self.replaceRule = nil
        self.loginUrl = nil
        self.loginUi = nil
        self.loginCheckJs = nil
        self.loginInfo = nil
        self.jsLib = nil
        self.charset = nil
        self.status = nil
        self.statusDetail = nil
        self.checkedAt = nil
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(UUID.self, forKey: .id)) ?? UUID()
        name = (try? c.decode(String.self, forKey: .name)) ?? "未命名书源"
        url = (try? c.decode(String.self, forKey: .url)) ?? ""
        group = try? c.decode(String.self, forKey: .group)
        enabled = (try? c.decode(Bool.self, forKey: .enabled)) ?? true
        type = (try? c.decode(Int.self, forKey: .type)) ?? 0
        searchUrl = try? c.decode(String.self, forKey: .searchUrl)
        exploreUrl = try? c.decode(String.self, forKey: .exploreUrl)
        header = try? c.decode(String.self, forKey: .header)
        ruleSearch = (try? c.decode(RuleSearch.self, forKey: .ruleSearch)) ?? RuleSearch()
        ruleBookInfo = (try? c.decode(RuleBookInfo.self, forKey: .ruleBookInfo)) ?? RuleBookInfo()
        ruleToc = (try? c.decode(RuleToc.self, forKey: .ruleToc)) ?? RuleToc()
        ruleContent = (try? c.decode(RuleContent.self, forKey: .ruleContent)) ?? RuleContent()
        ruleExplore = (try? c.decode(RuleSearch.self, forKey: .ruleExplore)) ?? RuleSearch()
        replaceRule = try? c.decode(String.self, forKey: .replaceRule)
        loginUrl = try? c.decode(String.self, forKey: .loginUrl)
        loginUi = try? c.decode(String.self, forKey: .loginUi)
        loginCheckJs = try? c.decode(String.self, forKey: .loginCheckJs)
        loginInfo = try? c.decode(String.self, forKey: .loginInfo)
        jsLib = try? c.decode(String.self, forKey: .jsLib)
        charset = try? c.decode(String.self, forKey: .charset)
        status = try? c.decode(String.self, forKey: .status)
        statusDetail = try? c.decode(String.self, forKey: .statusDetail)
        checkedAt = try? c.decode(Date.self, forKey: .checkedAt)
    }
}

// MARK: - 书 / 章节

struct Book: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var author: String
    var intro: String?
    var coverUrl: String?
    var bookUrl: String
    var sourceID: UUID
    var sourceName: String
    var lastChapter: String?
    var progress: Double?
    var addedAt: Date = Date()
}

struct Chapter: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var url: String
    var index: Int
}

struct Subscription: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var url: String
    var addedAt: Date = Date()
}

struct FeedItem: Identifiable, Hashable {
    var id = UUID()
    var title: String
    var link: String?
    var summary: String
}

// MARK: - 阅读设置

struct ReaderSettings: Codable {
    var fontSize: Double = 19
    var lineSpacing: Double = 9
    var paragraphSpacing: Double = 12
    var padding: Double = 20
    var fontStyle: String = "system"   // system / song / hei / kai
    var theme: String = "white"        // white / wechat / tomato / dark
}

struct ReplaceRule: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var pattern: String
    var replacement: String
    var isRegex: Bool = true
    var enabled: Bool = true
}

// MARK: - 主题

struct ReaderTheme {
    var background: String
    var text: String
    var secondary: String

    static func named(_ key: String) -> ReaderTheme {
        switch key {
        case "wechat":
            return ReaderTheme(background: "F5F5F2", text: "2C2C2C", secondary: "8A8A85")
        case "tomato":
            return ReaderTheme(background: "F7EFDF", text: "3B3226", secondary: "8C7F6A")
        case "dark":
            return ReaderTheme(background: "141416", text: "CFCFD4", secondary: "7C7C84")
        default:
            return ReaderTheme(background: "FFFFFF", text: "1C1C1E", secondary: "8E8E93")
        }
    }
}
