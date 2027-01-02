import XCTest
import SwiftUI
import UIKit
@testable import GameMate

/// 雾光反馈 r2 回归：
/// 1) 今天页名句极简（无「醍醐灌顶 / 名句文库 / 换一句」，保留正文 + 来源与按日频率）；
/// 2) 搜索与阅读分段共用内容；
/// 3) 鲸对话流式 / 定稿 / 重答 / 续写行映射与文本缓存刷新；
/// 4) 足迹活动监测在状态页可见时启动、授权后接续、小时步数与放下手机映射。
@MainActor
final class MistFeedbackR2Tests: XCTestCase {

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

    // MARK: - 今天页名句极简

    func testTodayQuoteHidesHeaderLibraryAndChangeButtons() throws {
        let home = try codeOnly("GameMate/Views/MistHomeView.swift")
        for banned in ["醍醐灌顶", "名句文库", "换一句", "quoteOffset", "changeQuote", "QuoteLibraryView()"] {
            XCTAssertFalse(home.contains(banned), "今天页名句区不应再出现 \(banned)")
        }
        XCTAssertTrue(home.contains("DailyPassages.passage()"), "名句仍来自按日自动更换的 DailyPassages.passage()")
        XCTAssertTrue(home.contains("Text(passage.text)"))
        XCTAssertTrue(home.contains("Text(passage.source)"))
        XCTAssertFalse(home.contains("case library"))
    }

    func testDailyQuoteKeepsAutoCadence() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let morning = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 9)))
        let lateMorning = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 11, minute: 59)))
        let afternoon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12, minute: 1)))
        let noon = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12)))

        let a = DailyPassages.passage(now: morning, calendar: calendar)
        let b = DailyPassages.passage(now: lateMorning, calendar: calendar)
        let c = DailyPassages.passage(now: afternoon, calendar: calendar)
        XCTAssertEqual(a.text, b.text, "同一时段内名句保持不变")
        XCTAssertNotEqual(a.text, c.text, "中午 12 点按原有节奏自动换句")
        XCTAssertEqual(DailyPassages.nextChange(now: morning, calendar: calendar), noon)
    }

    // MARK: - 探索页搜索和阅读分段

    func testDiscoverPageSearchesArticlesAndPreservesSourceFilters() throws {
        let discover = try codeOnly("GameMate/Views/DiscoverView.swift")
        for item in ["搜索文章和主题", "text: $query", "searchResults(term)", "清除搜索",
                     "ReadingShelf.allCases", "case .following:", "case .saved:", "sourceTabs",
                     "DiscoverSource.allCases", "今日推荐", "换一批", "简报", "MistArticleSheet"] {
            XCTAssertTrue(discover.contains(item), "缺少阅读入口 " + item)
        }

        for removed in ["MistGitHubCard", "hotZhihu", "featuredShelf", "WhaleCover(index:"] {
            XCTAssertFalse(discover.contains(removed))
        }
        XCTAssertTrue(discover.contains("ArticlePhoto(url: item.imageURL"))
        let home = try codeOnly("GameMate/Views/MistHomeView.swift")
        let start = try XCTUnwrap(home.range(of: "private var briefingCard:"))
        let end = try XCTUnwrap(home.range(of: "private var quoteHero:"))
        let briefing = home[start.lowerBound..<end.lowerBound]
        XCTAssertFalse(briefing.contains("WhaleCover("))
        XCTAssertTrue(briefing.contains("WhaleBriefingActions("))
        let search = try codeOnly("GameMate/Views/DiscoverSearch.swift")
        XCTAssertFalse(search.contains("DiscoverSearchField"))
        XCTAssertFalse(search.contains("magnifyingglass"))
        XCTAssertFalse(search.contains("TextField"))
    }

    // MARK: - 鲸对话行映射

    private func message(_ role: ChatMessage.Role, _ text: String, id: UUID = UUID()) -> ChatMessage {
        ChatMessage(id: id, role: role, parts: [.text(text)])
    }

    func testChatRowsShowsThinkingPlaceholderEvenAfterAssistantMessage() {
        let pending = UUID()
        let date = Date()
        let previousAssistant = message(.assistant, "上一轮回答")
        let history = [message(.user, "第一问"), previousAssistant]

        // 发送刚开始：上一条是 assistant，仍应出现同 id 的思考占位行
        let thinkingRows = ChatStreamRowBuilder.rows(
            messages: history,
            isThinking: true,
            streamingText: "",
            pendingAssistantID: pending,
            pendingAssistantBaseCount: history.count,
            pendingAssistantDate: date,
            regeneratingMessageID: nil,
            continuingMessageID: nil,
            isDemo: false
        )
        XCTAssertEqual(thinkingRows.count, history.count + 1)
        XCTAssertEqual(thinkingRows.last?.id, pending)
        XCTAssertEqual(thinkingRows.last?.isStreaming, true)
        XCTAssertEqual(thinkingRows.last?.streamingText, "")

        // 用户消息已落库：占位行仍只有一条，id 不变
        let withUser = history + [message(.user, "第二问")]
        let streamingRows = ChatStreamRowBuilder.rows(
            messages: withUser,
            isThinking: true,
            streamingText: "你好",
            pendingAssistantID: pending,
            pendingAssistantBaseCount: history.count,
            pendingAssistantDate: date,
            regeneratingMessageID: nil,
            continuingMessageID: nil,
            isDemo: false
        )
        XCTAssertEqual(streamingRows.filter { $0.id == pending }.count, 1)
        XCTAssertEqual(streamingRows.last?.id, pending)
        XCTAssertEqual(streamingRows.last?.isStreaming, true)
        XCTAssertEqual(streamingRows.last?.streamingText, "你好")

        // 流式文字增长：同一 pending id 持续更新文本
        let grownRows = ChatStreamRowBuilder.rows(
            messages: withUser,
            isThinking: true,
            streamingText: "你好，这是完整回答",
            pendingAssistantID: pending,
            pendingAssistantBaseCount: history.count,
            pendingAssistantDate: date,
            regeneratingMessageID: nil,
            continuingMessageID: nil,
            isDemo: false
        )
        XCTAssertEqual(grownRows.last?.id, pending)
        XCTAssertEqual(grownRows.last?.streamingText, "你好，这是完整回答")
    }

    func testChatRowsKeepsSameIDWhenStreamingFinalizes() {
        let pending = UUID()
        let date = Date()
        let base = [message(.user, "问"), message(.assistant, "旧答")]
        let finalAssistant = message(.assistant, "完整回答")
        let messages = base + [message(.user, "新问"), finalAssistant]

        let rows = ChatStreamRowBuilder.rows(
            messages: messages,
            isThinking: false,
            streamingText: "",
            pendingAssistantID: pending,
            pendingAssistantBaseCount: base.count,
            pendingAssistantDate: date,
            regeneratingMessageID: nil,
            continuingMessageID: nil,
            isDemo: false
        )
        XCTAssertEqual(rows.count, messages.count, "定稿后不再补占位行")
        let finalRow = rows[base.count + 1]
        XCTAssertEqual(finalRow.id, pending, "流式与定稿共用同一行身份，气泡不窜动")
        XCTAssertEqual(finalRow.message.id, finalAssistant.id)
        XCTAssertFalse(finalRow.isStreaming)
        XCTAssertEqual(finalRow.message.text, "完整回答")
        XCTAssertEqual(finalRow.streamingText, "")
    }

    func testChatRowsRegenerateAndContinueStayOnOriginalMessage() {
        let assistantID = UUID()
        let original = message(.assistant, "旧回答", id: assistantID)
        let user = message(.user, "问")
        let date = Date()

        let regenerating = ChatStreamRowBuilder.rows(
            messages: [user, original],
            isThinking: true,
            streamingText: "新回答",
            pendingAssistantID: nil,
            pendingAssistantBaseCount: nil,
            pendingAssistantDate: date,
            regeneratingMessageID: assistantID,
            continuingMessageID: nil,
            isDemo: false
        )
        XCTAssertEqual(regenerating.count, 2)
        XCTAssertEqual(regenerating[1].id, assistantID)
        XCTAssertTrue(regenerating[1].isStreaming)
        XCTAssertEqual(regenerating[1].streamingText, "新回答")

        let interrupted = message(.assistant, "半截", id: assistantID)
        let continuing = ChatStreamRowBuilder.rows(
            messages: [user, interrupted],
            isThinking: true,
            streamingText: "半截后面接着写",
            pendingAssistantID: nil,
            pendingAssistantBaseCount: nil,
            pendingAssistantDate: date,
            regeneratingMessageID: nil,
            continuingMessageID: assistantID,
            isDemo: false
        )
        XCTAssertEqual(continuing[1].id, assistantID)
        XCTAssertTrue(continuing[1].isStreaming)
        XCTAssertEqual(continuing[1].streamingText, "半截后面接着写")

        let final = message(.assistant, "半截后面接着写完了", id: assistantID)
        let done = ChatStreamRowBuilder.rows(
            messages: [user, final],
            isThinking: false,
            streamingText: "",
            pendingAssistantID: nil,
            pendingAssistantBaseCount: nil,
            pendingAssistantDate: date,
            regeneratingMessageID: nil,
            continuingMessageID: nil,
            isDemo: false
        )
        XCTAssertEqual(done[1].id, assistantID)
        XCTAssertFalse(done[1].isStreaming)
        XCTAssertEqual(done[1].message.text, "半截后面接着写完了")
    }

    func testChatRowsDemoModeNeverStreams() {
        let pending = UUID()
        let rows = ChatStreamRowBuilder.rows(
            messages: [message(.user, "演示")],
            isThinking: true,
            streamingText: "演示流式",
            pendingAssistantID: pending,
            pendingAssistantBaseCount: 1,
            pendingAssistantDate: Date(),
            regeneratingMessageID: nil,
            continuingMessageID: nil,
            isDemo: true
        )
        XCTAssertEqual(rows.count, 1)
        XCTAssertFalse(rows[0].isStreaming)
        XCTAssertEqual(rows[0].streamingText, "")
    }

    /// 同一行（同一 Coordinator）文本增长 / 定稿换文时必须重新排版，不能返回旧缓存
    func testSelectableMessageTextRerendersWhenTextChanges() {
        let coordinator = SelectableMessageText.Coordinator(openURL: OpenURLAction { _ in .handled })
        let font = UIFont.systemFont(ofSize: 15.5)
        func make(_ text: String) -> SelectableMessageText {
            SelectableMessageText(
                text: text,
                textColor: .black,
                linkColor: .blue,
                maxWidth: 300,
                rendersMarkdown: true,
                font: font,
                lineSpacing: 6,
                isInteractive: false
            )
        }

        let first = make("第一段").attributed(coordinator: coordinator)
        XCTAssertTrue(first.string.contains("第一段"))

        let second = make("第一段继续长出来").attributed(coordinator: coordinator)
        XCTAssertTrue(second.string.contains("继续长出来"), "文本增长后必须拿到新排版")
        XCTAssertNotEqual(first, second)

        let finalized = make("最终完整回答，没有光标。").attributed(coordinator: coordinator)
        XCTAssertTrue(finalized.string.contains("最终完整回答"))
        XCTAssertFalse(finalized.string.contains("继续长出来"))

        let cached = make("最终完整回答，没有光标。").attributed(coordinator: coordinator)
        XCTAssertEqual(cached.string, finalized.string)
        XCTAssertEqual(coordinator.cachedAttributedText, "最终完整回答，没有光标。")
    }

    // MARK: - 足迹数据链路

    func testFootprintStatusPageStartsMonitoringAndRefreshesClock() throws {
        let notes = try codeOnly("GameMate/Views/NotesView.swift")
        XCTAssertTrue(notes.contains("statusMonitoringVisible"), "状态页可见性驱动活动监测")
        XCTAssertTrue(notes.contains("activity.start()"))
        XCTAssertTrue(notes.contains("activity.requestAuthorization()"))
        XCTAssertTrue(notes.contains("activity.stop()"))
        XCTAssertTrue(notes.contains("ScreenshotMode.isScreenshotRun"), "截图/自动化流程不触碰真实传感器")
        XCTAssertTrue(notes.contains("usage.awayFromPhoneSeconds(at: clock)"), "放下手机按半分钟时钟刷新")
        XCTAssertTrue(notes.contains("clock = Date()"))

        let service = try codeOnly("GameMate/Services/ActivityMonitorService.swift")
        XCTAssertTrue(service.contains("Task { await loadTodayHistory() }"))
        XCTAssertTrue(service.contains("guard started else { return }"), "未启动时 stop 不触碰 CoreMotion")
        XCTAssertTrue(service.contains("queryHourlySteps"))
        XCTAssertTrue(service.contains("mergingStepCounts"))
        XCTAssertTrue(service.contains("beginPedometer()"), "授权通过后接上计步")
    }

    func testHourlyStepsMappingFeedsChart() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let day = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 0)))
        let now = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 17, hour: 12, minute: 30)))
        let hour9 = try XCTUnwrap(calendar.date(byAdding: .hour, value: 9, to: day))

        let segments = [
            ActivitySegment(start: hour9, end: hour9.addingTimeInterval(1800), kind: .walking)
        ]
        let hourly = ActivityMonitorService.hourly(from: segments, day: day, calendar: calendar)
        XCTAssertEqual(hourly.first { $0.hour == 9 }?.kind, .walking)

        let merged = ActivityMonitorService.mergingStepCounts([9: 420, 10: 80], into: hourly)
        XCTAssertEqual(merged.first { $0.hour == 9 }?.steps, 420)
        XCTAssertEqual(merged.first { $0.hour == 9 }?.kind, .walking)
        XCTAssertEqual(merged.first { $0.hour == 10 }?.steps, 80)

        let fromSteps = ActivityMonitorService.hourlyFromSteps([9: 420, 10: 80], day: day, calendar: calendar, now: now)
        XCTAssertEqual(fromSteps.first { $0.hour == 9 }?.steps, 420)
        XCTAssertEqual(fromSteps.first { $0.hour == 11 }?.steps, 0)
        XCTAssertEqual(fromSteps.last?.hour, 12)
    }

    func testAwayFromPhoneSecondsMapping() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(AppUsageTracker.awaySeconds(since: nil, at: now), 0)
        XCTAssertEqual(AppUsageTracker.awaySeconds(since: now.addingTimeInterval(-23 * 60), at: now), 23 * 60, accuracy: 0.5)
        XCTAssertEqual(AppUsageTracker.awaySeconds(since: now.addingTimeInterval(60), at: now), 0)
        XCTAssertEqual(AppUsageTracker.awaySeconds(since: now.addingTimeInterval(-13 * 3600), at: now), 12 * 3600, accuracy: 0.5)
    }
}
