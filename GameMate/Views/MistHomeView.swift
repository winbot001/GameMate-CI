import SwiftUI
import Foundation

/// 事项、当天待办与简报组成首屏。音乐和原有工具在下方展开。
struct MistHomeView: View {
    @Environment(SettingsStore.self) private var settings
    @Environment(TodoStore.self) private var todos
    @Environment(DiaryStore.self) private var diary
    @Environment(StockStore.self) private var stock
    @Environment(\.colorScheme) private var scheme
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var router = AppRouter.shared
    @State private var briefingInbox = BriefingInboxStore.shared
    @State private var scheduled = ScheduledTaskStore.shared
    @State private var watchQuotes: [StockQuote] = []
    @State private var knownNames: [String: String] = [:]
    @State private var quoteError: String?
    @State private var isWatchLoading = false
    @State private var sheet: SheetTarget?
    @State private var weather = WeatherViewModel()
    @State private var report: BriefingItem?
    @State private var story: WhaleStory?
    @State private var more = false
    @State private var isRefreshing = false
    @State private var refreshNote: String?
    /// 名句卡的背景时段按设备本地时间计算。
    @State private var todayPeriod: TodayPeriod = TodayPeriodSchedule.effectivePeriod(
        at: Date(),
        override: ScreenshotMode.todayPeriodOverride
    )

    let openPlayer: () -> Void

    private enum SheetTarget: String, Identifiable {
        case search
        case settings
        case briefing
        case proactive
        case knowledge
        case quickNote

        var id: String { rawValue }
    }

    private var compactDock: Bool {
        verticalSizeClass == .compact || typeSize.isAccessibilitySize
    }

    private var compactQuote: Bool {
        verticalSizeClass == .compact || typeSize.isAccessibilitySize
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                header
                WorkTodaySection()
                if let refreshNote {
                    refreshNoteRow(refreshNote)
                }
                briefingCard
                WhaleTodaySteps()
                DisclosureGroup(isExpanded: $more) {
                    VStack(spacing: 16) {
                        quoteHero
                        MistMusicDock(compact: compactDock) { openPlayer() }
                        infoCard
                    }.padding(.top, 10)
                } label: {
                    Label("音乐、名句与自选", systemImage: "square.grid.2x2")
                        .font(.headline).frame(minHeight: 44)
                }
                .padding(.horizontal, 16).padding(.vertical, 4).whaleCard()
            }
            .padding(.horizontal, MistMetric.hPadding)
            .padding(.top, 6)
            .padding(.bottom, 16)
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .refreshable {
            guard router.tab == .home && !router.askPresented else { return }
            sheet = .search
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .sheet(item: $sheet) { target in
            sheetContent(for: target)
        }
        .sheet(item: $report) { BriefingInboxView(initialItemID: $0.id) }
        .sheet(item: $story) { item in
            WhaleReadingSheet(item: item.news, category: item.category, cover: item.id)
        }
        .task(id: settings.place.id) { await weather.load(place: settings.place) }
        .task { await handleLaunch() }
        .task(id: isWatchPollingActive) { await runWatchPolling() }
        // 跨过时段边界（05:00 / 11:00 / 17:00）或 App 回到前台时自动切到对应时段的背景
        .task(id: scenePhase) { await runTodayPeriodClock() }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            refreshTodayPeriod()
        }
        .onChange(of: stock.codes) { _, _ in
            Task { await loadWatchQuotes() }
        }
        .onChange(of: router.pendingBriefingOpen) { _, open in
            guard open else { return }
            router.pendingBriefingOpen = false
            sheet = .briefing
        }
        .onChange(of: router.pendingKnowledgeOpen) { _, open in
            guard open else { return }
            router.pendingKnowledgeOpen = false
            sheet = .knowledge
        }
        .onChange(of: router.pendingProactiveOpen) { _, open in
            guard open else { return }
            router.pendingProactiveOpen = false
            sheet = .proactive
        }
        .onChange(of: router.pendingLightRecordOpen) { _, open in
            guard open else { return }
            router.pendingLightRecordOpen = false
            sheet = .quickNote
        }
        .onChange(of: router.pendingStockOpen) { _, open in
            guard open else { return }
            router.pendingStockOpen = false
            openStockInWhale()
        }
    }

    // MARK: - 数据

    private func handleLaunch() async {
        if ScreenshotMode.openSettings && router.tab == .home { sheet = .settings }
        if ScreenshotMode.openMemoryCenter { sheet = .settings }
        if ScreenshotMode.openBriefing { sheet = .briefing }
        if router.pendingBriefingOpen {
            router.pendingBriefingOpen = false
            sheet = .briefing
        }
        if router.pendingKnowledgeOpen {
            router.pendingKnowledgeOpen = false
            sheet = .knowledge
        }
        if router.pendingProactiveOpen {
            router.pendingProactiveOpen = false
            sheet = .proactive
        }
        if router.pendingLightRecordOpen {
            router.pendingLightRecordOpen = false
            sheet = .quickNote
        }
        if router.pendingStockOpen {
            router.pendingStockOpen = false
            openStockInWhale()
        }
    }

    /// 今天页可见、未打开鲸全屏且 App 在前台时才轮询自选行情。
    private var isWatchPollingActive: Bool {
        WatchlistRefreshPolicy.shouldPoll(
            tab: router.tab,
            askPresented: router.askPresented,
            isForeground: scenePhase == .active
        )
    }

    private func runWatchPolling() async {
        guard isWatchPollingActive else { return }
        await loadWatchQuotes()
        while !Task.isCancelled {
            let nanoseconds = UInt64(WatchlistRefreshPolicy.interval * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanoseconds)
            if Task.isCancelled { break }
            await loadWatchQuotes()
        }
    }

    /// 截图流程的空自选演示：只在 `-seedMistDemo` 且真实自选为空时生效，不写入 StockStore。
    private var isDemoWatchlist: Bool {
        ScreenshotMode.seedMistDemo && stock.codes.isEmpty
    }

    private var watchRows: [WatchlistQuoteRow] {
        if isDemoWatchlist {
            return WatchlistQuoteMapping.rows(
                codes: MistDemoData.stockQuotes.map(\.code),
                quotes: MistDemoData.stockQuotes,
                isLoading: false
            )
        }
        return WatchlistQuoteMapping.rows(
            codes: stock.codes,
            quotes: watchQuotes,
            isLoading: isWatchLoading,
            knownNames: knownNames
        )
    }

    private var latestWatchTime: String? {
        if isDemoWatchlist {
            return MistDemoData.stockQuotes.compactMap { $0.time.isEmpty ? nil : $0.time }.max()
        }
        return watchQuotes.compactMap { $0.time.isEmpty ? nil : $0.time }.max()
    }

    private func loadWatchQuotes() async {
        guard !isDemoWatchlist else { return }
        guard !stock.codes.isEmpty else {
            watchQuotes = []
            knownNames = [:]
            quoteError = nil
            isWatchLoading = false
            return
        }
        let codes = stock.codes
        isWatchLoading = true
        defer { isWatchLoading = false }
        do {
            let quotes = try await StockService.quotes(for: codes, timeout: 8)
            if Task.isCancelled { return }
            watchQuotes = quotes
            for quote in quotes where !quote.name.isEmpty {
                knownNames[quote.code] = quote.name
            }
            quoteError = nil
        } catch {
            if Task.isCancelled { return }
            // 刷新失败时保留上次行情（降级展示），只标出错误并给重试入口
            quoteError = FriendlyError.text(error)
        }
    }

    /// 时段背景时钟：在前台时最多每 60 秒校一次（同时睡到下一个边界），
    /// 跨段或手动改时间 / 换时区都能及时刷新；退后台由 `.task(id: scenePhase)` 取消。
    private func runTodayPeriodClock() async {
        refreshTodayPeriod()
        guard scenePhase == .active, ScreenshotMode.todayPeriodOverride == nil else { return }
        while !Task.isCancelled {
            let now = Date()
            let next = TodayPeriodSchedule.nextBoundary(after: now)
            let wait = max(1, min(next.timeIntervalSince(now), 60))
            try? await Task.sleep(nanoseconds: UInt64(wait * 1_000_000_000))
            if Task.isCancelled { break }
            refreshTodayPeriod()
        }
    }

    private func refreshTodayPeriod() {
        let next = TodayPeriodSchedule.effectivePeriod(
            at: Date(),
            override: ScreenshotMode.todayPeriodOverride
        )
        if next != todayPeriod {
            todayPeriod = next
        }
    }

    private func refreshAll(isUserInitiated: Bool = false) async {
        refreshTodayPeriod()
        if isUserInitiated {
            guard !isRefreshing else { return }
            isRefreshing = true
            refreshNote = nil
        }
        let started = Date()
        await loadWatchQuotes()
        guard isUserInitiated else { return }
        let elapsed = Date().timeIntervalSince(started)
        if elapsed < 0.5 {
            try? await Task.sleep(nanoseconds: UInt64((0.5 - elapsed) * 1_000_000_000))
        }
        isRefreshing = false
        if let quoteError {
            refreshNote = "这次没刷新成功，先看的是上次内容 · \(quoteError)"
            Haptics.attention()
        } else {
            Haptics.selection()
        }
    }

    private func refreshNoteRow(_ note: String) -> some View {
        HStack(alignment: .top, spacing: 5) {
            Image(systemName: "wifi.slash")
                .padding(.top, 2)
            Text(note)
                .lineLimit(2)
        }
        .font(MistType.meta)
        .foregroundStyle(Mist.palette(scheme).textSecondary)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 头部

    private var todaySubtitle: String {
        let date = DateFormatter()
        date.locale = Locale(identifier: "zh_CN")
        date.dateFormat = "M月d日 EEEE"
        return date.string(from: Date())
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 5) {
            WhaleHeader(title: "今天") {
                Button { sheet = .search } label: {
                    Image(systemName: "magnifyingglass").frame(width: 44, height: 44)
                }.accessibilityLabel("搜索")
                MistCallHeaderButton {
                    guard AssistantViewModel.currentAPIKey != nil || VolcanoConfig.isConfigured else {
                        sheet = .settings
                        return
                    }
                    let group = WorkGroup.current(tasks: todos.items, entries: diary.entries)
                    router.requestCall(context: group?.askContext(from: "今天") ?? AskContext(tab: "今天"))
                }
            }
            HStack(spacing: 7) {
                Text(todaySubtitle)
                if let now = weather.snapshot?.current, settings.place.isSet {
                    Text("·")
                    Image(systemName: WeatherCode.symbol(now.code, isDay: now.isDay))
                        .symbolRenderingMode(.multicolor)
                    Text("\(settings.place.name) \(Int(now.temperature.rounded()))°")
                }
            }.font(.subheadline).foregroundStyle(.secondary)
        }.padding(.bottom, 12)
    }

    private var briefingCard: some View {
        let items = briefingInbox.items
        let featured = WhaleStory.collection[0]
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("每日简报").font(.headline)
                Spacer()
                Button { sheet = .briefing } label: {
                    HStack(spacing: 4) {
                        Text(items.isEmpty ? "管理订阅" : "全部 \(items.count) 篇")
                        Image(systemName: "chevron.right").font(.caption.bold())
                    }.font(.subheadline)
                }
                .frame(minHeight: 44)
            }
            Button {
                if let item = items.first { report = item }
                else { story = featured }
            } label: {
                VStack(alignment: .leading, spacing: 10) {
                    WhaleCover(index: 0).frame(height: 154).clipShape(RoundedRectangle(cornerRadius: 13))
                    Text(items.first?.topicTitle ?? featured.title).font(.headline).lineLimit(2)
                    if let latest = items.first {
                        Text(latest.summaryLine).font(.subheadline).lineLimit(2).foregroundStyle(.secondary)
                    } else {
                        Text("编辑精选 · \(featured.category)").font(.footnote).foregroundStyle(.secondary)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            WhaleBriefingActions(report: items.first, fallback: featured)
            ForEach(items.dropFirst().prefix(2)) { item in
                Divider()
                Button { report = item } label: {
                    HStack {
                        Text(item.topicTitle).font(.body).lineLimit(2)
                        Spacer()
                        if !item.isRead { Circle().fill(Color.accentColor).frame(width: 8, height: 8) }
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.secondary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16).padding(.top, 5).padding(.bottom, 16).whaleCard()
    }

    // MARK: - 极简名句（只留正文 + 来源，频率沿用 DailyPassages 按日自动更换）

    private var quoteHero: some View {
        let passage = DailyPassages.passage()
        let white = Color.white
        return VStack(alignment: .leading, spacing: compactQuote ? 8 : 12) {
            Text(passage.text)
                .font(compactQuote ? MistType.heroQuoteCompact : MistType.heroQuote)
                .foregroundStyle(white)
                .lineSpacing(compactQuote ? 6 : 9)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .shadow(color: Color.black.opacity(0.42), radius: 8, x: 0, y: 2)
                .textSelection(.enabled)

            Text(passage.source)
                .font(MistType.sans(13, weight: .medium, relativeTo: .footnote))
                .foregroundStyle(white.opacity(0.96))
                .shadow(color: Color.black.opacity(0.4), radius: 4, x: 0, y: 1)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(compactQuote ? 16 : 20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            MistBackdrop(style: .front, period: todayPeriod)
                .overlay(Color.black.opacity(0.42))
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .shadow(color: .black.opacity(0.055), radius: 9, y: 4)
    }

    // MARK: - 信息卡：简报收件箱 + 主动提醒 / 自选异动

    private var proactivePreview: ProactiveMessage? {
        let items = ProactiveMessages.items(tasks: scheduled.tasks)
        if let first = items.first { return first }
        if ScreenshotMode.seedMistDemo { return MistDemoData.proactiveMessage }
        return nil
    }

    private var infoCard: some View {
        let p = Mist.palette(scheme)
        let inbox = briefingInbox
        let unread = inbox.unreadCount
        let inboxStatus = unread > 0 ? "\(unread) 条新简报" : (inbox.isEmpty ? "暂无简报" : "已读")

        return VStack(spacing: 0) {
            Button {
                sheet = .briefing
            } label: {
                HStack(spacing: 10) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(p.accent)
                        Image(systemName: "doc.text")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(p.onAccent)
                    }
                    .frame(width: 36, height: 36)

                    Text("简报收件箱")
                        .font(MistType.cardTitle)
                        .foregroundStyle(p.textPrimary)
                        .lineLimit(1)
                        .layoutPriority(1)

                    // 不再展示被截断的主题小字：未读时只写「N 条新简报」+ 红色角标 + 箭头
                    if unread > 0 {
                        Text("\(unread) 条新简报")
                            .font(MistType.meta)
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 6)

                    if unread > 0 {
                        Text("\(unread)")
                            .font(MistType.sans(12, weight: .bold, relativeTo: .caption1))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .frame(minWidth: 21, minHeight: 21)
                            .background(Capsule().fill(p.unread))
                    } else {
                        Text(inbox.isEmpty ? "暂无简报" : "已读")
                            .font(MistType.meta)
                            .foregroundStyle(p.textSecondary)
                            .lineLimit(1)
                    }

                    Image(systemName: "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(p.textSecondary.opacity(0.75))
                }
                .frame(minHeight: 68)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("简报收件箱，\(inboxStatus)")
            .accessibilityAddTraits(.isButton)

            Rectangle()
                .fill(p.line)
                .frame(height: 1)

            digestRow
        }
        .padding(.horizontal, 16)
        .mistPanel(cornerRadius: MistMetric.panelRadius)
    }

    @ViewBuilder
    private var digestRow: some View {
        let p = Mist.palette(scheme)
        VStack(alignment: .leading, spacing: 0) {
            proactiveSection
            Rectangle()
                .fill(p.line)
                .frame(height: 1)
            stockSection
        }
        .padding(.vertical, 6)
    }

    private var proactiveSection: some View {
        let item = proactivePreview
        let action: (() -> Void)? = item == nil ? nil : { sheet = .proactive }
        return MistDigestCell(
            label: "主动提醒",
            icon: "bell",
            value: item?.title ?? "暂无主动消息",
            muted: item == nil,
            action: action
        )
        .padding(.vertical, 10)
    }

    /// 自选异动：按 `stock.codes` 顺序一只一行，名称 + 价格 + 涨跌幅一一对应。
    private var stockSection: some View {
        let p = Mist.palette(scheme)
        let rows = watchRows
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: "chart.line.uptrend.xyaxis")
                    .font(.system(size: 13, weight: .semibold))
                Text("自选异动")
                    .font(MistType.meta)
                Spacer(minLength: 0)
                if let latestWatchTime, !rows.isEmpty {
                    Text("\(latestWatchTime) 更新")
                        .font(MistType.meta)
                        .lineLimit(1)
                }
            }
            .foregroundStyle(p.textSecondary)

            if rows.isEmpty {
                Text("暂无自选")
                    .font(MistType.sans(14, weight: .semibold, relativeTo: .subheadline))
                    .foregroundStyle(p.textSecondary)
                    .frame(minHeight: 34, alignment: .leading)
            } else {
                ForEach(rows) { row in
                    watchRow(row)
                }
                if let quoteError, !quoteError.isEmpty, !isDemoWatchlist {
                    retryWatchRow
                }
            }
        }
        .padding(.vertical, 10)
    }

    private func watchRow(_ row: WatchlistQuoteRow) -> some View {
        let p = Mist.palette(scheme)
        return Button {
            openStockInWhale(code: row.code, name: row.name)
        } label: {
            HStack(spacing: 8) {
                Text(row.displayName)
                    .font(MistType.sans(14, weight: .semibold, relativeTo: .subheadline))
                    .foregroundStyle(row.quote == nil ? p.textSecondary : p.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .minimumScaleFactor(0.85)
                Spacer(minLength: 6)
                switch row.state {
                case .quote(let quote):
                    Text(quote.priceText)
                        .font(MistType.sans(12.5, weight: .medium, relativeTo: .footnote).monospacedDigit())
                        .foregroundStyle(p.textSecondary)
                        .lineLimit(1)
                    Text(quote.percentText)
                        .font(MistType.sans(13.5, weight: .semibold, relativeTo: .footnote).monospacedDigit())
                        .foregroundStyle(changeColor(for: quote))
                        .lineLimit(1)
                        .frame(minWidth: 66, alignment: .trailing)
                case .loading:
                    Text("加载中…")
                        .font(MistType.sans(12.5, weight: .medium, relativeTo: .footnote))
                        .foregroundStyle(p.textSecondary)
                case .unavailable:
                    Text("暂无报价")
                        .font(MistType.sans(12.5, weight: .medium, relativeTo: .footnote))
                        .foregroundStyle(p.textSecondary)
                }
            }
            .frame(minHeight: 34)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private func changeColor(for quote: StockQuote) -> Color {
        let p = Mist.palette(scheme)
        if quote.change > 0 { return p.up }
        if quote.change < 0 { return p.down }
        return p.textSecondary
    }

    private var retryWatchRow: some View {
        let p = Mist.palette(scheme)
        return Button {
            Task { await loadWatchQuotes() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "wifi.slash")
                    .font(.system(size: 12, weight: .semibold))
                Text("行情暂不可用，点按重试")
                    .font(MistType.sans(12.5, weight: .medium, relativeTo: .footnote))
                Spacer(minLength: 0)
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(p.accent)
            .frame(minHeight: 36)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("行情暂不可用，点按重试")
    }

    private func openStockInWhale(code: String? = nil, name: String? = nil) {
        let rows = watchRows
        let targetCode = code ?? rows.first?.code ?? stock.codes.first
        let matched = rows.first { $0.code == targetCode }
        let resolvedName = name ?? matched?.name ?? targetCode.flatMap { knownNames[$0] }
        var context = AskContext(tab: "今天", pageDetail: "自选股")
        context.stockName = resolvedName
        context.symbol = targetCode
        ConversationRouter.open(.pageEntry(
            prompt: "看看我的自选异动，挑重点说说。",
            autoSend: true,
            context: context
        ))
    }

    // MARK: - 弹层

    @ViewBuilder
    private func sheetContent(for target: SheetTarget) -> some View {
        switch target {
        case .search:
            WhaleSearch()
        case .settings:
            SettingsView()
        case .briefing:
            BriefingInboxView()
        case .proactive:
            ProactiveCenterView()
        case .knowledge:
            KnowledgeBaseView(initialDocumentID: router.pendingKnowledgeDocumentID)
        case .quickNote:
            QuickCaptureSheet(kind: .note)
        }
    }
}

/// 信息卡里的单格（主动提醒）
private struct MistDigestCell: View {
    let label: String
    let icon: String
    let value: String
    var muted: Bool = false
    let action: (() -> Void)?

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let p = Mist.palette(scheme)
        let content = VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(p.textSecondary)
                Text(label)
                    .font(MistType.meta)
                    .foregroundStyle(p.textSecondary)
                    .lineLimit(1)
            }
            Text(value)
                .font(MistType.sans(14, weight: .semibold, relativeTo: .subheadline))
                .foregroundStyle(muted ? p.textSecondary : p.textPrimary)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())

        if let action {
            Button(action: action) {
                content
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
        } else {
            content
                .accessibilityElement(children: .combine)
        }
    }
}
