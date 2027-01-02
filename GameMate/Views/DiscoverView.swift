import SwiftUI
import UIKit
import Foundation

/// 内容源筛选与用户的阅读分类独立，保留原有榜单与工具数据源。
enum DiscoverSource: String, CaseIterable, Identifiable {
    case all = "全部"
    case games = "游戏"
    case ai = "AI 科技"
    case rankingsHot = "榜单·热搜"
    case github = "GitHub"

    var id: String { rawValue }
}

enum DiscoverRankHotSource: String, CaseIterable, Identifiable {
    case appGrossing = "App 畅销"
    case appFree = "App 免费"
    case steam = "Steam"
    case weibo = "微博"

    var id: String { rawValue }

    var isHot: Bool { self == .weibo }
}

struct DiscoverArticle: Identifiable {
    let item: NewsItem
    let sourceTag: String
    let category: String

    var id: String { item.id }

    static func news(games: [NewsItem], ai: [NewsItem]) -> [DiscoverArticle] {
        let gameRows = games.map { DiscoverArticle(item: $0, sourceTag: "游戏", category: "游戏设计") }
        let aiRows = ai.map { DiscoverArticle(item: $0, sourceTag: "AI", category: "模型观察") }
        var seen = Set<String>()
        return (gameRows + aiRows).sorted {
            ($0.item.publishedAt ?? .distantPast) > ($1.item.publishedAt ?? .distantPast)
        }.filter { seen.insert($0.item.link?.absoluteString ?? $0.id).inserted }
    }

    static var offline: [DiscoverArticle] {
        WhaleStory.collection.map { DiscoverArticle(item: $0.news, sourceTag: $0.category, category: $0.category) }
    }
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

enum ReadingShelf: String, CaseIterable, Identifiable {
    case recommended = "推荐"
    case following = "已订阅"
    case saved = "收藏"
    case ranks = "榜单"
    case tools = "开源工具"
    var id: String { rawValue }
}

struct DiscoverView: View {
    @State private var shelf: ReadingShelf = .recommended
    @State private var library = KnowledgeLibrary.shared
    @State private var query = ""
    @State private var showingSearch = false
    @State private var batch = 0
    @State private var savedDocument: KnowledgeDocument?
    @State private var openedReport: BriefingItem?
    @FocusState private var searching: Bool
    @AppStorage("whale.explore.lastRead") private var lastRead = ""

    @Environment(SettingsStore.self) private var settings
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
    @State private var helloGitHub = HelloGitHubViewModel()
    @State private var hotWeibo = HotListViewModel(source: .weibo)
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
            case "games": return .games
            case "ai": return .ai
            case "grossing", "steam", "rankings", "free", "weibo", "hot": return .rankingsHot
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

                        if ScreenshotMode.discoverRefreshDemo {
                            RefreshStatusRow(label: ChineseTypography.finish("正在刷新推荐…"))
                        }
                        if let refreshNote {
                            refreshNoteRow(refreshNote)
                        }
                        header.id("tabTop")
                        if showingSearch { searchField } else { sourceTabs }
                        shelfContent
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
                .sheet(item: $openedReport) { BriefingInboxView(initialItemID: $0.id) }
                .sheet(item: $savedDocument) { doc in
                    NavigationStack { KnowledgeDocumentDetailView(documentID: doc.id, fallback: doc) }
                }
                .task {
                    if source == .github { shelf = .tools }
                    if source == .rankingsHot { shelf = .ranks }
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
                    batch = 0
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
        WhaleHeader(title: "探索") {
            Button {
                showingSearch.toggle()
                if !showingSearch { query = "" }
            } label: {
                Image(systemName: showingSearch ? "xmark" : "magnifyingglass").frame(width: 44, height: 44)
            }.accessibilityLabel(showingSearch ? "退出搜索" : "搜索文章")
            Menu {
                Button("管理订阅", systemImage: "newspaper") { sheet = .briefing }
                Section("内容来源") {
                    ForEach(DiscoverSource.allCases) { option in
                        Button {
                            source = option
                            shelf = option == .github ? .tools : option == .rankingsHot ? .ranks : .recommended
                            showingSearch = false
                            query = ""
                        } label: {
                            if option == source { Label(option.rawValue, systemImage: "checkmark") }
                            else { Text(option.rawValue) }
                        }
                    }
                }
            } label: {
                Image(systemName: "slider.horizontal.3").frame(width: 44, height: 44)
            }.accessibilityLabel("内容来源与订阅")
        }
    }

    private var searchField: some View {
        HStack(spacing: 7) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("搜索文章和主题", text: $query).focused($searching)
                .submitLabel(.search).autocorrectionDisabled()
                .onAppear { searching = true }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }.accessibilityLabel("清除搜索")
            }
        }
        .task {
            guard !ScreenshotMode.seedDiscoverDemo else { return }
            if games.items.isEmpty { await games.load() }
            if aiNews.items.isEmpty { await aiNews.load() }
            if helloGitHub.volume == nil { await helloGitHub.load(force: false) }
        }
        .font(.body).padding(.horizontal, 12).frame(minHeight: 42)
        .background(Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 13))
    }

    private var sourceTabs: some View {
        Picker("探索", selection: $shelf) {
            ForEach(ReadingShelf.allCases) { target in
                Text(target == .tools ? "开源" : target.rawValue).tag(target)
            }
        }
        .pickerStyle(.segmented)
        .onChange(of: shelf) { _, target in
            switch target {
            case .recommended:
                if source == .rankingsHot || source == .github { source = .all }
            case .tools: source = .github
            case .ranks: source = .rankingsHot
            case .following, .saved: refreshNote = nil
            }
            HapticFeedback.selection()
        }
    }

    @ViewBuilder private var shelfContent: some View {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if !term.isEmpty {
            searchResults(term)
        } else {
            switch shelf {
            case .recommended:
                newsFeed
            case .following:
                HStack {
                    Text("订阅简报").font(.title3.bold())
                    Spacer()
                    Button("管理订阅") { sheet = .briefing }
                }
                ForEach(inbox.topics.filter { $0.isEnabled && $0.kind == .keywordDigest }) { topic in
                    HStack {
                        Label(topic.title, systemImage: "checkmark.circle.fill").foregroundStyle(Color.accentColor)
                        Spacer()
                        Text(String(format: "%02d:%02d", topic.hour, topic.minute))
                            .font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
                    }.padding().whaleCard()
                }
                if inbox.items.isEmpty {
                    ContentUnavailableView("暂无简报", systemImage: "newspaper", description: Text("选择感兴趣的主题后，可在简报收件箱立即生成。"))
                }
                ForEach(inbox.items) { item in reportRow(item) }
            case .saved:
                let articles = library.documents.filter { $0.sourceKind == .web || $0.sourceKind == .briefing }
                if articles.isEmpty {
                    ContentUnavailableView("还没有收藏", systemImage: "bookmark", description: Text("打开文章，点书签即可收藏到资料库。"))
                }
                ForEach(articles) { doc in documentRow(doc) }
            case .tools:
                helloGitHubFeed
            case .ranks:
                rankingsHotFeed
            }
        }
    }

    private var liveArticles: [DiscoverArticle] {
        DiscoverArticle.news(games: games.items, ai: aiNews.items)
    }

    private func articleList(_ articles: [DiscoverArticle]) -> some View {
        VStack(spacing: 0) {
            ForEach(articles) { article in
                MistNewsCard(item: article.item, sourceTag: article.sourceTag, resume: lastRead == article.id) {
                    openArticle(article)
                }
                if article.id != articles.last?.id { Divider() }
            }
        }
        .padding(.horizontal, 16)
        .whaleCard()
    }

    private func reportRow(_ item: BriefingItem) -> some View {
        Button { openedReport = item } label: {
            VStack(alignment: .leading, spacing: 8) {
                Text(item.topicTitle).font(.headline)
                Text(item.summaryLine).font(.subheadline).lineLimit(3).foregroundStyle(.secondary)
            }.frame(maxWidth: .infinity, alignment: .leading).padding().whaleCard()
        }.buttonStyle(.plain)
    }

    private func documentRow(_ doc: KnowledgeDocument) -> some View {
        Button { savedDocument = doc } label: {
            Label(doc.title, systemImage: "bookmark.fill")
                .frame(maxWidth: .infinity, alignment: .leading).padding().whaleCard()
        }.multilineTextAlignment(.leading)
    }

    @ViewBuilder private func searchResults(_ term: String) -> some View {
        let articles = (liveArticles + DiscoverArticle.offline).filter {
            let item = $0.item
            return (item.title + item.summary + item.source + $0.sourceTag).localizedCaseInsensitiveContains(term)
        }
        let docs = library.documents.filter { ($0.title + $0.summary).localizedCaseInsensitiveContains(term) }
        let reports = inbox.items.filter { ($0.topicTitle + $0.summaryLine).localizedCaseInsensitiveContains(term) }
        let projects = (helloGitHub.volume?.projects ?? []).filter {
            ($0.displayTitle + $0.category + $0.summary).localizedCaseInsensitiveContains(term)
        }
        if articles.isEmpty && docs.isEmpty && reports.isEmpty && projects.isEmpty {
            ContentUnavailableView.search(text: term)
        }
        if !articles.isEmpty { articleList(articles) }
        ForEach(reports) { item in reportRow(item) }
        ForEach(docs) { doc in documentRow(doc) }
        if !projects.isEmpty {
            MistHelloGitHubCard(projects: projects, showCategory: true, onOpen: openHelloGitHub, onSource: { openURL($0) })
        }
    }

    @ViewBuilder private var newsFeed: some View {
        let rows = DiscoverArticle.news(games: source == .ai ? [] : games.items, ai: source == .games ? [] : aiNews.items)
        let loading = (source != .ai && games.isLoading) || (source != .games && aiNews.isLoading)
        if rows.isEmpty {
            if loading {
                ProgressView("正在更新资讯…").frame(maxWidth: .infinity).padding(.vertical, 24)
            } else {
                if let error = currentErrorMessage, refreshNote == nil {
                    ErrorCard(message: error) { Task { await refreshPage() } }
                }
                if source == .all {
                    Text("离线精选").font(.title3.bold())
                    articleList(DiscoverArticle.offline)
                } else if currentErrorMessage == nil {
                    EmptyStateView(icon: "newspaper", title: "暂无资讯", message: "下拉刷新，或切换来源").card()
                }
            }
        } else {
            if source == .all {
                changeBatchBar
                let start = (batch * 10) % rows.count
                let ordered = Array(rows.dropFirst(start)) + Array(rows.prefix(start))
                articleList(Array(ordered.prefix(10)))
            } else {
                HStack {
                    Text(source.rawValue).font(.title3.bold())
                    Spacer()
                    Button("全部推荐") { source = .all }.frame(minHeight: 44)
                }
                if let error = currentErrorMessage, refreshNote == nil { offlineNote(error) }
                articleList(rows)
            }
        }
    }

    private var changeBatchBar: some View {
        let p = Mist.palette(scheme)
        return HStack(spacing: 8) {
            Text("今日推荐")
                .font(MistType.sectionTitle)
                .foregroundStyle(p.textPrimary)
            Spacer(minLength: 0)
            if liveArticles.count <= 10 {
                Button("刷新") { Task { await refreshPage() } }.frame(minHeight: 44).disabled(isRefreshing)
            } else if experience.replacementRefused() {
                Text("今天先到这，明天再换").font(MistType.meta).foregroundStyle(p.textSecondary)
            } else {
                Button {
                    switch experience.registerReplacement() {
                    case .allowed:
                        batch += 1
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
        case .weibo:
            let vm = hotWeibo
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
    private var helloGitHubFeed: some View {
        let p = Mist.palette(scheme)
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "book.closed")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(p.accent)
            Text(helloGitHub.volume.map { volume in "HelloGitHub 第 \(volume.volume) 期" } ?? "HelloGitHub")
                .font(MistType.sectionTitle)
                .foregroundStyle(p.textPrimary)
            Spacer(minLength: 0)
            Button {
                Task { await helloGitHub.refresh() }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                    Text("刷新")
                        .font(MistType.compactControl.weight(.semibold))
                }
                .foregroundStyle(p.accent)
                .frame(minHeight: 44)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("刷新 HelloGitHub")
        }

        if helloGitHub.isLoading && helloGitHub.volume == nil {
            LoadingView().card()
        } else if let error = helloGitHub.errorMessage, helloGitHub.volume == nil {
            ErrorCard(message: error) { Task { await helloGitHub.refresh() } }
        } else if let volume = helloGitHub.volume {
            if let note = helloGitHub.note, !note.isEmpty { offlineNote(note) }
            Text("每月 28 日更新 · 共 \(volume.projectCount) 个项目 · 按期推荐开源项目")
                .font(MistType.meta)
                .foregroundStyle(p.textSecondary)
                .fixedSize(horizontal: false, vertical: true)

            if !helloGitHub.categories.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        helloCategoryChip(title: "全部", selected: helloGitHub.selectedCategory == nil) {
                            helloGitHub.selectCategory(nil)
                        }
                        ForEach(helloGitHub.categories, id: \.self) { category in
                            helloCategoryChip(title: category, selected: helloGitHub.selectedCategory == category) {
                                helloGitHub.selectCategory(category)
                            }
                        }
                    }
                }
            }

            let shown = helloGitHub.filteredProjects
            if shown.isEmpty {
                EmptyStateView(icon: "book.closed", title: "这个分类暂时没有项目", message: "换个分类或刷新试试").card()
            } else {
                MistHelloGitHubCard(
                    projects: shown,
                    showCategory: helloGitHub.selectedCategory == nil,
                    onOpen: openHelloGitHub,
                    onSource: { openURL($0) }
                )
            }

            HStack(spacing: 8) {
                if volume.volume > 1 {
                    Button {
                        Task { await helloGitHub.openVolume(volume.volume - 1) }
                    } label: {
                        Text("上一期")
                            .font(MistType.compactControl.weight(.semibold))
                            .foregroundStyle(p.accent)
                            .frame(minHeight: 44)
                            .padding(.horizontal, 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("上一期")
                }
                if !helloGitHub.isFollowingLatest {
                    Button {
                        Task { await helloGitHub.returnToLatest() }
                    } label: {
                        Text("回到最新")
                            .font(MistType.compactControl.weight(.semibold))
                            .foregroundStyle(p.accent)
                            .frame(minHeight: 44)
                            .padding(.horizontal, 8)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("回到最新一期")
                }
                Spacer(minLength: 0)
                Button {
                    openURL(HelloGitHubService.pageURL(volume: volume.volume))
                } label: {
                    HStack(spacing: 4) {
                        Text("官网查看")
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    }
                    .font(MistType.compactControl.weight(.semibold))
                    .foregroundStyle(p.accent)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("在官网查看第 \(volume.volume) 期")
            }
        } else {
            EmptyStateView(icon: "book.closed", title: "暂时没有 HelloGitHub 内容", message: "下拉刷新，或稍后再看").card()
        }
    }

    private func helloCategoryChip(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        let p = Mist.palette(scheme)
        return Button {
            HapticFeedback.selection()
            action()
        } label: {
            Text(title)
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
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    // MARK: - 动作

    private func openArticle(_ article: DiscoverArticle) {
        lastRead = article.id
        sheet = .article(article)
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
                summary(article.item.title, source: article.item.source, link: article.item.link, kind: article.sourceTag, article: article.item)
            }
        }
    }

    private func openURL(_ url: URL) {
        sheet = .reading(ReadingLink(url))
    }

    private func summary(_ title: String, source: String, link: URL?, kind: String, article: NewsItem? = nil) {
        var ctx = AskContext(tab: "探索", pageDetail: kind, itemTitle: title, itemSubtitle: source, itemURL: link)
        ctx.itemTitle = title
        ctx.itemImageURL = article?.imageURL
        if let item = article { ctx.itemSubtitle = String(item.summary.prefix(1600)) }
        ConversationRouter.open(.pageEntry(
            prompt: "总结：\(title)\n用三句话总结这条内容的重点，最后给一句对我的影响。",
            autoSend: true,
            context: ctx
        ))
    }

    private func openHelloGitHub(_ project: HelloGitHubProject) {
        let now = Date()
        if router.askPresented { return }
        let key = project.displayTitle
        if lastAskedRepo == key, now.timeIntervalSince(lastAskedAt) < 5 { return }
        lastAskedRepo = key
        lastAskedAt = now
        HapticFeedback.selection()
        let volume = project.volume
        let summary = "HelloGitHub 第 \(volume) 期 · \(project.category)：\(project.summary)"
        let question = GitHubAskQuestion.question(
            fullName: project.displayTitle,
            language: nil,
            stars: "",
            todayStars: nil,
            summary: summary,
            link: project.sourceURL
        )
        let context = GitHubAskQuestion.context(
            fullName: project.displayTitle,
            language: nil,
            stars: "",
            link: project.sourceURL
        )
        ConversationRouter.open(.pageEntry(prompt: question, autoSend: true, context: context))
    }

    // MARK: - 刷新 / 数据

    private func refreshPage() async {
        guard !isRefreshing else { return }
        if shelf == .saved { await library.reload(); return }
        if shelf == .following { inbox.reload(); return }
        isRefreshing = true
        batch = 0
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
            return games.errorMessage ?? aiNews.errorMessage
        case .games: return games.errorMessage
        case .ai: return aiNews.errorMessage
        case .rankingsHot:
            switch rankHotSource {
            case .appGrossing: return appGrossing.errorMessage
            case .appFree: return appFree.errorMessage
            case .steam: return steam.errorMessage
            case .weibo: return hotWeibo.errorMessage
            }
        case .github:
            return helloGitHub.errorMessage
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
        if ScreenshotMode.seedDiscoverDemo { return }
        switch source {
        case .all:
            async let g: Void = games.load(keywords: settings.aiKeywords, force: force)
            async let a: Void = aiNews.load(keywords: settings.aiKeywords, force: force)
            _ = await (g, a)
        case .games:
            await games.load(keywords: settings.aiKeywords, force: force)
        case .ai:
            await aiNews.load(keywords: settings.aiKeywords, force: force)
        case .rankingsHot:
            switch rankHotSource {
            case .appGrossing: await appGrossing.load(region: settings.appStoreRegion, force: force)
            case .appFree: await appFree.load(region: settings.appStoreRegion, force: force)
            case .steam: await steam.load(region: settings.steamRegion, force: force)
            case .weibo: await hotWeibo.load(force: force)
            }
        case .github:
            await helloGitHub.load(force: force)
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
        helloGitHub.volume = HelloGitHubVolume(
            volume: 128,
            title: "《HelloGitHub》第 128 期",
            categories: [
                HelloGitHubCategory(name: "C 项目", projects: [
                    HelloGitHubProject(
                        id: "128-1-da-luce/astroterm",
                        number: 1,
                        name: "astroterm",
                        repoFullName: "da-luce/astroterm",
                        url: URL(string: "https://github.com/da-luce/astroterm"),
                        summary: "终端里的天文馆。用 C 语言编写的终端星图工具，用 ASCII 字符实时显示星空。",
                        category: "C 项目",
                        imageURL: nil,
                        volume: 128
                    )
                ]),
                HelloGitHubCategory(name: "Go 项目", projects: [
                    HelloGitHubProject(
                        id: "128-6-Ciao1019/ArcMD",
                        number: 6,
                        name: "ArcMD",
                        repoFullName: "Ciao1019/ArcMD",
                        url: URL(string: "https://github.com/Ciao1019/ArcMD"),
                        summary: "Arc 风格的 Markdown 编辑器。用纯 Go 开发，支持所见即所得与双向链接。",
                        category: "Go 项目",
                        imageURL: nil,
                        volume: 128
                    )
                ])
            ],
            sourceURL: URL(string: "https://hellogithub.com/periodical/volume/128")
        )
        appGrossing.items = [
            AppRankItem(id: "app-1", rank: 1, name: "效率工具", developer: "示例工作室", artworkURL: nil, link: URL(string: "https://apps.apple.com/")),
            AppRankItem(id: "app-2", rank: 2, name: "日历与日程", developer: "示例工作室", artworkURL: nil, link: URL(string: "https://apps.apple.com/"))
        ]
        appFree.items = appGrossing.items
        hotWeibo.topics = [
            HotTopic(id: "wb-1", rank: 1, title: "冬季城市徒步路线", detail: "滨江步道与公园环线适合短途散步。", badge: "热", link: URL(string: "https://s.weibo.com/top/summary")),
            HotTopic(id: "wb-2", rank: 2, title: "年度独立游戏盘点", detail: "小体量作品的设计亮点。", badge: nil, link: nil)
        ]
        steam.sections[steam.selected] = [
            SteamItem(id: 1, rank: 1, name: "星露谷物语", imageURL: nil, finalPrice: 3800, originalPrice: 4800, discount: 20, currency: "CNY")
        ]
    }
}

// MARK: - 雾光卡片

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

/// 所有新闻共用同一行样式，行内不挂操作，整行进入详情。
private struct MistNewsCard: View {
    let item: NewsItem
    let sourceTag: String
    let resume: Bool
    let onOpen: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(sourceTag).fontWeight(.semibold)
                            .foregroundStyle(sourceTag == "AI" ? Color.indigo : Color.accentColor)
                        Text(item.source).lineLimit(1)
                        if let date = item.publishedAt {
                            Text("· " + Format.relative(date)).lineLimit(1)
                        }
                        if resume { Image(systemName: "book").accessibilityLabel("继续阅读") }
                    }
                    .font(.caption).foregroundStyle(.secondary)
                    Text(item.title).font(.headline).lineLimit(typeSize.isAccessibilitySize ? nil : 2)
                        .fixedSize(horizontal: false, vertical: true)
                    if !item.summary.isEmpty && item.summary != item.title {
                        Text(item.summary).font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if !typeSize.isAccessibilitySize {
                    ArticlePhoto(url: item.imageURL, storyID: WhaleStory.story(for: item)?.id, width: 86, height: 72)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                }
            }
            .multilineTextAlignment(.leading).padding(.vertical, 15)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

private struct MistArticleSheet: View {
    let article: DiscoverArticle
    let onSummarize: () -> Void
    let onOpenSource: () -> Void

    var body: some View {
        WhaleReadingSheet(item: article.item, category: article.category,
                          summarize: onSummarize, openSource: onOpenSource)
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

/// HelloGitHub 按期项目列表：项目名、分类、中文简介、GitHub 仓库；点行进入鲸分析，「源码」跳浏览器。
private struct MistHelloGitHubCard: View {
    let projects: [HelloGitHubProject]
    var showCategory: Bool = true
    let onOpen: (HelloGitHubProject) -> Void
    let onSource: (URL) -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Mist.palette(scheme)
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(projects.enumerated()), id: \.element.id) { index, project in
                HStack(alignment: .top, spacing: 10) {
                    Button {
                        onOpen(project)
                    } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Text("\(index + 1)")
                                .font(MistType.sans(13, weight: .bold, relativeTo: .footnote))
                                .foregroundStyle(p.accent)
                                .frame(width: 24, height: 24)
                                .background(Circle().fill(p.accent.opacity(0.12)))
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(project.name)
                                        .font(MistType.body.weight(.semibold))
                                        .foregroundStyle(p.textPrimary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    if showCategory {
                                        Text(project.category)
                                            .font(MistType.microBadge)
                                            .foregroundStyle(p.textSecondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(Capsule().fill(p.textSecondary.opacity(0.10)))
                                            .lineLimit(1)
                                    }
                                }
                                if !project.summary.isEmpty {
                                    Text(project.summary)
                                        .font(MistType.meta)
                                        .foregroundStyle(p.textSecondary)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                if let repo = project.repoFullName, !repo.isEmpty {
                                    Text(repo)
                                        .font(MistType.sans(12, weight: .medium, relativeTo: .caption1))
                                        .foregroundStyle(p.textSecondary)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    MistCardAction(title: "源码", icon: "safari") {
                        if let url = project.sourceURL {
                            onSource(url)
                        }
                    }
                }
                .padding(.vertical, 8)
                if index < projects.count - 1 {
                    Rectangle().fill(p.line).frame(height: 1)
                }
            }
            Text("点一行进入鲸，分析仓库用途与用法")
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
