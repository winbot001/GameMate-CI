import XCTest
@testable import GameMate

final class GameMateDeepLinkTests: XCTestCase {
    func testPrimaryRoutes() {
        XCTAssertEqual(GameMateDeepLink.route(for: GameMateDeepLink.actionsURL), .actions)
        XCTAssertEqual(GameMateDeepLink.route(for: URL(string: "gamemate://today")!), .today)
        XCTAssertEqual(GameMateDeepLink.route(for: URL(string: "gamemate://ask")!), .ask(prompt: nil))
        XCTAssertEqual(GameMateDeepLink.route(for: URL(string: "gamemate://capture")!), .capture)
        XCTAssertEqual(GameMateDeepLink.route(for: URL(string: "gamemate://footprint")!), .footprint)
        XCTAssertEqual(GameMateDeepLink.route(for: URL(string: "gamemate://ritual")!), .ritual)
    }

    func testMemoryRoute() {
        XCTAssertEqual(GameMateDeepLink.route(for: URL(string: "gamemate://memory")!), .memory)
        XCTAssertEqual(GameMateDeepLink.route(for: GameMateDeepLink.memoryURL), .memory)
    }

    func testLiveActivityRoutes() {
        XCTAssertEqual(GameMateDeepLink.route(for: GameMateDeepLink.completeOneThingURL), .completeOneThing)
        XCTAssertEqual(GameMateDeepLink.route(for: GameMateDeepLink.endFocusURL), .endFocus)
    }

    func testAskPromptIsDecoded() throws {
        let url = try XCTUnwrap(URL(string: "gamemate://ask?prompt=%E4%BB%8A%E5%A4%A9%E5%85%88%E5%81%9A%E5%93%AA%E4%BB%B6"))
        XCTAssertEqual(GameMateDeepLink.route(for: url), .ask(prompt: "今天先做哪件"))
    }

    func testAskWithoutPromptOnlyOpensSheet() {
        XCTAssertEqual(GameMateDeepLink.route(for: URL(string: "gamemate://ask?prompt=")!), .ask(prompt: nil))
        XCTAssertEqual(GameMateDeepLink.route(for: URL(string: "gamemate://ask?other=1")!), .ask(prompt: nil))
    }

    func testSchemeIsCaseInsensitive() {
        XCTAssertEqual(GameMateDeepLink.route(for: URL(string: "GameMate://Today")!), .today)
    }

    func testUnknownOrForeignLinksAreRejected() {
        XCTAssertNil(GameMateDeepLink.route(for: URL(string: "https://example.com/today")!))
        XCTAssertNil(URL(string: "gamemate://unknown").flatMap { GameMateDeepLink.route(for: $0) })
        XCTAssertNil(URL(string: "gamemate://").flatMap { GameMateDeepLink.route(for: $0) })
    }

    // MARK: - 路由到 AppRouter

    @MainActor
    func testRouterRoutesFootprintActionsAndToday() {
        let router = AppRouter.shared
        router.tab = .discover

        XCTAssertTrue(router.handle(URL(string: "gamemate://footprint")!))
        XCTAssertEqual(router.tab, .notes)

        router.select(.whale)
        XCTAssertTrue(router.handle(GameMateDeepLink.actionsURL))
        XCTAssertFalse(router.askPresented)
        XCTAssertEqual(router.activeTab, .actions)

        XCTAssertTrue(router.handle(URL(string: "gamemate://today")!))
        XCTAssertEqual(router.tab, .home)
    }

    @MainActor
    func testRouterMemoryOpensCenter() {
        let router = AppRouter.shared
        router.tab = .discover
        router.pendingMemoryOpen = false

        XCTAssertTrue(router.handle(URL(string: "gamemate://memory")!))
        XCTAssertEqual(router.tab, .home)
        XCTAssertTrue(router.pendingMemoryOpen)

        router.pendingMemoryOpen = false
    }

    @MainActor
    func testRouterAskOpensWithPrompt() {
        let router = AppRouter.shared
        router.closeAsk()
        router.tab = .discover

        XCTAssertTrue(router.handle(URL(string: "gamemate://ask?prompt=%E5%86%99%E5%91%A8%E6%8A%A5")!))
        XCTAssertEqual(router.tab, .home)
        XCTAssertTrue(router.askPresented)
        XCTAssertEqual(router.pendingAskSeed?.prompt, "写周报")
        XCTAssertEqual(router.pendingAskSeed?.autoSend, false)
        router.closeAsk()
    }

    @MainActor
    func testRouterCaptureAndLegacyDeepLinksFallBackSafely() {
        let router = AppRouter.shared
        router.pendingLightRecordOpen = false
        router.tab = .discover

        XCTAssertTrue(router.handle(URL(string: "gamemate://capture")!))
        XCTAssertEqual(router.tab, .home)
        XCTAssertTrue(router.pendingLightRecordOpen)
        router.pendingLightRecordOpen = false

        router.tab = .discover
        XCTAssertTrue(router.handle(URL(string: "gamemate://ritual")!))
        XCTAssertEqual(router.tab, .home)

        router.tab = .discover
        XCTAssertTrue(router.handle(GameMateDeepLink.completeOneThingURL))
        XCTAssertEqual(router.tab, .home)

        router.tab = .discover
        XCTAssertTrue(router.handle(GameMateDeepLink.endFocusURL))
        XCTAssertEqual(router.tab, .home)

        router.tab = .discover
        XCTAssertTrue(router.handle(URL(string: "gamemate://memory")!))
        XCTAssertEqual(router.tab, .home)
        XCTAssertTrue(router.pendingMemoryOpen)
        router.pendingMemoryOpen = false
    }

    @MainActor
    func testRouterRejectsForeignLinkWithoutChangingTab() {
        let router = AppRouter.shared
        router.tab = .discover
        XCTAssertFalse(router.handle(URL(string: "https://example.com")!))
        XCTAssertEqual(router.tab, .discover)
    }

    // MARK: - 统一动作深链

    func testActionRouteKeepsExactID() {
        XCTAssertEqual(
            GameMateDeepLink.route(for: URL(string: "gamemate://action/action.focus25")!),
            .action(id: "action.focus25")
        )
        XCTAssertEqual(
            GameMateDeepLink.route(for: URL(string: "gamemate://action/skill.custom.ABC-123")!),
            .action(id: "skill.custom.ABC-123")
        )
        XCTAssertEqual(
            GameMateDeepLink.actionURL(id: "action.focus25").flatMap { GameMateDeepLink.route(for: $0) },
            .action(id: "action.focus25")
        )
    }

    func testActionRouteRequiresID() {
        XCTAssertNil(GameMateDeepLink.route(for: URL(string: "gamemate://action")!))
        XCTAssertNil(GameMateDeepLink.route(for: URL(string: "gamemate://action/")!))
    }

    @MainActor
    func testRouterDispatchesActionLinks() {
        let router = AppRouter.shared
        router.tab = .discover

        XCTAssertTrue(router.handle(URL(string: "gamemate://action/action.openFootprint")!))
        XCTAssertEqual(router.tab, .notes)

        XCTAssertTrue(router.handle(URL(string: "gamemate://action/action.openToday")!))
        XCTAssertEqual(router.tab, .home)
    }

    @MainActor
    func testRouterQuickNoteActionOpensLightRecord() {
        let router = AppRouter.shared
        router.pendingLightRecordOpen = false
        router.tab = .discover

        XCTAssertTrue(router.handle(URL(string: "gamemate://action/action.quickNote")!))
        XCTAssertEqual(router.tab, .home)
        XCTAssertTrue(router.pendingLightRecordOpen)

        router.pendingLightRecordOpen = false
    }

    @MainActor
    func testRouterUnknownActionIsNoop() {
        let router = AppRouter.shared
        router.tab = .notes

        XCTAssertTrue(router.handle(URL(string: "gamemate://action/action.unknown")!))
        XCTAssertEqual(router.tab, .notes)
    }
}
