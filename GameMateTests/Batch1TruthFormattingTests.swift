import XCTest
@testable import GameMate

/// Batch 1 · P1-8 / P1-12 / P1-23 / P1-24：
/// 求真文案不再有假数字、中文日期与 24 小时制、排版收口。
@MainActor
final class Batch1TruthFormattingTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        calendar.locale = Locale(identifier: "zh_CN")
        return calendar
    }

    private func lifeDay(_ key: String, steps: Int = 0, opens: Int = 0, focus: TimeInterval = 0) -> LifeDay {
        var day = LifeDay(dayKey: key)
        day.steps = steps
        day.opens = opens
        day.focusSeconds = focus
        return day
    }

    private func containsDigit(_ text: String) -> Bool {
        text.rangeOfCharacter(from: .decimalDigits) != nil
    }

    // MARK: - 求真文案：空数据绝不捏造

    func testEmptyContextNeverFabricatesNumbers() {
        let context = RefreshTruthContext()
        let lines = RefreshTruths.lines(at: context)
        XCTAssertFalse(lines.isEmpty)

        for line in lines {
            XCTAssertFalse(containsDigit(line), "空数据下不该出现数字：\(line)")
            XCTAssertFalse(line.contains(":"), "空数据下不该出现时刻：\(line)")
        }
        // 旧版的 12 条假数字必须彻底消失。
        let joined = lines.joined()
        XCTAssertFalse(joined.contains("42,180"))
        XCTAssertFalse(joined.contains("8:10"))
        XCTAssertFalse(joined.contains("22:40"))
        XCTAssertFalse(joined.contains("12 条日记"))
        XCTAssertFalse(containsDigit(RefreshTruths.line(at: 99, context: context)))
        XCTAssertFalse(containsDigit(RefreshTruths.fallbackLine))
    }

    func testContextLinesUseRealNumbers() {
        var context = RefreshTruthContext()
        context.recentDays = [
            lifeDay("2026-12-10", steps: 1000),
            lifeDay("2026-12-11", steps: 2345)
        ]
        context.diaryCount = 12
        context.knownDays = 30
        context.openLoopCount = 2
        context.pendingTodoCount = 4
        context.today = lifeDay("2026-12-11", steps: 2345, opens: 7, focus: 30 * 60)

        let lines = RefreshTruths.lines(at: context)
        let joined = lines.joined(separator: "\n")
        XCTAssertTrue(joined.contains("3,345"), "本周步数应与真实 LifeDay 求和一致")
        XCTAssertTrue(joined.contains("12 条日记"))
        XCTAssertTrue(joined.contains("30 天"))
        XCTAssertTrue(joined.contains("2 件还没聊完"))
        XCTAssertTrue(joined.contains("4 件待办"))
        XCTAssertTrue(joined.contains("7 次"))
        XCTAssertTrue(joined.contains("30 分钟"))
    }

    func testLineIndexRotatesWithinAvailableTruths() {
        var context = RefreshTruthContext()
        context.diaryCount = 5
        let duplicates = (0..<6).map { RefreshTruths.line(at: $0, context: context) }
        XCTAssertEqual(Set(duplicates).count, 6)
        let total = RefreshTruths.lines(at: context).count
        XCTAssertEqual(RefreshTruths.nextIndex(after: total - 1, context: context), 0)
    }

    func testMorningBriefLongTitleKeepsQuoteClosed() {
        let snapshot = HabitReminderSnapshot(
            firstTodayTodoTitle: "《空洞骑士：丝之歌》新实机预告与发售日整理"
        )
        let content = HabitReminderContentBuilder.morning(snapshot)
        XCTAssertTrue(content.body.hasPrefix("今天最关键的是「"), content.body)
        XCTAssertTrue(content.body.hasSuffix("」。"), content.body)
        XCTAssertTrue(content.body.contains("…"), content.body)
        XCTAssertFalse(content.body.contains("..."), content.body)
    }

    // MARK: - 中文日期 / 24 小时制

    func testChineseDateAnd24HourTime() {
        var components = DateComponents()
        components.year = 2026
        components.month = 12
        components.day = 16
        components.hour = 21
        components.minute = 30
        let date = Calendar.current.date(from: components)!

        XCTAssertEqual(Format.zhDay(date), "12月16日")
        XCTAssertEqual(Format.zhTime(date), "21:30")
        XCTAssertEqual(Format.zhDateTime(date), "12月16日 21:30")
        XCTAssertFalse(Format.zhDay(date).contains("Dec"))
        XCTAssertFalse(Format.zhTime(date).uppercased().contains("PM"))
        XCTAssertFalse(Format.zhTime(date).uppercased().contains("AM"))

        let nextMorning = Calendar.current.date(
            bySettingHour: 7, minute: 5, second: 0, of: date
        )!
        XCTAssertEqual(Format.zhTime(nextMorning), "07:05")
    }

    // MARK: - 排版收口

    func testNormalizeTurnsHalfWidthEllipsisIntoFullWidth() {
        XCTAssertEqual(ChineseTypography.normalize("正在刷新推荐..."), "正在刷新推荐…")
        XCTAssertEqual(ChineseTypography.normalize("它说……。"), "它说……")
        XCTAssertEqual(ChineseTypography.normalize("它说...。"), "它说…")
        XCTAssertEqual(ChineseTypography.normalize("3.5 公里"), "3.5 公里")
    }

    func testTruncateKeepsQuotesClosedAndNeverLeavesDots() {
        let title = "《空洞骑士：丝之歌》新实机预告"
        let truncated = ChineseTypography.truncate(title, limit: 8)
        XCTAssertTrue(truncated.hasSuffix("》"), truncated)
        XCTAssertTrue(truncated.contains("…"), truncated)
        XCTAssertFalse(truncated.contains("..."), truncated)

        let quoted = ChineseTypography.quoted(title, limit: 10)
        XCTAssertTrue(quoted.hasPrefix("「"))
        XCTAssertTrue(quoted.hasSuffix("」"), quoted)
        XCTAssertFalse(quoted.contains("..."), quoted)

        // 够短时原样保留，不硬加省略号。
        XCTAssertEqual(ChineseTypography.truncate("写周报", limit: 10), "写周报")
        XCTAssertEqual(ChineseTypography.quoted("写周报", limit: 10), "「写周报」")
    }

    func testReceiptSummaryIsClosedAndSpaced() {
        let title = "《空洞骑士：丝之歌》新实机预告"
        let summary = ChineseTypography.finish("已收藏" + ChineseTypography.quoted(title, limit: 10))
        XCTAssertTrue(summary.hasPrefix("已收藏「"))
        XCTAssertTrue(summary.hasSuffix("」"), summary)
        XCTAssertFalse(summary.contains("..."), summary)

        let undo = ChineseTypography.finish("已撤销：删除待办「Night Drive」")
        XCTAssertTrue(undo.contains("「Night Drive」"), undo)
        XCTAssertEqual(ChineseTypography.finish("晚上听了会儿Night Drive，脑子慢下来了。"),
                       "晚上听了会儿 Night Drive，脑子慢下来了。")
        XCTAssertEqual(ChineseTypography.finish("晚上听了会儿 Night Drive，脑子慢下来了。"),
                       "晚上听了会儿 Night Drive，脑子慢下来了。")
        XCTAssertEqual(ChineseTypography.finish("12月16日 21:30"), "12月16日 21:30")
    }
}