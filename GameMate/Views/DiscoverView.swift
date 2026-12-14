import SwiftUI
import UIKit
import Foundation

/// 探索：把 6 个来源收口成「全部 / 游戏 / AI / 榜单 / GitHub / 热搜」。
/// 卡片直接复用对话里的结构化卡片。
///
/// 这一页的滚动契约（别回退）：
/// - 只有一层原生 `ScrollView` + 一层 `LazyVStack`，不再嵌套第二层惰性容器；
/// - 卡片上不挂任何 `DragGesture` / `highPriorityGesture` / `simultaneousGesture`，
///   纵向拖动永远由 ScrollView 独占（历史上的「卡住不能上下滑动」就出在卡片级滑动手势上）；
/// - 不再有「收藏 / 已收藏 / 少看这类 / 减少这类」入口，也不再按负向关键词隐藏内容。
enum DiscoverSource: String, CaseIterable, Identifiable {
    case all = "全部"
    case games = "游戏"
    case ai = "AI"
    case rankings = "榜单"
    case github = "GitHub"
    case hot = "热搜"

    var id: String { rawValue }
}

struct DiscoverView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @State private var router = AppRouter.shared

    @State private var source: DiscoverSource = DiscoverView.initialSource
    @SceneStorage("gm.discover.query") private var query = ""
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var games = NewsFeedViewModel(kind: .games)
    @State private var aiNews = NewsFeedViewModel(kind: .aiTech)
    @State private var appFree = AppRankViewModel(chart: .free)
    @State private var appGrossing = AppRankViewModel(chart: .grossing)
    @State private var steam = SteamViewModel()
    @State private var github = GitHubViewModel()
    @State private var hotWeibo = HotListViewModel(source: .weibo)
    @State private var hotZhihu = HotListViewModel(source: .zhihu)

    /// 榜单页内部的三个子来源
    private enum RankTab: String, CaseIterable, Identifiable {
        case grossing = "App 畅销"
        case free = "App 免费"
        case steam = "Steam"
        var id: String { rawValue }
    }

    private enum HotTab: String, CaseIterable, Identifiable {
        case weibo = "微博"
        case zhihu = "知乎"
        var id: String { rawValue }
    }

    @State private var rankTab: RankTab = .grossing
    @State private var hotTab: HotTab = .weibo
    @State private var sheet: SheetTarget?

    /// 下拉刷新状态：单飞 + 进度反馈 + 失败提示
    @State private var isRefreshing = false
    @State private var refreshNote: String?
    @State private var experience = ExperienceStore.shared

    private enum SheetTarget: Identifiable {
        case reading(ReadingLink)
        case app(AppRankItem)
        case settings
        case proactive

        var id: String {
            switch self {
            case .reading(let link): return "read-" + link.id
            case .app(let item): return "app-" + item.id
            case .settings: return "settings"
            case .proactive: return "proactive"
            }
        }
    }

    private static let sourceKey = "gm.discover.source2"

    // 允许 `-startSource xxx` 直接打开某个页，方便截图与调试；旧来源名也认
    private static var initialSource: DiscoverSource {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-startSource"),
           arguments.index(after: index) < arguments.endIndex {
            switch arguments[arguments.index(after: index)] {
            case "games": return .games
            case "news", "ai": return .ai
            case "grossing", "steam", "rankings", "free": return .rankings
            case "github": return .github
            case "weibo", "zhihu", "hot": return .hot
            // 老版本还留过「已收藏」分段：旧参数与旧偏好值一律落到「全部」，不再有收藏页
            case "saved", "favorites", "all": return .all
            default: return .all
            }
        }
        if let raw = UserDefaults.standard.string(forKey: sourceKey),
           let saved = DiscoverSource(rawValue: raw) {
            return saved
        }
        return .all
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                AliveRefreshScrollView(action: { await refreshPage() }) {
                    LazyVStack(alignment: .leading, spacing: Space.m) {
                        // 吸顶头部已经移出 ScrollView，这里留一个回顶锚点
                        Color.clear
                            .frame(height: 0)
                            .id("tabTop")

                        if ScreenshotMode.discoverRefreshDemo {
                            // 截图态只有一个指示器：没有真实的 42pt 头部，这里用同一套克制文案。
                            RefreshStatusRow(label: ChineseTypography.finish("正在刷新推荐…"))
                                .transition(.opacity)
                        }

                        if let refreshNote {
                            refreshNoteRow(refreshNote)
                        }

                        content
                    }
                    .padding(.horizontal, Space.l)
                    .padding(.top, Space.s)
                    .padding(.bottom, Space.l)
                    .frame(maxWidth: 760)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .dismissKeyboardOnTap()
                .background(AppBackground())
                .toolbar(.hidden, for: .navigationBar)
                .safeAreaInset(edge: .top, spacing: 0) {
                    topChrome
                }
                .onChange(of: router.tabReselect) { _, _ in
                    guard router.tab == .discover else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo("tabTop", anchor: .top)
                    }
                }
                .task {
                    // 截图流程用本地演示资讯，避免网络波动让截图空屏
                    if ScreenshotMode.seedDiscoverDemo {
                        games.items = Self.demoGames
                        return
                    }
                    await loadCurrent(force: false)
                }
                .onChange(of: query) { _, _ in proxy.scrollTo("tabTop", anchor: .top) }
                .onChange(of: router.tab) { _, tab in
                    if tab != .discover { hideKeyboard() }
                }
                .onChange(of: source) { _, newSource in
                    refreshNote = nil
                    proxy.scrollTo("tabTop", anchor: .top)
                    UserDefaults.standard.set(newSource.rawValue, forKey: Self.sourceKey)
                    Task { await loadCurrent(force: false) }
                }
                .onChange(of: rankTab) { _, _ in
                    Task { await loadCurrent(force: false) }
                }
                .onChange(of: hotTab) { _, _ in
                    Task { await loadCurrent(force: false) }
                }
                .onChange(of: settings.appStoreRegion) { _, _ in
                    Task { await loadCurrent(force: true) }
                }
                .onChange(of: settings.steamRegion) { _, _ in
                    if source == .rankings && rankTab == .steam { Task { await loadCurrent(force: true) } }
                }
                .environment(\.openURL, OpenURLAction { url in
                    guard url.isReadableWebLink else { return .systemAction }
                    sheet = .reading(ReadingLink(url))
                    return .handled
                })
                .sheet(item: $sheet) { target in
                    switch target {
                    case .reading(let link):
                        SafariView(url: link.url)
                            .ignoresSafeArea()
                    case .app(let item):
                        AppDetailView(item: item, region: settings.appStoreRegion)
                    case .settings:
                        SettingsView()
                    case .proactive:
                        ProactiveCenterView()
                    }
                }
            }
        }
    }

    private var topChrome: some View {
        VStack(spacing: 2) {
            HStack(spacing: Space.s) {
                DiscoverSearchField(query: $query, scope: source.rawValue)
                MoreMenuButton(
                    onProactive: { sheet = .proactive },
                    onSettings: { sheet = .settings }
                )
            }
            ChipBar(items: DiscoverSource.allCases, title: { $0.rawValue }, selection: $source)
        }
        .padding(.horizontal, Space.m)
        .padding(.vertical, 4)
        .frame(maxWidth: 760)
        .whaleGlass(radius: 24)
        .padding(.horizontal, Space.s)
    }

    private var filter: DiscoverFilter { DiscoverFilter(query) }

    private var noMatches: some View {
        ContentUnavailableView {
            Label("没有匹配的内容", systemImage: "magnifyingglass")
        } description: {
            Text("试试其他关键词，或切换来源")
        } actions: {
            Button("清除搜索") { query = "" }
                .frame(minHeight: 44)
        }
    }

    // MARK: - 内容

    /// 每个分段都直接铺进外层 LazyVStack：卡片是惰性容器的直接子视图，
    /// 滚动高度只由一层容器测量，不会再出现「内容明明在、却滑不动」。
    @ViewBuilder
    private var content: some View {
        switch source {
        case .all:
            mixedFeed
        case .games:
            newsSection(games, kind: "games", emptyHint: "游戏资讯暂时没有内容")
        case .ai:
            newsSection(aiNews, kind: "llm", emptyHint: "AI 资讯暂时没有内容")
        case .rankings:
            rankingsSection
        case .github:
            githubSection
        case .hot:
            hotSection
        }
    }

    /// 全部：一屏混合流，先资讯、再 GitHub、再榜单、再热搜
    @ViewBuilder
    private var mixedFeed: some View {
        if !filter.isEmpty {
            mixedSearch
        } else {
            recommendations
        }
    }

    private var mixedLoading: Bool {
        games.isLoading || aiNews.isLoading || github.isLoading || appGrossing.isLoading || hotWeibo.isLoading
    }

    @ViewBuilder
    private var mixedSearch: some View {
        let gameHits = filter.news(games.items)
        let aiHits = filter.news(aiNews.items)
        let repos = filter.repos(github.repos)
        let apps = filter.apps(appGrossing.items)
        let topics = filter.topics(hotWeibo.topics)
        if mixedLoading {
            ProgressView("正在更新来源…")
        } else if let error = currentErrorMessage {
            ErrorCard(message: error) { Task { await refreshPage() } }
        }
        if !mixedLoading && currentErrorMessage == nil && gameHits.isEmpty && aiHits.isEmpty &&
            repos.isEmpty && apps.isEmpty && topics.isEmpty {
            noMatches
        }
        ForEach(gameHits) { item in
            NewsRowCardView(card: newsCard(item, kind: "games"))
        }
        ForEach(aiHits) { item in
            NewsRowCardView(card: newsCard(item, kind: "llm"))
        }
        if !repos.isEmpty { GitHubCardView(card: githubDailyCard(repos)) }
        if !apps.isEmpty { RankingCardView(card: appRankCard(appGrossing, items: apps, kind: "appGrossing")) }
        if !topics.isEmpty { RankingCardView(card: hotCard(hotWeibo, topics: topics, kind: "weibo")) }
    }

    @ViewBuilder
    private var recommendations: some View {
        if games.items.isEmpty && aiNews.items.isEmpty && github.repos.isEmpty &&
            appGrossing.items.isEmpty && hotWeibo.topics.isEmpty {
            if mixedLoading {
                LoadingView()
            } else {
                ErrorCard(message: currentErrorMessage ?? "暂时没有推荐内容") {
                    Task { await refreshPage() }
                }
            }
        } else {
            reorderBar
        }

        if let first = games.items.first {
            newsCardView(first, kind: "games")
            ForEach(Array(games.items.dropFirst().prefix(6)), id: \.id) { item in
                NewsRowCardView(card: newsCard(item, kind: "games"))
            }
        }

        if let firstAI = aiNews.items.first {
            SectionHeaderRow(title: "AI 科技", note: aiNews.lastUpdated.map { Format.relative($0) })
            newsCardView(firstAI, kind: "llm")
        }

        if !github.repos.isEmpty {
            SectionHeaderRow(
                title: "GitHub 每日涨星 Top 10",
                note: github.repos.first?.todayStars.map { "今日 +\($0) ★" }
            )
            GitHubCardView(card: githubCard(Array(github.repos.prefix(5))))
        }

        if !appGrossing.items.isEmpty {
            SectionHeaderRow(title: "App Store 畅销", note: "\(appGrossing.items.count) 条")
            RankingCardView(card: appRankCard(appGrossing, items: Array(appGrossing.items.prefix(6)), kind: "appGrossing"))
        }

        if !hotWeibo.topics.isEmpty {
            SectionHeaderRow(title: "微博热搜", note: hotWeibo.lastUpdated.map { Format.relative($0) })
            RankingCardView(card: hotCard(hotWeibo, topics: Array(hotWeibo.topics.prefix(6)), kind: "weibo"))
        }
    }

    private var reorderBar: some View {
        HStack(spacing: Space.s) {
            CardActionButton(title: "按兴趣重排", icon: "sparkles") {
                ConversationRouter.open(.pageEntry(
                    prompt: "按我的兴趣把这批资讯重排，挑 3 条最值得看的，并说明为什么。",
                    autoSend: true,
                    context: AskContext(tab: "探索", pageDetail: "资讯")
                ))
            }
            if experience.replacementRefused() {
                Text("今天先到这，明天再给你换。")
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
            } else {
                CardActionButton(title: "换一批", icon: "arrow.clockwise") {
                    switch experience.registerReplacement() {
                    case .allowed:
                        Task { await loadCurrent(force: true) }
                    case .refused:
                        GMHaptic.rigid()
                    }
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func newsSection(_ vm: NewsFeedViewModel, kind: String, emptyHint: String) -> some View {
        let matches = filter.news(vm.items)
        if vm.isLoading && vm.items.isEmpty {
            LoadingView().card()
        } else if let error = vm.errorMessage, vm.items.isEmpty {
            ErrorCard(message: error) {
                Task { await loadCurrent(force: true) }
            }
        } else if vm.items.isEmpty {
            EmptyStateView(
                icon: "newspaper",
                title: emptyHint,
                message: "下拉可以重新加载"
            )
            .card()
        } else {
            if let error = vm.errorMessage {
                offlineNote(error)
            }
            if matches.isEmpty { noMatches }
            if let first = matches.first {
                newsCardView(first, kind: kind)
            }
            ForEach(Array(matches.dropFirst().prefix(filter.isEmpty ? 10 : matches.count)), id: \.id) { item in
                NewsRowCardView(card: newsCard(item, kind: kind))
            }
        }
    }

    @ViewBuilder
    private var rankingsSection: some View {
        SegmentedBar(items: RankTab.allCases, title: { $0.rawValue }, selection: $rankTab)

        switch rankTab {
        case .grossing:
            rankingBody(appGrossing, kind: "appGrossing")
        case .free:
            rankingBody(appFree, kind: "appFree")
        case .steam:
            steamBody
        }
    }

    @ViewBuilder
    private func rankingBody(_ vm: AppRankViewModel, kind: String) -> some View {
        if vm.isLoading && vm.items.isEmpty {
            LoadingView().card()
        } else if let error = vm.errorMessage, vm.items.isEmpty {
            ErrorCard(message: error) {
                Task { await loadCurrent(force: true) }
            }
        } else if vm.items.isEmpty {
            EmptyStateView(icon: "app.badge", title: "暂时没有榜单数据")
                .card()
        } else {
            if let error = vm.errorMessage { offlineNote(error) }
            let matches = filter.apps(vm.items)
            if matches.isEmpty { noMatches }
            else { RankingCardView(card: appRankCard(vm, items: matches, kind: kind)) }
        }
    }

    @ViewBuilder
    private var steamBody: some View {
        ChipBar(items: SteamCategory.allCases, title: { $0.rawValue }, selection: Binding(
            get: { steam.selected },
            set: { category in
                steam.selected = category
                Task { await steam.load(region: settings.steamRegion, force: false) }
            }
        ))

        if steam.isLoading && steam.items.isEmpty {
            LoadingView().card()
        } else if let error = steam.errorMessage, steam.items.isEmpty {
            ErrorCard(message: error) {
                Task { await loadCurrent(force: true) }
            }
        } else if steam.items.isEmpty {
            EmptyStateView(icon: "gamecontroller", title: "这个分类暂时没有数据")
                .card()
        } else {
            if let error = steam.errorMessage { offlineNote(error) }
            let matches = filter.steam(steam.items)
            if matches.isEmpty { noMatches }
            else { RankingCardView(card: steamCard(items: matches)) }
        }
    }

    @ViewBuilder
    private var githubSection: some View {
        // 固定「每日涨星 Top 10」：不再给今日/本周切换，避免和用户需求打架
        HStack(spacing: Space.s) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.gmIcon(12, weight: .semibold))
                .foregroundStyle(Theme.accentText)
            Text("每日涨星 Top 10")
                .font(.gmSection)
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 0)
            // 标题跟着榜单口径走：走近似榜时不再写「since=daily · 按今日新增 ★」
            Text(
                github.isFallback
                    ? "近 30 天新建高星 · 近似"
                    : "since=daily · 按今日新增 ★"
            )
            .font(.gmMeta)
            .foregroundStyle(Theme.tertiaryText)
            .lineLimit(1)
        }

        if github.isLoading && github.repos.isEmpty {
            LoadingView().card()
        } else if let error = github.errorMessage, github.repos.isEmpty {
            ErrorCard(message: error) {
                Task { await github.load(force: true) }
            }
        } else if github.repos.isEmpty {
            EmptyStateView(
                icon: "chevron.left.forwardslash.chevron.right",
                title: "暂时没有热门仓库"
            )
            .card()
        } else {
            if let note = github.note, !note.isEmpty {
                offlineNote(note)
            }
            let matches = filter.repos(github.repos)
            if matches.isEmpty { noMatches }
            else { GitHubCardView(card: githubDailyCard(matches)) }
        }
    }

    @ViewBuilder
    private var hotSection: some View {
        let vm = hotTab == .weibo ? hotWeibo : hotZhihu
        let kind = hotTab == .weibo ? "weibo" : "zhihu"

        SegmentedBar(items: HotTab.allCases, title: { $0.rawValue }, selection: $hotTab)

        if vm.isLoading && vm.topics.isEmpty {
            LoadingView().card()
        } else if let error = vm.errorMessage, vm.topics.isEmpty {
            ErrorCard(message: error) {
                Task { await loadCurrent(force: true) }
            }
        } else if vm.topics.isEmpty {
            EmptyStateView(icon: "flame", title: "暂时没有热搜").card()
        } else {
            if let error = vm.errorMessage { offlineNote(error) }
            let matches = filter.topics(vm.topics)
            if matches.isEmpty { noMatches }
            else { RankingCardView(card: hotCard(vm, topics: Array(matches.prefix(10)), kind: kind)) }
        }
    }

    // MARK: - 下拉刷新

    /// 下拉刷新：0.5 秒内出现进度、同一时间只跑一个；失败保留旧内容。
    private func refreshPage() async {
        guard !isRefreshing else { return }
        isRefreshing = true
        refreshNote = nil
        let started = Date()

        await loadCurrent(force: true)

        let elapsed = Date().timeIntervalSince(started)
        if elapsed < 0.5 {
            try? await Task.sleep(nanoseconds: UInt64((0.5 - elapsed) * 1_000_000_000))
        }

        isRefreshing = false
        if let error = currentErrorMessage {
            refreshNote = error.isEmpty
                ? "这次没刷新成功，先看的是上次内容"
                : "这次没刷新成功，先看的是上次内容 · \(error)"
            Haptics.attention()
        } else {
            Haptics.selection()
        }
    }

    private var currentErrorMessage: String? {
        switch source {
        case .all:
            return games.errorMessage
                ?? aiNews.errorMessage
                ?? github.errorMessage
                ?? appGrossing.errorMessage
                ?? hotWeibo.errorMessage
        case .games:
            return games.errorMessage
        case .ai:
            return aiNews.errorMessage
        case .rankings:
            switch rankTab {
            case .grossing: return appGrossing.errorMessage
            case .free: return appFree.errorMessage
            case .steam: return steam.errorMessage
            }
        case .github:
            return github.errorMessage
        case .hot:
            return hotTab == .weibo ? hotWeibo.errorMessage : hotZhihu.errorMessage
        }
    }

    private func refreshNoteRow(_ note: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "wifi.slash")
                .padding(.top, 2)
            Text(note)
                .lineLimit(2)
        }
        .font(.gmMeta)
        .foregroundStyle(Theme.tertiaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// 截图流程的本地资讯：不依赖网络，保证 8 张图稳定可重复。
    private static let demoGames: [NewsItem] = [
        NewsItem(
            title: "《空洞骑士：丝之歌》新实机预告",
            summary: "Team Cherry 公布 8 分钟实机，展示新区域与 Boss 战。",
            link: nil,
            source: "GameSpot",
            publishedAt: Date().addingTimeInterval(-3600),
            imageURL: nil
        ),
        NewsItem(
            title: "任天堂 Switch 2 续航与底座细节曝光",
            summary: "供应链消息称新底座支持更高输出，旧卡带继续兼容。",
            link: nil,
            source: "IGN",
            publishedAt: Date().addingTimeInterval(-7200),
            imageURL: nil
        ),
        NewsItem(
            title: "独立游戏《Braid》周年纪念版上线",
            summary: "加入开发者评论轨与全新关卡编排。",
            link: nil,
            source: "机核",
            publishedAt: Date().addingTimeInterval(-10800),
            imageURL: nil
        )
    ]

    // MARK: - 把 ViewModel 的数据转成结构化卡片

    @ViewBuilder
    private func newsCardView(_ item: NewsItem, kind: String) -> some View {
        NewsCardView(card: newsCard(item, kind: kind))
    }

    private func newsCard(_ item: NewsItem, kind: String) -> NewsCard {
        NewsCard(
            title: item.title,
            source: item.source,
            summary: item.summary.isEmpty ? nil : String(item.summary.prefix(160)),
            imageURL: item.imageURL,
            link: item.link,
            publishedAt: item.publishedAt,
            kind: kind
        )
    }

    private func githubCard(_ repos: [TrendingRepo]) -> GitHubCard {
        GitHubCard(
            title: "GitHub 每日涨星 Top 10",
            rows: repos.prefix(8).map { row(for: $0) },
            footnote: github.isFallback ? "近 30 天新建高星 · 近似" : "since=daily · 今日新增 ★"
        )
    }

    /// GitHub 页签：固定 10 条，按今日新增星数降序
    private func githubDailyCard(_ repos: [TrendingRepo]) -> GitHubCard {
        GitHubCard(
            title: "GitHub 每日涨星 Top 10",
            rows: repos.prefix(GitHubService.dailyTopLimit).map { row(for: $0) },
            footnote: github.isFallback ? "近 30 天新建高星 · 近似" : "since=daily · 今日新增 ★"
        )
    }

    private func row(for repo: TrendingRepo) -> GitHubCardRow {
        GitHubCardRow(
            fullName: repo.fullName,
            language: repo.language,
            stars: repo.stars,
            todayStars: repo.todayStars,
            summary: repo.description.isEmpty ? nil : repo.description,
            link: repo.url ?? URL(string: "https://github.com/\(repo.fullName)")
        )
    }

    private func appRankCard(_ vm: AppRankViewModel, items: [AppRankItem], kind: String) -> RankingCard {
        RankingCard(
            title: vm.chart.rawValue,
            kind: kind,
            rows: items.map { item in
                RankingCardRow(
                    rank: item.rank,
                    name: item.name,
                    subtitle: item.developer,
                    note: nil,
                    artworkURL: item.artworkURL,
                    link: item.link
                )
            },
            footnote: regionName
        )
    }

    private func steamCard(items: [SteamItem]) -> RankingCard {
        RankingCard(
            title: "Steam \(steam.selected.rawValue)",
            kind: "steam",
            rows: items.map { item in
                RankingCardRow(
                    rank: item.rank,
                    name: item.name,
                    subtitle: item.discount.map { "-\($0)%" },
                    note: Format.price(item.finalPrice, currency: item.currency),
                    artworkURL: item.imageURL,
                    link: URL(string: "https://store.steampowered.com/app/\(item.id)")
                )
            },
            footnote: settings.steamRegion
        )
    }

    private func hotCard(_ vm: HotListViewModel, topics: [HotTopic], kind: String) -> RankingCard {
        RankingCard(
            title: vm.source.rawValue,
            kind: kind,
            rows: topics.map { topic in
                RankingCardRow(
                    rank: topic.rank,
                    name: topic.title,
                    subtitle: topic.detail.isEmpty ? nil : topic.detail,
                    note: topic.badge,
                    artworkURL: nil,
                    link: topic.link
                )
            }
        )
    }

    private var regionName: String {
        RegionOption.appStore.first(where: { $0.code == settings.appStoreRegion })?.name ?? settings.appStoreRegion
    }

    private func offlineNote(_ message: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "wifi.slash")
            Text("离线内容 · \(message)")
        }
        .font(.gmMeta)
        .foregroundStyle(Theme.tertiaryText)
        .lineLimit(1)
    }

    // MARK: - 数据

    private func loadCurrent(force: Bool) async {
        switch source {
        case .all:
            await loadAll(force: force)
        case .games:
            await games.load(keywords: settings.aiKeywords, force: force)
        case .ai:
            await aiNews.load(keywords: settings.aiKeywords, force: force)
        case .rankings:
            switch rankTab {
            case .grossing:
                await appGrossing.load(region: settings.appStoreRegion, force: force)
            case .free:
                await appFree.load(region: settings.appStoreRegion, force: force)
            case .steam:
                await steam.load(region: settings.steamRegion, force: force)
            }
        case .github:
            await github.load(force: force)
        case .hot:
            switch hotTab {
            case .weibo:
                await hotWeibo.load(force: force)
            case .zhihu:
                await hotZhihu.load(force: force)
            }
        }
    }

    /// 「全部」要同时拉几条源，用子任务并行，别一条条等
    private func loadAll(force: Bool) async {
        let tasks: [Task<Void, Never>] = [
            Task { await games.load(keywords: settings.aiKeywords, force: force) },
            Task { await aiNews.load(keywords: settings.aiKeywords, force: force) },
            Task { await github.load(force: force) },
            Task { await appGrossing.load(region: settings.appStoreRegion, force: force) },
            Task { await hotWeibo.load(force: force) }
        ]
        for task in tasks {
            await task.value
        }
    }
}

/// 区块小标题：探索页里给混合流分段
struct SectionHeaderRow: View {
    let title: String
    var note: String? = nil

    var body: some View {
        HStack(spacing: Space.s) {
            Text(title)
                .font(.gmSection)
                .foregroundStyle(Theme.textPrimary)
            Spacer(minLength: 0)
            if let note {
                Text(note)
                    .font(.gmMeta)
                    .foregroundStyle(Theme.tertiaryText)
                    .lineLimit(1)
            }
        }
        .padding(.top, Space.s)
    }
}
