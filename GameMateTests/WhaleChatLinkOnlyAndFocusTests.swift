import XCTest
import SwiftUI
import UIKit
@testable import GameMate

/// T02 / T04 契约：
/// 1) MarkdownBlockParser.parse 为 64 条上限 + NSLock 纯函数缓存；
/// 2) isInteractive 与 allowsLinkInteraction 正交，LinkAwareTextView 只放行链接触摸；
/// 3) 微信式气泡接线 onQuote 但不启用 .contextMenu。
@MainActor
final class WhaleChatLinkOnlyAndFocusTests: XCTestCase {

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

    func testParseCacheIsBoundedAndPure() throws {
        let parser = try codeOnly("GameMate/Core/MarkdownBlock.swift")
        XCTAssertTrue(parser.contains("private static let cacheLimit = 64"))
        XCTAssertTrue(parser.contains("private static let cacheLock = NSLock()"))
        XCTAssertTrue(parser.contains("static func parseUncached(_ text: String) -> [MarkdownBlock]"))

        let sample = """
        开头 **加粗** 和 [链接](https://example.com)

        ```swift
        let a = 1
        ```

        | k | v |
        | --- | --- |
        | a | 1 |
        """
        XCTAssertEqual(MarkdownBlockParser.parse(sample), MarkdownBlockParser.parseUncached(sample))
        XCTAssertTrue(MarkdownBlockParser.parse(sample).count >= 3)

        // 超过上限后缓存仍正常工作，不吞字
        for index in 0..<80 {
            let text = "第 \(index) 段\n\n```swift\nlet x = \(index)\n```"
            XCTAssertEqual(MarkdownBlockParser.parse(text), MarkdownBlockParser.parseUncached(text))
        }
        XCTAssertEqual(MarkdownBlockParser.parse(sample), MarkdownBlockParser.parseUncached(sample))
    }

    func testLinkAwareTextViewHitTestAndInteractionGuard() throws {
        let selectable = try codeOnly("GameMate/Views/SelectableMessageText.swift")
        for token in [
            "final class LinkAwareTextView: UITextView",
            "var linkOnlyMode: Bool = true",
            "override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView?",
            "override var canBecomeFirstResponder: Bool",
            "linkOnlyMode ? false : super.canBecomeFirstResponder",
            "layoutManager.glyphIndex(for: containerPoint, in: textContainer)",
            "characterIndexForGlyph(at: glyphIndex)",
            "attr.attribute(.link, at: candidate, effectiveRange: nil) as? URL",
            "guard interaction == .invokeDefaultAction else { return false }"
        ] {
            XCTAssertTrue(selectable.contains(token), "缺少链接命中/交互守卫：\(token)")
        }
        XCTAssertTrue(selectable.contains("private var linkOnlyMode: Bool { !isInteractive && allowsLinkInteraction }"))
        XCTAssertTrue(selectable.contains("var allowsLinkInteraction: Bool = true"))
        XCTAssertTrue(selectable.contains("view.isSelectable = isInteractive"))
        XCTAssertTrue(selectable.contains("view.isUserInteractionEnabled = wantsLinkInteraction"))
        XCTAssertTrue(selectable.contains("view.dataDetectorTypes = wantsLinkInteraction ? [.link] : []"))
    }

    func testBubbleContentPassesLinkFlagAndKeepsContextMenuGated() throws {
        let bubble = try codeOnly("GameMate/Views/MarkdownBubbleContent.swift")
        XCTAssertTrue(bubble.contains("var allowsLinkInteraction: Bool = true"))
        XCTAssertTrue(bubble.contains("allowsLinkInteraction: allowsLinkInteraction"))
        XCTAssertTrue(bubble.contains("if isInteractive {"), ".contextMenu 仍由 isInteractive 控制")

        let assistant = try codeOnly("GameMate/Views/AssistantView.swift")
        let bubbleView = assistant.slice(from: "private func bubbleView(_ row: ChatRow)", to: "@ViewBuilder")
        XCTAssertTrue(bubbleView.contains("isInteractive: false"))
        XCTAssertTrue(bubbleView.contains("allowsLinkInteraction: !isUser && !row.isStreaming"))
        XCTAssertTrue(bubbleView.contains("onQuote: startQuote"), "接线但不启用菜单")

        // BriefingDetailView 默认行为不变
        let briefing = try codeOnly("GameMate/Views/Briefing/BriefingDetailView.swift")
        XCTAssertTrue(briefing.contains("MarkdownBubbleContent("))
        XCTAssertFalse(briefing.contains("allowsLinkInteraction:"), "简报页沿用默认 true")
    }
}

private extension String {
    func slice(from start: String, to end: String) -> String {
        let startRange = range(of: start)!
        let endRange = range(of: end, range: startRange.upperBound..<endIndex)!
        return String(self[startRange.lowerBound..<endRange.lowerBound])
    }
}
