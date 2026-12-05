import SwiftUI

struct SettingsView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        NavigationStack {
            ZStack {
                PageBackground()
                ScrollView {
                    VStack(spacing: 14) {
                        header

                        NavigationLink { SourcesView() } label: {
                            rowCard(icon: "books.vertical",
                                    title: "书源管理",
                                    detail: "\(store.sources.count) 个书源 · 启用 \(store.enabledSources.count) 个")
                        }
                        .buttonStyle(.plain)

                        NavigationLink { ReplaceRulesView() } label: {
                            rowCard(icon: "wand.and.stars",
                                    title: "替换净化",
                                    detail: "\(store.replaceRules.count) 条规则")
                        }
                        .buttonStyle(.plain)

                        VStack(alignment: .leading, spacing: 0) {
                            ReaderSettingsPanel()
                        }
                        .frame(height: 400)
                        .glassCard(radius: 18)

                        aboutCard
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                }
            }
            .navigationTitle("我的")
            .navigationBarTitleDisplayMode(.large)
        }
    }

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(colors: [Color.white, Color(white: 0.93)], startPoint: .top, endPoint: .bottom))
                Image(systemName: "book")
                    .font(.system(size: 22, weight: .light))
                    .foregroundColor(Color(white: 0.3))
            }
            .frame(width: 52, height: 52)

            VStack(alignment: .leading, spacing: 4) {
                Text("阅读")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundColor(Color(white: 0.12))
                Text("书架 \(store.books.count) 本 · 订阅 \(store.subscriptions.count) 个")
                    .font(.system(size: 12))
                    .foregroundColor(Color(white: 0.55))
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .glassCard(radius: 18)
    }

    private func rowCard(icon: String, title: String, detail: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .regular))
                .foregroundColor(Color(white: 0.3))
                .frame(width: 32, height: 32)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color(white: 0.96)))
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(Color(white: 0.15))
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundColor(Color(white: 0.58))
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 11))
                .foregroundColor(Color(white: 0.7))
        }
        .padding(12)
        .glassCard(radius: 16)
    }

    private var aboutCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("关于")
                .font(.system(size: 13, weight: .semibold))
                .foregroundColor(Color(white: 0.25))
            Text("版本 1.0 · 兼容阅读3.0（legado）书源 JSON 的常用规则子集：选择器（class./tag./id./#）、@text/@href、JSONPath（$.）、正则替换（##）。正文支持替换净化，订阅支持 RSS / Atom。")
                .font(.system(size: 11))
                .foregroundColor(Color(white: 0.55))
                .lineSpacing(3)
            Text("书源需自行导入，App 不内置任何书源。")
                .font(.system(size: 11))
                .foregroundColor(Color(white: 0.55))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .glassCard(radius: 16)
    }
}
