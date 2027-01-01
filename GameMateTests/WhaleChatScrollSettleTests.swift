import XCTest
@testable import GameMate

/// T03 契约：
/// 1) jumpToBottom 拆 40ms 首滚与 300ms 落定补滚两路 Task；
/// 2) 结构性事件 settle: true，流式 150ms tick 默认 false，互不取消；
/// 3) 离页取消全部在途贴底任务；
/// 4) 严禁裁剪 AssistantViewModel.messages 内存数组（ChatStreamRowBuilder 用绝对下标）。
@MainActor
final class WhaleChatScrollSettleTests: XCTestCase {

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

    func testDualScrollTasksAndGenerationGuard() throws {
        let assistant = try codeOnly("GameMate/Views/AssistantView.swift")
        XCTAssertTrue(assistant.contains("@State private var bottomScrollTask: Task<Void, Never>?"))
        XCTAssertTrue(assistant.contains("@State private var bottomSettleTask: Task<Void, Never>?"))
        XCTAssertTrue(assistant.contains("@State private var bottomSettleGeneration: UInt64 = 0"))

        let jump = try slice(
            assistant,
            from: "private func jumpToBottom(_ proxy: ScrollViewProxy)",
            to: "private func timeText"
        )
        XCTAssertTrue(jump.contains("bottomScrollTask?.cancel()"))
        XCTAssertTrue(jump.contains("bottomSettleTask?.cancel()"))
        XCTAssertTrue(jump.contains("40_000_000"), "40ms 首滚")
        XCTAssertTrue(jump.contains("300_000_000"), "300ms 落定补滚")
        XCTAssertTrue(jump.contains("guard !Task.isCancelled, bottomSettleGeneration == generation"))
        XCTAssertTrue(jump.contains("private func cancelBottomScroll()"))

        let disappear = try slice(assistant, from: ".onDisappear {", to: ".onChange(of: sheet?.id)")
        XCTAssertTrue(disappear.contains("cancelBottomScroll()"))
    }

    func testStructuralEventsSettleAndStreamingTickDoesNot() throws {
        let assistant = try codeOnly("GameMate/Views/AssistantView.swift")
        XCTAssertEqual(
            assistant.components(separatedBy: "jumpToBottom(proxy, settle: true)").count - 1,
            5,
            "messages.count / isThinking / activeConversationID / scenePhase / .task 共 5 处结构性事件"
        )

        let streaming = try slice(
            assistant,
            from: ".onChange(of: model.streamingText)",
            to: ".onChange(of: model.activeConversationID)"
        )
        XCTAssertTrue(streaming.contains("jumpToBottom(proxy)"))
        XCTAssertFalse(streaming.contains("settle: true"), "流式 tick 不得派发 300ms 落定补滚")
        XCTAssertFalse(streaming.contains("proxy.scrollTo("), "不得同步 scrollTo")
    }

    func testMemoryMessagesMustNotBeTrimmedForStreamingIndex() throws {
        let rows = try codeOnly("GameMate/Core/ChatStreamRows.swift")
        XCTAssertTrue(rows.contains("let pendingIndex = pendingAssistantBaseCount.map { $0 + 1 }"))

        let viewModel = try codeOnly("GameMate/Services/AssistantViewModel.swift")
        for banned in [
            "messages = Array(messages.suffix",
            "messages = Array(self.messages.prefix",
            "messages.removeFirst(",
            "messages = messages.suffix"
        ] {
            XCTAssertFalse(viewModel.contains(banned), "禁止裁剪内存 messages：\(banned) 会破坏流式绝对下标")
        }
    }
}
