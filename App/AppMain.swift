import SwiftUI

@main
struct ReaderApp: App {
    @StateObject private var store = Store.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(store)
                .preferredColorScheme(store.settings.theme == "dark" ? .dark : .light)
        }
    }
}

// MARK: - 玻璃卡片

struct GlassCard: ViewModifier {
    var radius: CGFloat = 20

    func body(content: Content) -> some View {
        content
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(.ultraThinMaterial)
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(
                            LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.12)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .stroke(Color.white.opacity(0.7), lineWidth: 1)
                }
            )
            .shadow(color: Color.black.opacity(0.05), radius: 14, x: 0, y: 8)
    }
}

extension View {
    func glassCard(radius: CGFloat = 20) -> some View { modifier(GlassCard(radius: radius)) }
}

// MARK: - 根视图

struct RootView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        TabView {
            LibraryView()
                .tabItem { Label("书架", systemImage: "books.vertical") }
            ExploreView()
                .tabItem { Label("发现", systemImage: "sparkles") }
            SearchView()
                .tabItem { Label("搜索", systemImage: "magnifyingglass") }
            SubscriptionsView()
                .tabItem { Label("订阅", systemImage: "dot.radiowaves.left.and.right") }
            SettingsView()
                .tabItem { Label("我的", systemImage: "person.crop.circle") }
        }
        .tint(Color(red: 0.13, green: 0.13, blue: 0.14))
        .toolbarBackground(.ultraThinMaterial, for: .tabBar)
    }
}

// MARK: - 通用小件

struct PageBackground: View {
    var body: some View {
        ZStack {
            Color.white
            LinearGradient(colors: [Color(red: 0.96, green: 0.97, blue: 0.99), .white],
                           startPoint: .top, endPoint: .bottom)
                .opacity(0.9)
        }
        .ignoresSafeArea()
    }
}

struct SectionTitle: View {
    let text: String
    var body: some View {
        Text(text)
            .font(.system(size: 13, weight: .semibold))
            .foregroundColor(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 4)
    }
}

struct EmptyHint: View {
    let icon: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 34, weight: .light))
                .foregroundColor(Color(white: 0.78))
            Text(title).font(.system(size: 15, weight: .medium)).foregroundColor(.secondary)
            Text(detail)
                .font(.system(size: 12))
                .foregroundColor(Color(white: 0.66))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 60)
    }
}

func readerFont(_ style: String, _ size: Double) -> Font {
    switch style {
    case "song": return .custom("Songti SC", size: size)
    case "kai": return .custom("Kaiti SC", size: size)
    case "hei": return .custom("PingFang SC", size: size)
    default: return .system(size: size)
    }
}
