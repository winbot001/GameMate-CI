import XCTest
import SwiftUI
import UIKit
@testable import GameMate

/// 雾光 · 鲸对话微信化与界面信息简化契约：
/// 1) 气泡零挂件，长按/点按菜单只有「复制」「朗读」；
/// 2) 微信式气泡配色与规格；
/// 3) 鲸页全屏隐藏底栏 / 迷你条；
/// 4) 探索卡片去掉四联操作行，操作收进详情 sheet；
/// 5) 足迹「你这一天」一句短摘要、无重复日期/长段旁白，只留两张数字卡；
/// 6) 今天简报卡去掉截断小字主题，改为 N 条新简报 + 角标。
@MainActor
final class MistWeChatChatContractTests: XCTestCase {

    private func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private func source(_ relativePath: String) throws -> String {
        try String(
            contentsOf: repoRoot().appendingPathComponent(relativePath),
            encoding: .utf8
        )
    }

    private func codeOnly(_ relativePath: String) throws -> String {
        try source(relativePath)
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

    private func rgb255(_ color: Color) -> (r: Int, g: Int, b: Int) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a))
        return (
            Int((r * 255).rounded()),
            Int((g * 255).rounded()),
            Int((b * 255).rounded())
        )
    }

    // MARK: - 气泡菜单只有复制 / 朗读

    func testBubbleActionsAreExactlyCopyAndRead() {
        XCTAssertEqual(ChatBubbleAction.allCases.map(\.rawValue), ["复制", "朗读"])
        XCTAssertEqual(ChatBubbleAction.copy.rawValue, "复制")
        XCTAssertEqual(ChatBubbleAction.read.rawValue, "朗读")
    }

    func testAssistantBubbleHasNoWidgetsAndOnlyTwoActionMenu() throws {
        let assistant = try codeOnly("GameMate/Views/AssistantView.swift")

        for banned in [
            "ToolTracePanel(",
            "ToolTraceLivePill(",
            "assistantActionRow",
            "traceRow",
            "messageMenu(",
            "sourceChips(",
            "InterruptedStatusBar(",
            "contextChips",
            "streamingBubble",
            "thinkingRow",
            "toolNoteRow(",
            "stepsCard",
            "回到最新"
        ] {
            XCTAssertFalse(assistant.contains(banned), "鲸对话页不应再出现 \(banned)")
        }

        // 气泡菜单由注册表驱动，只有两个动作
        XCTAssertTrue(assistant.contains("ForEach(ChatBubbleAction.allCases)"))
        XCTAssertTrue(assistant.contains("ChatBubbleMenuBar"))
        XCTAssertTrue(assistant.contains("copyBubbleText"))
        XCTAssertTrue(assistant.contains("toggleReadBubble"))
        // 顶栏：居中「鲸」+ 返回 + 电话 + ···，不再常驻模型胶囊
        XCTAssertTrue(assistant.contains("Text(\"鲸\")"))
        XCTAssertTrue(assistant.contains("chevron.left"))
        XCTAssertTrue(assistant.contains("MistCallHeaderButton {"))
        XCTAssertTrue(assistant.contains("sheet = .more"))
        XCTAssertFalse(assistant.contains("Text(currentModelLabel)"))
        // 流式与定稿共用同一行身份 / 同一条渲染管线
        XCTAssertTrue(assistant.contains("pendingAssistantID"))
        XCTAssertTrue(assistant.contains("ChatStreamRowBuilder.rows("))
        XCTAssertTrue(assistant.contains("private var chatRows"))
    }

    // MARK: - 微信式气泡规格

    func testWeChatBubbleColorsMatchPreview() {
        let lightUser = rgb255(MistChatBubbleSpec.userFill(.light))
        XCTAssertEqual([lightUser.r, lightUser.g, lightUser.b], [0x95, 0xEC, 0x69])
        let darkUser = rgb255(MistChatBubbleSpec.userFill(.dark))
        XCTAssertEqual([darkUser.r, darkUser.g, darkUser.b], [0x2F, 0x91, 0x64])

        let lightUserText = rgb255(MistChatBubbleSpec.userText(.light))
        XCTAssertEqual([lightUserText.r, lightUserText.g, lightUserText.b], [0x11, 0x21, 0x0D])
        let darkUserText = rgb255(MistChatBubbleSpec.userText(.dark))
        XCTAssertEqual([darkUserText.r, darkUserText.g, darkUserText.b], [0xF1, 0xFF, 0xF7])

        let lightAI = rgb255(MistChatBubbleSpec.assistantFill(.light))
        XCTAssertEqual([lightAI.r, lightAI.g, lightAI.b], [0xFF, 0xFF, 0xFF])
        let darkAI = rgb255(MistChatBubbleSpec.assistantFill(.dark))
        XCTAssertEqual([darkAI.r, darkAI.g, darkAI.b], [0x1B, 0x2E, 0x40])

        let lightAIText = rgb255(MistChatBubbleSpec.assistantText(.light))
        XCTAssertEqual([lightAIText.r, lightAIText.g, lightAIText.b], [0x13, 0x2B, 0x3A])
        let darkAIText = rgb255(MistChatBubbleSpec.assistantText(.dark))
        XCTAssertEqual([darkAIText.r, darkAIText.g, darkAIText.b], [0xF1, 0xF7, 0xFB])

        let lightSend = rgb255(MistChatBubbleSpec.sendFill(.light))
        XCTAssertEqual([lightSend.r, lightSend.g, lightSend.b], [0x07, 0xC1, 0x60])
        let darkSend = rgb255(MistChatBubbleSpec.sendFill(.dark))
        XCTAssertEqual([darkSend.r, darkSend.g, darkSend.b], [0x3F, 0xC2, 0x86])

        XCTAssertEqual(MistChatBubbleSpec.bubbleFontBase, 15.5)
        XCTAssertEqual(MistChatBubbleSpec.bubbleCorner, 18)
        XCTAssertEqual(MistChatBubbleSpec.bubbleTailCorner, 6)
        XCTAssertEqual(MistChatBubbleSpec.avatarSize, 34)
    }

    func testTimeDividerShowsOnFirstOrAfterFiveMinutes() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(ChatTimelineRules.shouldShowTimeDivider(previous: nil, current: base))
        XCTAssertFalse(
            ChatTimelineRules.shouldShowTimeDivider(
                previous: base,
                current: base.addingTimeInterval(299)
            )
        )
        XCTAssertTrue(
            ChatTimelineRules.shouldShowTimeDivider(
                previous: base,
                current: base.addingTimeInterval(300)
            )
        )
    }

    // MARK: - 顶栏「···」面板四项

    func testMoreSheetHasFourEntriesAndKeepsAddPanelFourEntries() throws {
        let chrome = try codeOnly("GameMate/Views/MistChatChrome.swift")
        XCTAssertEqual(chrome.components(separatedBy: "moreRow(\"").count - 1, 4, "「···」面板应严格四项")
        for label in ["历史会话", "新对话", "资料库", "对话模型与执行位置"] {
            XCTAssertTrue(chrome.contains("moreRow(\"\(label)\""), "「···」缺少 \(label)")
        }
        // 加号面板仍是原四项
        for label in ["相册", "拍照", "文件", "深度研究"] {
            XCTAssertTrue(chrome.contains("row(\"\(label)\""), "加号面板缺少 \(label)")
        }
        let assistant = try codeOnly("GameMate/Views/AssistantView.swift")
        XCTAssertTrue(assistant.contains("MistMoreSheet("))
        XCTAssertTrue(assistant.contains("case .more:"))
    }

    // MARK: - 对话页全屏隐藏底栏 / 迷你条

    func testWhalePageHidesTabBarAndMiniPlayer() throws {
        let root = try codeOnly("GameMate/App/RootView.swift")
        XCTAssertTrue(
            root.contains("if !keyboardVisible && !router.askPresented {"),
            "鲸页打开时不应显示底部 tab bar / 迷你播放条"
        )
        XCTAssertTrue(root.contains("CapsuleTabBar()"))
        XCTAssertTrue(root.contains("MiniMusicBar { showPlayer = true }"))
        XCTAssertTrue(root.contains("bottomReservedHeight: 0"))
        XCTAssertFalse(root.contains("whaleChromeHeight"))
        // 返回仍走原 tab：AssistantView 的返回调用 closeAsk()，不改 router.tab
        let assistant = try codeOnly("GameMate/Views/AssistantView.swift")
        XCTAssertTrue(assistant.contains("router.closeAsk()"))
        XCTAssertTrue(assistant.contains("chevron.left"))
    }

    // MARK: - 探索卡片

    /// r3：探索页去掉「问鲸」「存待办」；详情只保留「总结」「打开来源」，卡片点击 / GitHub 源码入口不变。
    func testExploreCardsHaveNoFourActionRowAndDetailsKeepActions() throws {
        let discover = try codeOnly("GameMate/Views/DiscoverView.swift")
        let card = try slice(discover, from: "private struct MistNewsCard", to: "private struct MistArticleSheet")
        XCTAssertFalse(card.contains("MistCardAction"), "资讯卡片不应再挂操作行")
        for label in ["打开来源", "总结", "问鲸", "存待办"] {
            XCTAssertFalse(card.contains(label), "资讯卡片不应出现「\(label)」")
        }
        XCTAssertTrue(card.contains("onOpen"))
        XCTAssertTrue(card.contains("Text(item.title)"))
        XCTAssertTrue(card.contains("Text(item.summary)"))

        let sheet = try slice(discover, from: "private struct MistArticleSheet", to: "private struct MistRankRow")
        for label in ["总结", "打开来源"] {
            XCTAssertTrue(sheet.contains("articleAction(\"\(label)\""), "详情 sheet 缺少「\(label)」")
        }
        for banned in ["问鲸", "存待办", "onAsk", "onSaveTodo"] {
            XCTAssertFalse(sheet.contains(banned), "详情 sheet 不应再出现 \(banned)")
        }
        for banned in ["问鲸", "存待办"] {
            XCTAssertFalse(discover.contains(banned), "整个探索页不应再出现「\(banned)」")
        }
        // 原有入口保留：GitHub 卡片点行进入鲸分析 + 「源码」链接
        XCTAssertTrue(discover.contains("MistCardAction(title: \"源码\""))
        XCTAssertTrue(discover.contains("onOpen: openRepo"))
    }

    // MARK: - 足迹「你这一天」

    func testFootprintDaySummaryIsShortAndDataDriven() {
        let line = FootprintDaySummary.line(
            movementText: "出门走了",
            movementMinutes: 22,
            phoneDownMinutes: 55,
            completedTodoTitle: "整理产品调研笔记"
        )
        XCTAssertEqual(line, "出门走了 22 分钟，放下手机 55 分钟，完成了「整理产品调研笔记」。")
        XCTAssertLessThanOrEqual(line.count, 40)

        let fallback = FootprintDaySummary.line(
            movementText: nil,
            movementMinutes: 0,
            phoneDownMinutes: 0,
            completedTodoTitle: nil
        )
        XCTAssertFalse(fallback.isEmpty)
        XCTAssertLessThanOrEqual(fallback.count, 30)
    }

    func testFootprintDayCardDropsRepeatDateNarrationAndExtraTiles() throws {
        let notes = try codeOnly("GameMate/Views/NotesView.swift")
        XCTAssertFalse(notes.contains("statusStoryText"), "不应再展示长段旁白")
        XCTAssertFalse(notes.contains("Text(rangeText)"), "卡片内不应重复日期行")
        XCTAssertTrue(notes.contains("statusSummaryLine"))
        XCTAssertTrue(notes.contains("FootprintDaySummary.line("))

        let metrics = try slice(notes, from: "private var statusMetrics", to: "private var statusContent")
        XCTAssertTrue(metrics.contains("运动时长"))
        XCTAssertTrue(metrics.contains("放下手机"))
        XCTAssertFalse(metrics.contains("最长专注"))
        XCTAssertFalse(metrics.contains("应用使用"))
        XCTAssertFalse(metrics.contains("今日累计"))
        XCTAssertFalse(metrics.contains("仅今日可测"))
    }

    // MARK: - 今天简报卡

    func testTodayDigestCardDropsTruncatedTopic() throws {
        let home = try codeOnly("GameMate/Views/MistHomeView.swift")
        XCTAssertFalse(home.contains("latestTopic"), "简报卡不应再放被截断的主题小字")
        XCTAssertTrue(home.contains("条新简报"))
        XCTAssertTrue(home.contains("简报收件箱"))
    }

    // MARK: - 输入栏

    func testComposerMatchesWeChatLayout() throws {
        let composer = try codeOnly("GameMate/Views/ChatComposerBar.swift")
        XCTAssertTrue(composer.contains("\"发消息…\""))
        XCTAssertTrue(composer.contains("Text(\"发送\")"))
        XCTAssertTrue(composer.contains("MistChatBubbleSpec.sendFill"))
        XCTAssertTrue(composer.contains("plus.circle"))
        XCTAssertTrue(composer.contains("\"waveform\""))
        XCTAssertTrue(composer.contains("openTools"))
        XCTAssertTrue(composer.contains("stop"))
    }
}
