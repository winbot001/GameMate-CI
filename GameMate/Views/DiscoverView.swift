import SwiftUI
import UIKit
import Foundation

/// 探索：雾光版。顶栏「探索」+ 简报入口与未读红点；四分段：
/// 全部 / 游戏·AI / 榜单·热搜 / GitHub。
enum DiscoverSource: String, CaseIterable, Identifiable {
    case all = "全部"
    case gamesAI = "游戏·AI"
    case rankingsHot = "榜单·热搜"
    case github = "GitHub"

    var id: String { rawValue }
}

enum DiscoverRankHotSource: String, CaseIterable, Identifiable {
    case appGrossing = "App 畅销"
    case appFree = "App 免费"
    case steam = "Steam"
    case weibo = "微博"
    case zhihu = "知乎"

    var id: String { rawValue }

    var isHot: Bool { self == .weibo || self == .zhihu }
}

private struct DiscoverArticle: Identifiable {
    let item: NewsItem
    let sourceTag: String
    let category: String

    var id: String { item.id }
}

private enum ExploreSheet: Identifiable {
    case reading(ReadingLink)
    case app(AppRankItem)
    case briefing
    case article(DiscoverArticle)

    var id: String {
        switch self {
        case .reading(let link): return "read-\(link.id)"
        case .app(let item): return "app-\(item.id)"
        case .briefing: return "briefing"
        case .article(let article): return "article-\(article.id)"
        }
    }
}

/// 文章详情 sheet 之后要执行的下一步（等 sheet 完全收起再打开）。
private enum ExploreSheetFollowUp {
    case reading(ReadingLink)
    case summarize(DiscoverArticle)
}

struct DiscoverView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(DiaryStore.self) private var diary
    @State private var router = AppRouter.shared
    @State private var inbox = BriefingInboxStore.shared
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var source: DiscoverSource = DiscoverView.initialSource
    @State private var rankHotSource: DiscoverRankHotSource = .appGrossing
    @State private var games = NewsFeedViewModel(kind: .games)
    @State private var aiNews = NewsFeedViewModel(kind: .aiTech)
    @State private var appFree = AppRankViewModel(chart: .free)
    @State private var appGrossing = AppRankViewModel(chart: .grossing)
    @State private var steam = SteamViewModel()
    @State private var github = GitHubViewModel()
    @State private var hotWeibo = HotListViewModel(source: .weibo)
    @State private var hotZhihu = HotListViewModel(source: .zhihu)
    @State private var sheet: ExploreSheet?
    @State private var pendingSheetFollowUp: ExploreSheetFollowUp?
    @State private var isRefreshing = false
    @State private var refreshNote: String?
    @State private var experience = ExperienceStore.shared
    @State private var lastAskedRepo: String?
    @State private var lastAskedAt = Date.distantPast

    private static let sourceKey = "gm.discover.source3"

    private static var initialSource: DiscoverSource {
        let arguments = ProcessInfo.processInfo.arguments
        if let index = arguments.firstIndex(of: "-startSource"),
           arguments.index(after: index) < arguments.endIndex {
            switch arguments[arguments.index(after: index)] {
            case "games", "ai", "news": return .gamesAI
            case "grossing", "steam", "rankings", "free", "weibo", "zhihu", "hot": return .rankingsHot
            case "github": return .github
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
                    LazyVStack(alignment: .leading, spacing: 14) {
                        Color.clear.frame(height: 0).id("tabTop")

                        if ScreenshotMode.discoverRefreshDemo {
                            RefreshStatusRow(label: ChineseTypography.finish("正在刷新推荐…"))
                        }
                        if let refreshNote {
                            refreshNoteRow(refreshNote)
                        }
                        header
                        sourceTabs
                        content
                    }
                    .padding(.horizontal, MistMetric.hPadding)
                    .padding(.top, 6)
                    .padding(.bottom, 18)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
                .scrollIndicators(.hidden)
                .scrollDismissesKeyboard(.interactively)
                .dismissKeyboardOnTap()
                .background(MistBackdrop(style: .soft))
                .toolbar(.hidden, for: .navigationBar)
                .onChange(of: router.tabReselect) { _, _ in
                    guard router.tab == .discover else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) {
                        proxy.scrollTo("tabTop", anchor: .top)
                    }
                }
                .task {
                    if ScreenshotMode.seedDiscoverDemo {
                        seedDemo()
                        return
                    }
                    await loadCurrent(force: false)
                }
                .onChange(of: router.tab) { _, tab in
                    if tab != .discover { hideKeyboard() }
                }
                .onChange(of: source) { _, newSource in
                    refreshNote = nil
                    proxy.scrollTo("tabTop", anchor: .top)
                    UserDefaults.standard.set(newSource.rawValue, forKey: Self.sourceKey)
                    Task { await loadCurrent(force: false) }
                }
                .onChange(of: rankHotSource) { _, _ in
                    refreshNote = nil
                    Task { await loadCurrent(force: false) }
                }
                .onChange(of: settings.appStoreRegion) { _, _ in
                    Task { await loadCurrent(force: true) }
                }
                .onChange(of: settings.steamRegion) { _, _ in
                    if source == .rankingsHot && rankHotSource == .steam { Task { await loadCurrent(force: true) } }
                }
                .environment(\.openURL, OpenURLAction { url in
                    guard url.isReadableWebLink else { return .systemAction }
                    sheet = .reading(ReadingLink(url))
                    return .handled
                })
                .sheet(item: $sheet, onDismiss: { runPendingSheetFollowUp() }) { target in
                    switch target {
                    case .reading(let link):
                        SafariView(url: link.url).ignoresSafeArea()
                    case .app(let item):
                        AppDetailView(item: item, region: settings.appStoreRegion)
                    case .briefing:
                        BriefingInboxView()
                    case .article(let article):
                        MistArticleSheet(
                            article: article,
                            onSummarize: {
                                pendingSheetFollowUp = .summarize(article)
                                sheet = nil
                            },
                            onOpenSource: {
                                if let link = article.item.link {
                                    pendingSheetFollowUp = .reading(ReadingLink(link))
                                }
                                sheet = nil
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - 顶栏

    private var header: some View {
        let p = Mist.palette(scheme)
        let unread = inbox.unreadCount
        return HStack(alignment: .center, spacing: 10) {
            Text("探索")
                .font(MistType.pageTitle)
                .foregroundStyle(p.textPrimary)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            Button {
                sheet = .briefing
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "doc.text")
                        .font(.system(size: 14, weight: .semibold))
                    Text("简报")
                        .font(MistType.compactControl.weight(.semibold))
                }
                .foregroundStyle(p.accent)
                .padding(.horizontal, 13)
                .frame(minHeight: 44)
                .background {
                    Capsule().fill(p.panel)
                }
                .overlay {
                    Capsule().strokeBorder(p.rim, lineWidth: 0.75)
                }
                .overlay(alignment: .topTrailing) {
                    if unread > 0 {
                        Circle()
                            .fill(p.unread)
                            .frame(width: 10, height: 10)
                            .overlay(Circle().stroke(p.panelOpaque, lineWidth: 1.5))
                            .offset(x: 1, y: -1)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(unread > 0 ? "简报收件箱，有 \(unread) 条未读" : "简报收件箱")
        }
    }

    private var sourceTabs: some View {
        let p = Mist.palette(scheme)
        return HStack(spacing: 4) {
            ForEach(DiscoverSource.allCases) { item in
                let selected = source == item
                Button {
                    HapticFeedback.selection()
                    source = item
                } label: {
                    Text(item.rawValue)
                        .font(MistType.sans(14, weight: selected ? .semibold : .medium, relativeTo: .subheadline))
                        .foregroundStyle(selected ? p.selectedText : p.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background {
                            if selected {
                                Capsule(style: .continuous).fill(p.selectedPill)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(item.rawValue)
                .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(4)
        .mistGlass(Capsule(style: .continuous))
    }

    // MARK: - 内容

    @ViewBuilder
    private var content: some View {
        switch source {
        case .all:
            allFeed
        case .gamesAI:
            gamesAIFeed
        case .rankingsHot:
            rankingsHotFeed
        case .github:
            githubFeed
        }
    }

    @ViewBuilder
    private var allFeed: some View {
        let gameHits = games.items
        let aiHits = aiNews.items
        let repos = github.repos
        let apps = appGrossing.items
        let topics = hotWeibo.topics
        let empty = gameHits.isEmpty && aiHits.isEmpty && repos.isEmpty && apps.isEmpty && topics.isEmpty

        if mixedLoading && empty {
            ProgressView("正在更新来源…").frame(maxWidth: .infinity).padding(.vertical, 24)
        } else if let error = currentErrorMessage, empty {
            ErrorCard(message: error) { Task { await refreshPage() } }
        } else if empty {
            EmptyStateView(icon: "sparkles", title: "暂时没有推荐内容", message: "下拉刷新，或换个分段看看").card()
        } else {
            changeBatchBar
            if let first = gameHits.first {
                MistNewsCard(item: first, sourceTag: "游戏", category: "游戏设计", scheme: scheme) {
                    openArticle(first, sourceTag: "游戏", category: "游戏设计")
                }
            }
            ForEach(Array(gameHits.dropFirst().prefix(4))) { item in
                MistNewsCard(item: item, sourceTag: "游戏", category: "游戏设计", scheme: scheme) {
                    openArticle(item, sourceTag: "游戏", category: "游戏设计")
                }
            }
            if let firstAI = aiHits.first {
                MistSectionLabel(title: "AI 科技", note: aiNews.lastUpdated.map { Format.relative($0) })
                MistNewsCard(item: firstAI, sourceTag: "AI", category: "模型观察", scheme: scheme) {
                    openArticle(firstAI, sourceTag: "AI", category: "模型观察")
                }
                ForEach(Array(aiHits.dropFirst().prefix(4))) { item in
                    MistNewsCard(item: item, sourceTag: "AI", category: "模型观察", scheme: scheme) {
                        openArticle(item, sourceTag: "AI", category: "模型观察")
                    }
                }
            }
            if !repos.isEmpty {
                MistSectionLabel(title: "GitHub 每日涨星 Top 10", note: "今日新增 ★")
                MistGitHubCard(repos: Array(repos.prefix(5)), fallback: github.isFallback, onOpen: openRepo, onSource: { openURL($0) })
            }
            if !apps.isEmpty {
                MistRankingCard(
                    title: "App Store 畅销",
                    rows: apps.prefix(6).map { MistRankRow(rank: $0.rank, name: $0.name, subtitle: $0.developer, note: nil, link: $0.link) },
                    footnote: regionName
                )
            }
            if !topics.isEmpty {
                MistRankingCard(
                    title: "微博热搜",
                    rows: topics.prefix(6).map { MistRankRow(rank: $0.rank, name: $0.title, subtitle: $0.detail, note: $0.badge, link: $0.link) },
                    footnote: nil
                )
            }
        }
    }

    private var mixedLoading: Bool {
        games.isLoading || aiNews.isLoading || github.isLoading || appGrossing.isLoading || hotWeibo.isLoading
    }

    private var changeBatchBar: some View {
        let p = Mist.palette(scheme)
        return HStack(spacing: 8) {
            Text("今日推荐")
                .font(MistType.sectionTitle)
                .foregroundStyle(p.textPrimary)
            Spacer(minLength: 0)
            if experience.replacementRefused() {
                Text("今天先到这，明天再换").font(MistType.meta).foregroundStyle(p.textSecondary)
            } else {
                Button {
                    switch experience.registerReplacement() {
                    case .allowed:
                        Task { await loadCurrent(force: true) }
                    case .refused:
                        GMHaptic.rigid()
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "arrow.clockwise").font(.system(size: 12, weight: .semibold))
                        Text("换一批").font(MistType.compactControl.weight(.semibold))
                    }
                    .foregroundStyle(p.accent)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("换一批")
            }
        }
    }

    @ViewBuilder
    private var gamesAIFeed: some View {
        let gameHits = games.items
        let aiHits = aiNews.items
        let loading = games.isLoading || aiNews.isLoading
        if loading && gameHits.isEmpty && aiHits.isEmpty {
            ProgressView("正在更新游戏与 AI 资讯…").frame(maxWidth: .infinity).padding(.vertical, 24)
        } else if let error = currentErrorMessage, gameHits.isEmpty, aiHits.isEmpty {
            ErrorCard(message: error) { Task { await refreshPage() } }
        } else if gameHits.isEmpty && aiHits.isEmpty {
            EmptyStateView(icon: "newspaper", title: "暂时没有游戏与 AI 资讯", message: "下拉可以重新加载").card()
        } else {
            if let error = currentErrorMessage { offlineNote(error) }
            ForEach(gameHits) { item in
                MistNewsCard(item: item, sourceTag: "游戏", category: "游戏设计", scheme: scheme) {
                    openArticle(item, sourceTag: "游戏", category: "游戏设计")
                }
            }
            ForEach(aiHits) { item in
                MistNewsCard(item: item, sourceTag: "AI", category: "模型观察", scheme: scheme) {
                    openArticle(item, sourceTag: "AI", category: "模型观察")
                }
            }
        }
    }

    @ViewBuilder
    private var rankingsHotFeed: some View {
        let p = Mist.palette(scheme)
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(DiscoverRankHotSource.allCases) { item in
                    let selected = rankHotSource == item
                    Button {
                        HapticFeedback.selection()
                        rankHotSource = item
                    } label: {
                        Text(item.rawValue)
                            .font(MistType.compactControl.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? p.selectedText : p.textSecondary)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 38)
                            .background {
                                Capsule().fill(selected ? p.selectedPill : p.panel.opacity(0.75))
                            }
                            .overlay {
                                Capsule().strokeBorder(p.rim.opacity(0.6), lineWidth: 0.75)
                            }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(item.rawValue)
                    .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
                }
            }
        }

        switch rankHotSource {
        case .appGrossing, .appFree:
            let vm = rankHotSource == .appGrossing ? appGrossing : appFree
            if vm.isLoading && vm.items.isEmpty {
                LoadingView().card()
            } else if let error = vm.errorMessage, vm.items.isEmpty {
                ErrorCard(message: error) { Task { await refreshPage() } }
            } else if vm.items.isEmpty {
                EmptyStateView(icon: "app.badge", title: "暂时没有榜单数据").card()
            } else {
                if let error = vm.errorMessage { offlineNote(error) }
                MistRankingCard(
                    title: rankHotSource.rawValue,
                    rows: vm.items.map { MistRankRow(rank: $0.rank, name: $0.name, subtitle: $0.developer, note: nil, link: $0.link) },
                    footnote: regionName
                )
            }
        case .steam:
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
                ErrorCard(message: error) { Task { await refreshPage() } }
            } else if steam.items.isEmpty {
                EmptyStateView(icon: "gamecontroller", title: "这个分类暂时没有数据").card()
            } else {
                if let error = steam.errorMessage { offlineNote(error) }
                MistRankingCard(
                    title: "Steam \(steam.selected.rawValue)",
                    rows: steam.items.map { item in
                        MistRankRow(
                            rank: item.rank,
                            name: item.name,
                            subtitle: item.discount.map { "-\($0)%" },
                            note: Format.price(item.finalPrice, currency: item.currency),
                            link: URL(string: "https://store.steampowered.com/app/\(item.id)")
                        )
                    },
                    footnote: settings.steamRegion
                )
            }
        case .weibo, .zhihu:
            let vm = rankHotSource == .weibo ? hotWeibo : hotZhihu
            if vm.isLoading && vm.topics.isEmpty {
                LoadingView().card()
            } else if let error = vm.errorMessage, vm.topics.isEmpty {
                ErrorCard(message: error) { Task { await refreshPage() } }
            } else if vm.topics.isEmpty {
                EmptyStateView(icon: "flame", title: "暂时没有热搜").card()
            } else {
                if let error = vm.errorMessage { offlineNote(error) }
                MistRankingCard(
                    title: rankHotSource.rawValue,
                    rows: vm.topics.map { MistRankRow(rank: $0.rank, name: $0.title, subtitle: $0.detail, note: $0.badge, link: $0.link) },
                    footnote: nil
                )
            }
        }
    }

    @ViewBuilder
    private var githubFeed: some View {
        let p = Mist.palette(scheme)
        HStack(spacing: 8) {
            Image(systemName: "chart.line.uptrend.xyaxis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(p.accent)
            Text("每日涨星 Top 10")
                .font(MistType.sectionTitle)
                .foregroundStyle(p.textPrimary)
            Spacer(minLength: 0)
            Text(github.isFallback ? "近 30 天新建高星 · 近似" : "按今日新增 ★")
                .font(MistType.meta)
                .foregroundStyle(p.textSecondary)
                .lineLimit(1)
        }
        if github.isLoading && github.repos.isEmpty {
            LoadingView().card()
        } else if let error = github.errorMessage, github.repos.isEmpty {
            ErrorCard(message: error) { Task { await github.load(force: true) } }
        } else if github.repos.isEmpty {
            EmptyStateView(icon: "chevron.left.forwardslash.chevron.right", title: "暂时没有热门仓库").card()
        } else {
            if let note = github.note, !note.isEmpty { offlineNote(note) }
            MistGitHubCard(
                repos: Array(github.repos.prefix(GitHubService.dailyTopLimit)),
                fallback: github.isFallback,
                onOpen: openRepo,
                onSource: { openURL($0) }
            )
        }
    }

    // MARK: - 动作

    private func openArticle(_ item: NewsItem, sourceTag: String, category: String) {
        sheet = .article(DiscoverArticle(item: item, sourceTag: sourceTag, category: category))
    }

    private func runPendingSheetFollowUp() {
        guard let followUp = pendingSheetFollowUp else { return }
        pendingSheetFollowUp = nil
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 260_000_000)
            switch followUp {
            case .reading(let link):
                sheet = .reading(link)
            case .summarize(let article):
                summary(article.item.title, source: article.item.source, link: article.item.link, kind: article.sourceTag)
            }
        }
    }

    private func openURL(_ url: URL) {
        sheet = .reading(ReadingLink(url))
    }

    private func summary(_ title: String, source: String, link: URL?, kind: String) {
        var ctx = AskContext(tab: "探索", pageDetail: kind, itemTitle: title, itemSubtitle: source, itemURL: link)
        ctx.itemTitle = title
        ConversationRouter.open(.pageEntry(
            prompt: "总结：\(title)\n用三句话总结这条内容的重点，最后给一句对我的影响。",
            autoSend: true,
            context: ctx
        ))
    }

    private func openRepo(_ repo: TrendingRepo) {
        let now = Date()
        // 防重复自动发送：同仓库 5 秒内、或鲸页已打开时不重复触发
        if router.askPresented { return }
        if lastAskedRepo == repo.fullName, now.timeIntervalSince(lastAskedAt) < 5 { return }
        lastAskedRepo = repo.fullName
        lastAskedAt = now
        HapticFeedback.selection()
        let question = GitHubAskQuestion.question(
            fullName: repo.fullName,
            language: repo.language,
            stars: repo.stars,
            todayStars: repo.todayStars,
            summary: repo.description.isEmpty ? nil : repo.description,
            link: repo.url ?? URL(string: "https://github.com/\(repo.fullName)")
        )
        let context = GitHubAskQuestion.context(
            fullName: repo.fullName,
            language: repo.language,
            stars: repo.stars,
            link: repo.url
        )
        ConversationRouter.open(.pageEntry(prompt: question, autoSend: true, context: context))
    }

    // MARK: - 刷新 / 数据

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
            return games.errorMessage ?? aiNews.errorMessage ?? github.errorMessage ?? appGrossing.errorMessage ?? hotWeibo.errorMessage
        case .gamesAI:
            return games.errorMessage ?? aiNews.errorMessage
        case .rankingsHot:
            switch rankHotSource {
            case .appGrossing: return appGrossing.errorMessage
            case .appFree: return appFree.errorMessage
            case .steam: return steam.errorMessage
            case .weibo: return hotWeibo.errorMessage
            case .zhihu: return hotZhihu.errorMessage
            }
        case .github:
            return github.errorMessage
        }
    }

    private func refreshNoteRow(_ note: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "wifi.slash").padding(.top, 2)
            Text(note).lineLimit(2)
        }
        .font(MistType.meta)
        .foregroundStyle(Mist.palette(scheme).textSecondary)
    }

    private var regionName: String {
        RegionOption.appStore.first(where: { $0.code == settings.appStoreRegion })?.name ?? settings.appStoreRegion
    }

    private func offlineNote(_ message: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: "wifi.slash")
            Text("离线内容 · \(message)")
        }
        .font(MistType.meta)
        .foregroundStyle(Mist.palette(scheme).textSecondary)
        .lineLimit(1)
    }

    private func loadCurrent(force: Bool) async {
        switch source {
        case .all:
            let tasks: [Task<Void, Never>] = [
                Task { await games.load(keywords: settings.aiKeywords, force: force) },
                Task { await aiNews.load(keywords: settings.aiKeywords, force: force) },
                Task { await github.load(force: force) },
                Task { await appGrossing.load(region: settings.appStoreRegion, force: force) },
                Task { await hotWeibo.load(force: force) }
            ]
            for task in tasks { await task.value }
        case .gamesAI:
            async let g: Void = games.load(keywords: settings.aiKeywords, force: force)
            async let a: Void = aiNews.load(keywords: settings.aiKeywords, force: force)
            _ = await (g, a)
        case .rankingsHot:
            switch rankHotSource {
            case .appGrossing: await appGrossing.load(region: settings.appStoreRegion, force: force)
            case .appFree: await appFree.load(region: settings.appStoreRegion, force: force)
            case .steam: await steam.load(region: settings.steamRegion, force: force)
            case .weibo: await hotWeibo.load(force: force)
            case .zhihu: await hotZhihu.load(force: force)
            }
        case .github:
            await github.load(force: force)
        }
    }

    // MARK: - 截图演示数据

    private func seedDemo() {
        games.items = [
            NewsItem(title: "《空洞骑士：丝之歌》新实机预告", summary: "Team Cherry 公布 8 分钟实机，展示新区域与 Boss 战。", link: URL(string: "https://store.steampowered.com/"), source: "GameSpot", publishedAt: Date().addingTimeInterval(-3600), imageURL: nil),
            NewsItem(title: "任天堂 Switch 2 续航与底座细节曝光", summary: "供应链消息称新底座支持更高输出，旧卡带继续兼容。", link: URL(string: "https://www.nintendo.com/"), source: "IGN", publishedAt: Date().addingTimeInterval(-7200), imageURL: nil),
            NewsItem(title: "独立游戏《Braid》周年纪念版上线", summary: "加入开发者评论轨与全新关卡编排。", link: nil, source: "机核", publishedAt: Date().addingTimeInterval(-10800), imageURL: nil)
        ]
        aiNews.items = [
            NewsItem(title: "小模型如何在手机上读懂长文档", summary: "先按标题切分文本，再筛选和问题最相关的段落，回到原文核对答案。", link: URL(string: "https://developer.apple.com/machine-learning/"), source: "Apple ML", publishedAt: Date().addingTimeInterval(-5400), imageURL: nil),
            NewsItem(title: "端侧 Agent 的下一步：离线工具调用", summary: "把检索、提醒和整理留在本机完成，复杂任务交给云端。", link: nil, source: "模型观察", publishedAt: Date().addingTimeInterval(-9000), imageURL: nil)
        ]
        github.repos = [
            TrendingRepo(owner: "sqlite", name: "sqlite", description: "嵌入式数据库，可在本机保存和检索日程。", language: "C", stars: "78k", todayStars: "+835", url: URL(string: "https://github.com/sqlite/sqlite")),
            TrendingRepo(owner: "swiftlang", name: "swift", description: "编程语言，适合开发原生 iOS 应用。", language: "Swift", stars: "68k", todayStars: "+412", url: URL(string: "https://github.com/swiftlang/swift")),
            TrendingRepo(owner: "pytorch", name: "pytorch", description: "机器学习框架，可训练与运行神经网络。", language: "Python", stars: "85k", todayStars: "+305", url: URL(string: "https://github.com/pytorch/pytorch"))
        ]
        appGrossing.items = [
            AppRankItem(id: "app-1", rank: 1, name: "效率工具", developer: "示例工作室", artworkURL: nil, link: URL(string: "https://apps.apple.com/")),
            AppRankItem(id: "app-2", rank: 2, name: "日历与日程", developer: "示例工作室", artworkURL: nil, link: URL(string: "https://apps.apple.com/"))
        ]
        appFree.items = appGrossing.items
        hotWeibo.topics = [
            HotTopic(id: "wb-1", rank: 1, title: "冬季城市徒步路线", detail: "滨江步道与公园环线适合短途散步。", badge: "热", link: URL(string: "https://s.weibo.com/top/summary")),
            HotTopic(id: "wb-2", rank: 2, title: "年度独立游戏盘点", detail: "小体量作品的设计亮点。", badge: nil, link: nil)
        ]
        hotZhihu.topics = [
            HotTopic(id: "zh-1", rank: 1, title: "如何把零散笔记变成知识库？", detail: "统一主题标签，保留原文链接，按项目回顾。", badge: nil, link: URL(string: "https://www.zhihu.com/hot"))
        ]
        steam.sections[steam.selected] = [
            SteamItem(id: 1, rank: 1, name: "星露谷物语", imageURL: nil, finalPrice: 3800, originalPrice: 4800, discount: 20, currency: "CNY")
        ]
    }
}

// MARK: - 雾光卡片

private struct MistSectionLabel: View {
    let title: String
    var note: String?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 8) {
            Text(title)
                .font(MistType.sectionTitle)
                .foregroundStyle(Mist.palette(scheme).textPrimary)
            Spacer(minLength: 0)
            if let note {
                Text(note)
                    .font(MistType.meta)
                    .foregroundStyle(Mist.palette(scheme).textSecondary)
                    .lineLimit(1)
            }
        }
        .padding(.top, 2)
    }
}

private struct MistCardAction: View {
    let title: String
    let icon: String
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(title).font(MistType.compactControl.weight(.semibold))
            }
            .foregroundStyle(Mist.palette(scheme).accent)
            .frame(minHeight: 44)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// 探索卡片：只留「分类 · 来源 / 标题 / 一行摘要」；四联操作收进点开后的详情 sheet。
private struct MistNewsCard: View {
    let item: NewsItem
    let sourceTag: String
    var category: String
    let scheme: ColorScheme
    let onOpen: () -> Void

    var body: some View {
        let p = Mist.palette(scheme)
        Button(action: onOpen) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 6) {
                    Image(systemName: sourceTag == "AI" ? "sparkles" : "gamecontroller")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.accent)
                    Text(category)
                        .font(MistType.sans(12.5, weight: .semibold, relativeTo: .caption1))
                        .foregroundStyle(p.accent)
                    Spacer(minLength: 8)
                    Text(item.source)
                        .font(MistType.sans(12.5, weight: .regular, relativeTo: .caption1))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                }
                Text(item.title)
                    .font(MistType.sans(16.5, weight: .bold, relativeTo: .headline))
                    .foregroundStyle(p.textPrimary)
                    .multilineTextAlignment(.leading)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if !item.summary.isEmpty {
                    Text(item.summary)
                        .font(MistType.sans(13, weight: .regular, relativeTo: .footnote))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .mistPanel(cornerRadius: MistMetric.cardRadius)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// 探索 · 资讯/GitHub 详情 sheet：分类 · 来源、标题、正文，底部两个操作（总结 / 打开来源）。
private struct MistArticleSheet: View {
    let article: DiscoverArticle
    let onSummarize: () -> Void
    let onOpenSource: () -> Void

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Mist.palette(scheme)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 6) {
                    Image(systemName: article.sourceTag == "AI" ? "sparkles" : "gamecontroller")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.accent)
                    Text(article.category)
                        .font(MistType.sans(12.5, weight: .semibold, relativeTo: .caption1))
                        .foregroundStyle(p.accent)
                    Text("·")
                        .foregroundStyle(p.textSecondary)
                    Text(article.item.source)
                        .font(MistType.sans(12.5, weight: .regular, relativeTo: .caption1))
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                }

                Text(article.item.title)
                    .font(MistType.sans(19, weight: .bold, relativeTo: .title3))
                    .foregroundStyle(p.textPrimary)
                    .fixedSize(horizontal: false, vertical: true)

                if !article.item.summary.isEmpty {
                    Text(article.item.summary)
                        .font(MistType.body)
                        .foregroundStyle(p.textPrimary.opacity(0.92))
                        .lineSpacing(6)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.top, 22)
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            HStack(spacing: 8) {
                articleAction("总结", icon: "doc.text", primary: true, action: onSummarize)
                articleAction("打开来源", icon: "chevron.right", primary: false, action: onOpenSource)
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 12)
            .background(.ultraThinMaterial)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(GlassSoft.rSheet)
    }

    private func articleAction(
        _ title: String,
        icon: String,
        primary: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let p = Mist.palette(scheme)
        return Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                Text(title)
                    .font(MistType.sans(12, weight: .semibold, relativeTo: .caption1))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(primary ? p.onAccent : p.accent)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(primary ? p.accent : p.panel)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(primary ? Color.clear : p.rim, lineWidth: 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

private struct MistRankRow: Identifiable {
    let rank: Int
    let name: String
    let subtitle: String?
    let note: String?
    let link: URL?
    var id: String { "\(rank)-\(name)" }
}

private struct MistRankingCard: View {
    let title: String
    let rows: [MistRankRow]
    var footnote: String?
    @Environment(\.colorScheme) private var scheme
    @Environment(\.openURL) private var openURL

    var body: some View {
        let p = Mist.palette(scheme)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Text(title).font(MistType.cardTitle).foregroundStyle(p.textPrimary)
                Spacer(minLength: 0)
                if let footnote {
                    Text(footnote).font(MistType.meta).foregroundStyle(p.textSecondary).lineLimit(1)
                }
            }
            .padding(.bottom, 4)
            ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                HStack(alignment: .top, spacing: 10) {
                    Text("\(row.rank)")
                        .font(MistType.sans(13, weight: .bold, relativeTo: .footnote))
                        .foregroundStyle(p.accent)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(p.accent.opacity(0.12)))
                    Button {
                        if let link = row.link { openURL(link) }
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name)
                                .font(MistType.body.weight(.semibold))
                                .foregroundStyle(p.textPrimary)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                            if let sub = row.subtitle, !sub.isEmpty {
                                Text(sub)
                                    .font(MistType.meta)
                                    .foregroundStyle(p.textSecondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if let note = row.note, !note.isEmpty {
                        Text(note).font(MistType.meta).foregroundStyle(p.textSecondary)
                    }
                }
                .padding(.vertical, 7)
                if index < rows.count - 1 {
                    Rectangle().fill(p.line).frame(height: 1)
                }
            }
        }
        .padding(15)
        .mistPanel(cornerRadius: MistMetric.cardRadius)
    }
}

private struct MistGitHubCard: View {
    let repos: [TrendingRepo]
    let fallback: Bool
    let onOpen: (TrendingRepo) -> Void
    let onSource: (URL) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Mist.palette(scheme)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(repos.enumerated()), id: \.element.id) { index, repo in
                HStack(alignment: .top, spacing: 10) {
                    Button {
                        onOpen(repo)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(index + 1)")
                                .font(MistType.sans(13, weight: .bold, relativeTo: .footnote))
                                .foregroundStyle(p.accent)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(p.accent.opacity(0.12)))
                            VStack(alignment: .leading, spacing: 3) {
                                Text(repo.fullName)
                                    .font(MistType.body.weight(.semibold))
                                    .foregroundStyle(p.textPrimary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                if !repo.description.isEmpty {
                                    Text(repo.description)
                                        .font(MistType.meta)
                                        .foregroundStyle(p.textSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                HStack(spacing: 6) {
                                    if let lang = repo.language, !lang.isEmpty {
                                        Text(lang).font(MistType.microBadge).foregroundStyle(p.textSecondary)
                                            .padding(.horizontal, 6).padding(.vertical, 2)
                                            .background(Capsule().fill(p.textSecondary.opacity(0.10)))
                                    }
                                    if let today = repo.todayStars, !today.isEmpty {
                                        Text("今日 \(today.hasPrefix("+") ? today : "+\(today)") ★")
                                            .font(MistType.sans(12, weight: .semibold, relativeTo: .caption1))
                                            .foregroundStyle(p.accent)
                                    }
                                    Text("★ \(repo.stars)")
                                        .font(MistType.sans(12, weight: .medium, relativeTo: .caption1))
                                        .foregroundStyle(p.textSecondary)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    MistCardAction(title: "源码", icon: "safari") {
                        if let url = repo.url ?? URL(string: "https://github.com/\(repo.fullName)") {
                            onSource(url)
                        }
                    }
                }
                .padding(.vertical, 8)
                if index < repos.count - 1 {
                    Rectangle().fill(p.line).frame(height: 1)
                }
            }
            Text(fallback ? "近 30 天新建高星 · 近似" : "点一行进入鲸，分析仓库用途与用法")
                .font(MistType.meta)
                .foregroundStyle(p.textSecondary)
                .padding(.top, 6)
        }
        .padding(15)
        .mistPanel(cornerRadius: MistMetric.cardRadius)
    }
}

// 触觉别名，避免直接依赖 UIKit 反馈细节
private enum HapticFeedback {
    static func selection() { Haptics.selection() }
}
