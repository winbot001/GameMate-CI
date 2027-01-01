import XCTest
import SwiftUI
@testable import GameMate

/// 雾光反馈 r3 回归：
/// 1) 探索页去掉「问鲸」「存待办」，详情只保留「总结」「打开来源」；
/// 2) 每日名句改为确定性洗牌袋：周期内不重复、随机顺序、跨周期首尾不撞、同时间点稳定；
/// 3) 底栏顺序 今天 / 探索 / 问鲸 / 行动 / 足迹；
/// 4) 鲸对话页顶部去掉「已整理早期…」摘要条，底层压缩摘要逻辑保留；
/// 5) 今天页自选股按 codes 一一对应、缺行情降级、20 秒轮询、演示数据不污染真实存储。
@MainActor
final class MistFeedbackR3Tests: XCTestCase {

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func codeOnly(_ relativePath: String) throws -> String {
        try String(contentsOf: repoRoot().appendingPathComponent(relativePath), encoding: .utf8)
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.hasPrefix("//") && !$0.hasPrefix("/*") && !$0.hasPrefix("*") }
            .joined(separator: "\n")
    }

    private func slice(_ text: String, from start: String, to end: String) throws -> String {
        let startRange = try XCTUnwrap(text.range(of: start), "缺少起点标记 \(start)")
        let endRange = try XCTUnwrap(
            text.range(of: end, range: startRange.upperBound..<text.endIndex),
            "缺少终点标记 \(end)"
        )
        return String(text[startRange.lowerBound..<endRange.lowerBound])
    }

    // MARK: - 1. 探索页去掉问鲸 / 存待办

    func testExploreRemovesAskAndTodoButKeepsSummaryAndSource() throws {
        let discover = try codeOnly("GameMate/Views/DiscoverView.swift")
        for banned in [
            "问鲸",
            "存待办",
            "onAsk",
            "onSaveTodo",
            "onTodo",
            "askAbout",
            "saveLinkTodo",
            "saveRepoTodo"
        ] {
            XCTAssertFalse(discover.contains(banned), "探索页不应再出现 \(banned)")
        }

        let sheet = try slice(discover, from: "private struct MistArticleSheet", to: "private struct MistRankRow")
        XCTAssertTrue(sheet.contains("articleAction(\"总结\""))
        XCTAssertTrue(sheet.contains("articleAction(\"打开来源\""))
        XCTAssertFalse(sheet.contains("articleAction(\"问鲸\""))
        XCTAssertFalse(sheet.contains("articleAction(\"存待办\""))

        // 原有入口保留：卡片点击进入详情、GitHub 卡片点行进入鲸分析 + 源码链接
        XCTAssertTrue(discover.contains("MistNewsCard(item:"))
        XCTAssertTrue(discover.contains("private func openArticle("))
        XCTAssertTrue(discover.contains("private func openRepo("))
        XCTAssertTrue(discover.contains("MistCardAction(title: \"源码\""))
        XCTAssertTrue(discover.contains("onOpen: openRepo"))

        let ranking = try slice(discover, from: "private struct MistRankingCard", to: "private struct MistGitHubCard")
        XCTAssertFalse(ranking.contains("MistCardAction"), "榜单卡片不应再挂问鲸 / 存待办")
        XCTAssertTrue(ranking.contains("row.note"), "榜单原有备注仍保留")
    }

    // MARK: - 2. 每日名句洗牌袋

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }

    /// 从 2026-01-01 00:00 起第 `slot` 个半天（每天 2 段）
    private func slotDate(_ slot: Int) -> Date {
        let start = calendar.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: 0)) ?? Date()
        return calendar.date(byAdding: .hour, value: slot * 12, to: start) ?? start
    }

    /// 起点段号；`date(forRaw:)` 用来取某个周期起点的稳定日期
    private var raw0: Int {
        DailyPassages.rawSlot(now: slotDate(0), calendar: calendar)
    }

    private func date(forRaw raw: Int) -> Date {
        slotDate(raw - raw0)
    }

    func testDailyQuoteShuffleIsStableWithinASlot() {
        let morning = slotDate(5)
        let lateMorning = morning.addingTimeInterval(5 * 3600)
        let afternoon = slotDate(6)

        let a = DailyPassages.passage(now: morning, source: .famousQuotes, calendar: calendar)
        let b = DailyPassages.passage(now: lateMorning, source: .famousQuotes, calendar: calendar)
        let c = DailyPassages.passage(now: afternoon, source: .famousQuotes, calendar: calendar)
        XCTAssertEqual(a.id, b.id, "同一半天内多次调用必须稳定一致")
        XCTAssertNotEqual(a.id, c.id, "相邻两段不重复")

        // 直接调用洗牌：同参数多次结果一致
        let first = DailyPassageShuffle.index(forSlot: 12_345, count: DailyPassages.famous.count)
        let second = DailyPassageShuffle.index(forSlot: 12_345, count: DailyPassages.famous.count)
        XCTAssertEqual(first, second)
    }

    func testFamousCycleCoversAllQuotesWithoutRepeats() {
        let count = DailyPassages.famous.count
        XCTAssertGreaterThanOrEqual(count, 100)
        // 连续 count 个 slot，从周期起点开始
        let texts = (0..<count).map {
            DailyPassages.passage(now: date(forRaw: $0), source: .famousQuotes, calendar: calendar).text
        }
        XCTAssertEqual(Set(texts).count, count, "一整个周期必须覆盖全部名句且不重复")
        XCTAssertEqual(Set(texts), Set(DailyPassages.famous.map(\.text)))

        // 下一个周期同样覆盖全部名句且不重复
        let nextCycle = (count..<(count * 2)).map {
            DailyPassages.passage(now: date(forRaw: $0), source: .famousQuotes, calendar: calendar).text
        }
        XCTAssertEqual(Set(nextCycle).count, count)
    }

    func testFamousShuffleIsNotSequentialAndReshufflesEachCycle() {
        let count = DailyPassages.famous.count
        let sequential = DailyPassages.famous.map(\.text)
        let cycleWindow = (0..<count).map {
            DailyPassages.passage(now: date(forRaw: $0), source: .famousQuotes, calendar: calendar).text
        }
        XCTAssertNotEqual(cycleWindow, sequential, "顺序不应再按 quotes.txt 文件顺序轮播")
        XCTAssertNotEqual(cycleWindow, Array(sequential.reversed()))

        let perm0 = DailyPassageShuffle.permutation(cycle: 0, count: count)
        let perm1 = DailyPassageShuffle.permutation(cycle: 1, count: count)
        XCTAssertEqual(perm0.sorted(), Array(0..<count))
        XCTAssertEqual(perm1.sorted(), Array(0..<count))
        XCTAssertNotEqual(perm0, Array(0..<count), "洗牌后不再是文件顺序")
        XCTAssertNotEqual(perm0, perm1, "每个新周期重新洗牌，顺序不同")

        let nextWindow = (count..<(count * 2)).map {
            DailyPassages.passage(now: date(forRaw: $0), source: .famousQuotes, calendar: calendar).text
        }
        XCTAssertNotEqual(cycleWindow, nextWindow)
    }

    func testAdjacentSlotsAndCycleBoundaryNeverRepeat() {
        let count = DailyPassages.famous.count
        let ids = (0..<(count * 2 + 12)).map {
            DailyPassages.passage(now: date(forRaw: $0), source: .famousQuotes, calendar: calendar).id
        }
        for index in 1..<ids.count {
            XCTAssertNotEqual(ids[index], ids[index - 1], "相邻两段（含周期边界）不应重复，index=\(index)")
        }

        // 直接在洗牌层核对周期边界与负数段号
        for cycle in -2...3 {
            let last = DailyPassageShuffle.index(forSlot: cycle * count + count - 1, count: count)
            let firstOfNext = DailyPassageShuffle.index(forSlot: (cycle + 1) * count, count: count)
            XCTAssertNotEqual(last, firstOfNext, "周期 \(cycle) 末条与周期 \(cycle + 1) 首条不应相同")
        }
        XCTAssertNotEqual(
            DailyPassageShuffle.index(forSlot: -1, count: count),
            DailyPassageShuffle.index(forSlot: 0, count: count)
        )
        // 小池子同样满足周期内不重复 + 跨周期不撞
        let small = 7
        for cycle in -1...2 {
            let perm = DailyPassageShuffle.permutation(cycle: cycle, count: small)
            XCTAssertEqual(perm.sorted(), Array(0..<small))
            XCTAssertNotEqual(
                DailyPassageShuffle.index(forSlot: cycle * small + small - 1, count: small),
                DailyPassageShuffle.index(forSlot: (cycle + 1) * small, count: small)
            )
        }
    }

    func testClassicProseAlsoUsesShuffleBag() {
        let count = DailyPassages.all.count
        let texts = (0..<count).map {
            DailyPassages.passage(now: date(forRaw: $0), source: .classicProse, calendar: calendar).text
        }
        XCTAssertEqual(Set(texts).count, count, "古文池同样一周期不重复")
        XCTAssertNotEqual(texts, DailyPassages.all.map(\.text), "古文也不再按文件顺序轮播")
        for index in 1..<texts.count {
            XCTAssertNotEqual(texts[index], texts[index - 1])
        }
    }

    func testDailyQuoteCadenceStaysTwiceADay() throws {
        let morning = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 9)))
        let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 12)))
        let afternoon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 15)))
        let midnight = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 19, hour: 0)))

        XCTAssertEqual(DailyPassages.perDay, 2)
        XCTAssertEqual(DailyPassages.nextChange(now: morning, calendar: calendar), noon)
        XCTAssertEqual(DailyPassages.nextChange(now: afternoon, calendar: calendar), midnight)
    }

    // MARK: - 3. 底栏与全屏问鲸

    func testBottomBarCentersWhaleBetweenDiscoverAndActions() throws {
        XCTAssertEqual(AppTab.allCases, [.home, .discover, .whale, .actions, .notes])

        let bar = try codeOnly("GameMate/Views/CapsuleTabBar.swift")
        XCTAssertTrue(bar.contains("ForEach(AppTab.allCases)"), "底栏按 AppTab.allCases 顺序渲染")
        XCTAssertTrue(bar.contains("router.select(tab)"))
        XCTAssertTrue(bar.contains("tab.title"))

        let router = try codeOnly("GameMate/Services/AppRouter.swift")
        XCTAssertTrue(router.contains("if tab == .whale"))
        XCTAssertTrue(router.contains("openAsk()"))

        let root = try codeOnly("GameMate/App/RootView.swift")
        XCTAssertTrue(root.contains("case .home: return .today"))
        XCTAssertTrue(root.contains("case .discover: return .discover"))
        XCTAssertTrue(root.contains("case .notes: return .footprint"))
        XCTAssertTrue(root.contains("case .whale: return .ask"))
        XCTAssertTrue(root.contains("WorkDashboardView()"))
        XCTAssertTrue(root.contains("router.pendingWorkTodoID = item.id"))
        XCTAssertTrue(root.contains("router.select(.actions)"))

        let home = try codeOnly("GameMate/Views/MistHomeView.swift")
        let top = try slice(home, from: "header", to: "quoteHero")
        XCTAssertTrue(top.contains("WorkTodaySection()"))
        let work = try codeOnly("GameMate/Views/WorkDashboardView.swift")
        XCTAssertTrue(work.contains("openAsk("))
        XCTAssertTrue(work.contains("LegacyTodoListView()"))
    }

    func testLaunchArgumentsSupportOldTodoScreenshotsAndNewActionTab() {
        XCTAssertEqual(AppTab.launchTab(in: ["-startTab", "actions"]), .actions)
        XCTAssertEqual(AppTab.launchTab(in: ["-startTab", "notes", "-startSegment", "todo"]), .actions)
        XCTAssertEqual(AppTab.launchTab(in: ["-startTab", "notes", "-startSegment", "diary"]), .notes)
        XCTAssertEqual(AppTab.launchTab(in: ["-startTab", "whale"]), .whale)
        XCTAssertNil(AppTab.launchTab(in: ["-startTab"]))
        XCTAssertNil(AppTab.launchTab(in: ["-startTab", "unknown"]))
    }

    func testSelectingWhaleStillOpensFullScreenAskAndReturnKeepsOriginalTab() {
        let router = AppRouter.shared
        router.closeAsk()
        for source in [AppTab.home, .discover, .actions, .notes] {
            router.tab = source
            router.select(.whale)
            XCTAssertTrue(router.askPresented, "问鲸仍走全屏 Ask")
            XCTAssertEqual(router.activeTab, .whale)
            XCTAssertEqual(router.tab, source, "保留来源页")

            router.closeAsk()
            XCTAssertFalse(router.askPresented)
            XCTAssertEqual(router.activeTab, source, "返回后回到原 tab")
        }
        router.tab = .home
    }

    // MARK: - 4. 对话页顶部去掉摘要条

    func testChatHeaderDropsCompactionBannerButKeepsCompactionLogic() throws {
        let assistant = try codeOnly("GameMate/Views/AssistantView.swift")
        for banned in ["CompactionBanner", "已整理早期", "对话摘要", "resetCompaction"] {
            XCTAssertFalse(assistant.contains(banned), "对话页不应再出现 \(banned)")
        }
        // 顶栏其余元素保留
        XCTAssertTrue(assistant.contains("Text(\"鲸\")"))
        XCTAssertTrue(assistant.contains("MistCallHeaderButton {"))
        XCTAssertTrue(assistant.contains("sheet = .more"))

        let cards = try codeOnly("GameMate/Views/ChatInsightCards.swift")
        for banned in ["CompactionBanner", "已整理早期", "对话摘要"] {
            XCTAssertFalse(cards.contains(banned), "CompactionBanner 已无引用应一并删除：\(banned)")
        }

        // 底层压缩 / 摘要逻辑保留
        let model = try codeOnly("GameMate/Services/AssistantViewModel.swift")
        XCTAssertTrue(model.contains("var compaction: ConversationCompaction?"))
        XCTAssertTrue(model.contains("func resetCompaction()"))
        let store = try codeOnly("GameMate/Services/ConversationStore.swift")
        XCTAssertTrue(store.contains("func compaction(for id: UUID) -> ConversationCompaction?"))
        XCTAssertTrue(store.contains("func resetCompaction(for id: UUID)"))
    }

    // MARK: - 5. 今天页自选股一一对应 + 实时轮询

    private func quote(
        _ code: String,
        _ name: String,
        change: Double,
        percent: Double
    ) -> StockQuote {
        StockQuote(
            code: code,
            name: name,
            price: 10 + change,
            previousClose: 10,
            open: 10,
            high: 11,
            low: 9,
            change: change,
            changePercent: percent,
            volume: 100,
            turnover: 100,
            time: "13:12"
        )
    }

    func testWatchlistRowsMapEveryCodeOneToOneInOrder() {
        let codes = ["sh600519", "sz002594", "sz300750", "sh600036", "sh601318"]
        let quotes = [
            quote("sh600036", "招商银行", change: 0.12, percent: 0.34),
            quote("sh600519", "贵州茅台", change: 35.06, percent: 2.36),
            quote("sz002594", "比亚迪", change: -2.70, percent: -1.00)
        ]
        let rows = WatchlistQuoteMapping.rows(codes: codes, quotes: quotes, isLoading: false)

        XCTAssertEqual(rows.map(\.code), codes, "顺序必须与 stock.codes 一致")
        XCTAssertEqual(rows.count, codes.count, "全部自选股都要列出，不再只取第一只或前四只")
        XCTAssertEqual(rows[0].displayName, "贵州茅台")
        XCTAssertEqual(rows[0].quote?.percentText, "+2.36%")
        XCTAssertEqual(rows[1].displayName, "比亚迪")
        XCTAssertEqual(rows[1].quote?.percentText, "-1.00%")
        XCTAssertEqual(rows[2].state, .unavailable, "缺行情的股票只影响自己这一行")
        XCTAssertEqual(rows[2].displayName, "sz300750")
        XCTAssertEqual(rows[3].displayName, "招商银行")
        XCTAssertEqual(rows[3].quote?.percentText, "+0.34%")
        XCTAssertEqual(rows[4].state, .unavailable)

        // 正常涨跌配色语义仍由 quote.change 决定
        XCTAssertEqual(rows[0].quote?.isUp, true)
        XCTAssertEqual(rows[1].quote?.isDown, true)
        XCTAssertEqual(rows[2].quote, nil)
    }

    func testWatchlistRowsHandleLoadingMissingAndEmptyStates() {
        let codes = ["sh600519", "sz002594"]
        let partial = [quote("sh600519", "贵州茅台", change: 1, percent: 1)]

        let loading = WatchlistQuoteMapping.rows(codes: codes, quotes: partial, isLoading: true)
        XCTAssertEqual(loading[0].quote?.name, "贵州茅台", "已有行情照常展示")
        XCTAssertEqual(loading[1].state, .loading, "首次加载缺失时显示加载中")
        XCTAssertEqual(loading[1].displayName, "sz002594")

        let unavailable = WatchlistQuoteMapping.rows(
            codes: codes,
            quotes: partial,
            isLoading: false,
            knownNames: ["sz002594": "比亚迪"]
        )
        XCTAssertEqual(unavailable[1].state, .unavailable, "请求结束仍无行情显示暂无报价")
        XCTAssertEqual(unavailable[1].displayName, "比亚迪", "缺行情时可退回记住的名称")

        XCTAssertEqual(WatchlistQuoteMapping.rows(codes: [], quotes: partial, isLoading: false), [])
    }

    func testWatchlistPollPolicyCoversVisibilityAndInterval() {
        XCTAssertTrue(WatchlistRefreshPolicy.shouldPoll(tab: .home, askPresented: false, isForeground: true))
        XCTAssertFalse(WatchlistRefreshPolicy.shouldPoll(tab: .home, askPresented: true, isForeground: true),
                       "鲸全屏打开时今天页不可见，停轮询")
        XCTAssertFalse(WatchlistRefreshPolicy.shouldPoll(tab: .home, askPresented: false, isForeground: false),
                       "退后台停轮询")
        for tab in [AppTab.discover, .actions, .notes, .whale] {
            XCTAssertFalse(WatchlistRefreshPolicy.shouldPoll(tab: tab, askPresented: false, isForeground: true))
        }
        XCTAssertGreaterThanOrEqual(WatchlistRefreshPolicy.interval, 15)
        XCTAssertLessThanOrEqual(WatchlistRefreshPolicy.interval, 30)
    }

    func testHomeViewRequestsAllCodesAndPolls() throws {
        let home = try codeOnly("GameMate/Views/MistHomeView.swift")
        XCTAssertFalse(home.contains("prefix(4)"), "不再只取前 4 只自选")
        XCTAssertFalse(home.contains("stockDigestState"), "不再只展示第一只自选")
        XCTAssertTrue(home.contains("let codes = stock.codes"))
        XCTAssertTrue(home.contains("StockService.quotes(for: codes"))
        XCTAssertTrue(home.contains("WatchlistQuoteMapping.rows("))
        XCTAssertTrue(home.contains("codes: stock.codes"))
        XCTAssertTrue(home.contains("onChange(of: stock.codes)"))
        XCTAssertTrue(home.contains("WatchlistRefreshPolicy.interval"))
        XCTAssertTrue(home.contains(".task(id: isWatchPollingActive)"))
        XCTAssertTrue(home.contains("runWatchPolling()"))
        XCTAssertTrue(home.contains("isWatchPollingActive"))
        XCTAssertTrue(home.contains("openStockInWhale(code: row.code, name: row.name)"))
        XCTAssertTrue(home.contains("暂无报价"))
        XCTAssertTrue(home.contains("加载中…"))
        XCTAssertTrue(home.contains("暂无自选"))
        XCTAssertTrue(home.contains("点按重试"))
        XCTAssertTrue(home.contains("ScreenshotMode.seedMistDemo"))
    }

    func testDemoWatchlistShowsMultipleQuotesWithoutTouchingRealStore() throws {
        let demo = MistDemoData.stockQuotes
        XCTAssertGreaterThanOrEqual(demo.count, 3, "截图演示要展示多只自选一一对应")
        XCTAssertEqual(Set(demo.map(\.code)).count, demo.count)
        XCTAssertTrue(demo.allSatisfy { !$0.name.isEmpty })
        XCTAssertTrue(demo.contains { $0.change > 0 }, "演示包含上涨")
        XCTAssertTrue(demo.contains { $0.change < 0 }, "演示包含下跌")

        let rows = WatchlistQuoteMapping.rows(codes: demo.map(\.code), quotes: demo, isLoading: false)
        XCTAssertEqual(rows.map(\.code), demo.map(\.code))
        XCTAssertEqual(rows.map(\.displayName), demo.map(\.name))
        XCTAssertTrue(rows.allSatisfy { $0.quote != nil })

        // 演示映射只读，不写入真实 StockStore
        let before = StockStore.shared.codes
        _ = WatchlistQuoteMapping.rows(codes: demo.map(\.code), quotes: demo, isLoading: false)
        XCTAssertEqual(StockStore.shared.codes, before)

        let home = try codeOnly("GameMate/Views/MistHomeView.swift")
        XCTAssertFalse(home.contains("StockStore.shared.add"), "演示路径不写真实存储")
        XCTAssertTrue(home.contains("MistDemoData.stockQuotes"))
    }
}
