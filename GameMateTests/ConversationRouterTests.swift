import XCTest
@testable import GameMate

/// 对话入口契约：每个适配器只负责填 `AskRequest`，
/// 页面上下文统一由 `ConversationRouter` 拼装；同一组字段从不同入口进入必须一致。
final class ConversationRouterTests: XCTestCase {
    private func fullContext() -> AskContext {
        var context = AskContext(tab: "探索", pageDetail: "GitHub")
        context.itemTitle = "apple / swift-syntax"
        context.itemSubtitle = "Swift 语法库"
        context.itemURL = URL(string: "https://github.com/apple/swift-syntax")
        context.symbol = "AAPL"
        context.stockName = "Apple"
        context.todoTitle = "收尾昨晚的笔记"
        context.musicTitle = "夜航"
        context.activitySummary = "今天 8000 步"
        return context
    }

    func testDockTapBuildsFocusRequest() {
        var context = AskContext(tab: "今天", pageDetail: "自选股")
        context.symbol = "AAPL"
        context.stockName = "Apple"

        let request = AskRequest.dockTap(context: context)

        XCTAssertEqual(request.source, .dock)
        XCTAssertNil(request.prompt)
        XCTAssertFalse(request.autoSend)
        XCTAssertEqual(request.page, .home)
        XCTAssertEqual(request.pageDetail, "自选股")
        XCTAssertEqual(request.referent, AskReferent.stock(symbol: "AAPL", name: "Apple"))
        XCTAssertEqual(request.resolvedContext, context)
    }

    func testDockSuggestionKeepsPromptAndAutoSend() {
        let context = AskContext(tab: "探索", pageDetail: "资讯")
        let request = AskRequest.dockSuggestion(prompt: "  按兴趣筛一下  ", autoSend: false, context: context)

        XCTAssertEqual(request.source, .dock)
        XCTAssertEqual(request.normalizedPrompt, "按兴趣筛一下")
        XCTAssertFalse(request.autoSend)
        XCTAssertEqual(request.page, .discover)
        XCTAssertEqual(request.resolvedContext, context)
    }

    func testSiriKeepsAutoSendForNonEmptyPrompt() {
        let context = AskContext(tab: "今天")
        let request = AskRequest.siri(prompt: "  今天先做哪件  ", context: context)

        XCTAssertEqual(request.source, .siri)
        XCTAssertEqual(request.normalizedPrompt, "今天先做哪件")
        XCTAssertTrue(request.autoSend)
        XCTAssertEqual(request.resolvedContext, context)

        let empty = AskRequest.siri(prompt: "   ", context: context)
        XCTAssertNil(empty.prompt)
        XCTAssertFalse(empty.autoSend)
        XCTAssertEqual(empty.resolvedContext, context)
    }

    func testDeepLinkPromptAndDefaults() throws {
        let url = try XCTUnwrap(URL(string: "gamemate://ask?prompt=%E5%86%99%E5%91%A8%E6%8A%A5"))
        let request = try XCTUnwrap(AskRequest.deepLink(url, context: .empty))

        XCTAssertEqual(request.source, .deepLink)
        XCTAssertEqual(request.prompt, "写周报")
        XCTAssertFalse(request.autoSend)
        XCTAssertNil(request.page)
        XCTAssertNil(request.referent)
        XCTAssertNil(request.resolvedContext)
        XCTAssertEqual(request.metadata["url"], url.absoluteString)
    }

    func testDeepLinkWithoutPromptStillOpens() throws {
        let emptyPromptURL = try XCTUnwrap(URL(string: "gamemate://ask?prompt="))
        let emptyPrompt = try XCTUnwrap(AskRequest.deepLink(emptyPromptURL, context: .empty))
        XCTAssertNil(emptyPrompt.prompt)
        XCTAssertFalse(emptyPrompt.autoSend)

        let otherQueryURL = try XCTUnwrap(URL(string: "gamemate://ask?other=1"))
        let otherQuery = try XCTUnwrap(AskRequest.deepLink(otherQueryURL, context: .empty))
        XCTAssertNil(otherQuery.prompt)
        XCTAssertEqual(otherQuery.source, .deepLink)

        let foreignURL = try XCTUnwrap(URL(string: "https://example.com/ask"))
        XCTAssertNil(AskRequest.deepLink(foreignURL, context: .empty))
    }

    func testWidgetLinkMarksWidgetSource() throws {
        let widget = try XCTUnwrap(AskRequest.deepLink(GameMateDeepLink.widgetAskURL, context: .empty))
        XCTAssertEqual(widget.source, .widget)
        XCTAssertNil(widget.prompt)
        XCTAssertFalse(widget.autoSend)

        let legacy = try XCTUnwrap(AskRequest.deepLink(GameMateDeepLink.askURL, context: .empty))
        XCTAssertEqual(legacy.source, .deepLink)
    }

    func testActionEntryUsesActionSource() {
        let context = AskContext(tab: "今天", todoTitle: "收尾笔记")
        let request = AskRequest.action(prompt: "这条待办怎么安排？", autoSend: true, context: context)

        XCTAssertEqual(request.source, .action)
        XCTAssertEqual(request.normalizedPrompt, "这条待办怎么安排？")
        XCTAssertTrue(request.autoSend)
        XCTAssertEqual(request.resolvedContext, context)
    }

    func testPageEntryPreservesFullContext() {
        let context = fullContext()
        let request = AskRequest.pageEntry(prompt: nil, autoSend: false, context: context)

        XCTAssertEqual(request.source, .askLayer)
        XCTAssertEqual(request.page, .discover)
        XCTAssertEqual(request.resolvedContext, context)
        XCTAssertEqual(request.referent?.itemTitle, "apple / swift-syntax")
        XCTAssertEqual(request.referent?.stockName, "Apple")
        XCTAssertEqual(request.referent?.todoTitle, "收尾昨晚的笔记")
        XCTAssertEqual(request.referent?.musicTitle, "夜航")
        XCTAssertEqual(request.referent?.activitySummary, "今天 8000 步")
    }

    func testSameContextFromEveryEntry() {
        var context = AskContext(tab: "足迹", pageDetail: "待办")
        context.todoTitle = "收尾昨晚的笔记"
        context.musicTitle = "夜航"

        let requests = [
            AskRequest.dockSuggestion(prompt: "帮我安排", autoSend: true, context: context),
            AskRequest.siri(prompt: "帮我安排", context: context),
            AskRequest.action(prompt: "帮我安排", autoSend: true, context: context),
            AskRequest.pageEntry(prompt: "帮我安排", autoSend: true, context: context)
        ]

        XCTAssertEqual(Set(requests.map(\.source)).count, 4)
        for request in requests {
            XCTAssertEqual(request.resolvedContext, context)
        }
    }

    func testQuickSkillOnlyCarriesPrompt() {
        let seed = AskRequest.quickSkill(prompt: "拆成两步", autoSend: false)
        XCTAssertEqual(seed.source, .askLayer)
        XCTAssertEqual(seed.normalizedPrompt, "拆成两步")
        XCTAssertFalse(seed.autoSend)
        XCTAssertNil(seed.resolvedContext)
    }

    // MARK: - 落到 AppRouter

    @MainActor
    func testRouterOpenPresentsSeedAndContext() {
        let router = AppRouter.shared
        router.closeAsk()
        router.updateAskContext(.empty)

        var context = AskContext(tab: "今天", pageDetail: "自选股")
        context.symbol = "AAPL"
        context.stockName = "Apple"

        ConversationRouter.open(.dockSuggestion(prompt: " 为什么跌 ", autoSend: true, context: context))

        XCTAssertTrue(router.askPresented)
        XCTAssertEqual(router.askContext, context)
        XCTAssertEqual(router.pendingAskSeed?.prompt, "为什么跌")
        XCTAssertEqual(router.pendingAskSeed?.autoSend, true)
        XCTAssertEqual(router.pendingAskSeed?.context, context)

        router.closeAsk()
        router.updateAskContext(.empty)
    }

    @MainActor
    func testRouterNotificationKeepsExistingContext() {
        let router = AppRouter.shared
        router.closeAsk()
        let context = AskContext(tab: "今天", musicTitle: "夜航")
        router.updateAskContext(context)

        ConversationRouter.open(.notification("brief"))

        XCTAssertTrue(router.askPresented)
        XCTAssertEqual(router.askContext, context)
        XCTAssertNil(router.pendingAskSeed)

        router.closeAsk()
        router.updateAskContext(.empty)
    }

    @MainActor
    func testRouterForwardsConversationID() {
        let router = AppRouter.shared
        router.closeAsk()
        router.updateAskContext(.empty)
        let id = UUID()

        ConversationRouter.open(AskRequest(
            prompt: "接着聊",
            autoSend: true,
            source: .deepLink,
            conversationID: id
        ))

        XCTAssertTrue(router.askPresented)
        XCTAssertEqual(router.pendingAskSeed?.prompt, "接着聊")
        XCTAssertEqual(router.pendingAskSeed?.autoSend, true)
        XCTAssertEqual(router.pendingAskSeed?.conversationID, id)

        router.closeAsk()
        router.updateAskContext(.empty)
    }
}