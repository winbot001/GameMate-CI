import XCTest
import SwiftUI
@testable import GameMate

/// T01 / T05 契约：
/// 1) 发送可用性的唯一真源在 ChatComposerBar.canSend，AssistantView.body 不再订阅 draft.text；
/// 2) 语音入口由 voiceEntryReady 单一开关驱动，空态大按钮与输入栏按钮共用；
/// 3) GrowingTextView 异步聚焦带 focusToken 代次校验。
@MainActor
final class WhaleChatDraftIsolationTests: XCTestCase {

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

    func testCanSendIsSingleTruthSourceWithExactSemantics() {
        let draft = ChatDraft()
        XCTAssertFalse(
            ChatComposerBar.canSend(draft: draft, hasKey: true, cloudChatAvailable: false, busy: false),
            "空草稿不能发送"
        )
        draft.text = "  你好  "
        XCTAssertTrue(
            ChatComposerBar.canSend(draft: draft, hasKey: true, cloudChatAvailable: false, busy: false)
        )
        XCTAssertFalse(
            ChatComposerBar.canSend(draft: draft, hasKey: true, cloudChatAvailable: false, busy: true),
            "生成中不能发送"
        )
        XCTAssertTrue(
            ChatComposerBar.canSend(draft: draft, hasKey: false, cloudChatAvailable: true, busy: false),
            "仅云端可用时纯文本可发送（云端走纯文本通道，无附件即可）"
        )

        draft.text = ""
        XCTAssertFalse(
            ChatComposerBar.canSend(draft: draft, hasKey: false, cloudChatAvailable: true, busy: false),
            "云端可用但草稿为空（无文本、无附件）仍不可发送"
        )
        XCTAssertFalse(
            ChatComposerBar.canSend(draft: draft, hasKey: true, cloudChatAvailable: false, busy: false),
            "空草稿且无附件仍不可发送"
        )
    }

    func testAssistantViewBodyDoesNotSubscribeToDraftText() throws {
        let assistant = try codeOnly("GameMate/Views/AssistantView.swift")
        let composer = try codeOnly("GameMate/Views/ChatComposerBar.swift")

        XCTAssertFalse(assistant.contains("private var canSend: Bool"))
        XCTAssertFalse(assistant.contains("configured:"))
        XCTAssertFalse(assistant.contains("canSend: canSend"))
        XCTAssertTrue(assistant.contains("ChatComposerBar.canSend("), "submitInput 必须复用静态单一真源")
        XCTAssertTrue(assistant.contains("draft: model.draft,"), "数据源仍是 model.draft")

        XCTAssertFalse(composer.contains("let configured: Bool"), "未用的 configured 必须删除")
        XCTAssertTrue(composer.contains("static func canSend("))
        XCTAssertTrue(composer.contains("let canSend = Self.canSend("), "在输入栏 body 内求值")
    }

    func testVoiceEntryReadySharedByEmptyHintAndComposer() throws {
        let assistant = try codeOnly("GameMate/Views/AssistantView.swift")
        XCTAssertTrue(assistant.contains("private var voiceEntryReady: Bool { hasKey || cloudChatAvailable }"))

        let emptyHint = try slice(assistant, from: "private var emptyHint: some View {", to: "private func welcomeAction")
        XCTAssertTrue(emptyHint.contains(".disabled(!voiceEntryReady)"))
        XCTAssertTrue(emptyHint.contains("welcomeAction(\"用语音记一篇日记\""))
        XCTAssertTrue(emptyHint.contains("Text(voiceEntryReady ? \"待办和日记可以一起安排。\""))

        let inputBar = try slice(assistant, from: "ChatComposerBar(", to: "private var retryTarget")
        XCTAssertTrue(inputBar.contains("sheet = voiceEntryReady ? .voice : .settings"))
    }

    func testGrowingTextViewHasFocusTokenGuard() throws {
        let growing = try codeOnly("GameMate/Core/GrowingTextView.swift")
        XCTAssertTrue(growing.contains("var focusToken: UInt64 = 0"))
        XCTAssertTrue(growing.contains("let wantsFocus = isFocused && isEditable"))
        XCTAssertTrue(growing.contains("guard context.coordinator.focusToken == token"))
        XCTAssertTrue(growing.contains("context.coordinator.parent.isFocused"))
        XCTAssertTrue(growing.contains("context.coordinator.parent.isEditable"))
        XCTAssertTrue(growing.contains("view.resignFirstResponder()"))
    }
}
