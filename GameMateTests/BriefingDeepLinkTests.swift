import XCTest
@testable import GameMate

/// Phase 3 的两条新深链：`gamemate://inbox` 与 `gamemate://knowledge?id=…`。
final class BriefingDeepLinkTests: XCTestCase {

    // MARK: - 解析

    func testInboxRouteIsParsed() {
        XCTAssertEqual(GameMateDeepLink.route(for: GameMateDeepLink.inboxURL), .inbox)
        XCTAssertEqual(
            GameMateDeepLink.route(for: URL(string: "gamemate://inbox")!),
            .inbox
        )
        XCTAssertEqual(
            GameMateDeepLink.route(for: URL(string: "gamemate:inbox")!),
            .inbox,
            "path 形式的深链也要认"
        )
    }

    func testInboxURLIsTheDocumentedOne() {
        XCTAssertEqual(GameMateDeepLink.inboxURL.absoluteString, "gamemate://inbox")
    }

    func testKnowledgeRouteCarriesDocumentID() {
        XCTAssertEqual(
            GameMateDeepLink.route(for: URL(string: "gamemate://knowledge?id=ABC-123")!),
            .knowledge(documentID: "ABC-123")
        )
        XCTAssertEqual(
            GameMateDeepLink.route(for: URL(string: "gamemate://knowledge")!),
            .knowledge(documentID: nil)
        )
        XCTAssertEqual(
            GameMateDeepLink.route(for: URL(string: "gamemate://knowledge?id=")!),
            .knowledge(documentID: nil)
        )
    }

    func testKnowledgeURLBuilderRoundTrips() {
        let url = GameMateDeepLink.knowledgeURL(documentID: "doc-1")
        XCTAssertEqual(GameMateDeepLink.route(for: url), .knowledge(documentID: "doc-1"))
        XCTAssertEqual(
            GameMateDeepLink.route(for: GameMateDeepLink.knowledgeURL()),
            .knowledge(documentID: nil)
        )
    }

    func testUnknownDeepLinkStillRejected() {
        XCTAssertNil(GameMateDeepLink.route(for: URL(string: "gamemate://inboxx")!))
        XCTAssertNil(GameMateDeepLink.route(for: URL(string: "https://example.com/inbox")!))
    }

    // MARK: - 路由到 AppRouter

    @MainActor
    func testRouterOpensInboxFlag() {
        let router = AppRouter.shared
        router.pendingBriefingOpen = false
        router.tab = .discover

        XCTAssertTrue(router.handle(GameMateDeepLink.inboxURL))
        XCTAssertTrue(router.pendingBriefingOpen)
        XCTAssertEqual(router.tab, .home)

        router.pendingBriefingOpen = false
    }

    @MainActor
    func testRouterOpensKnowledgeWithDocumentID() {
        let router = AppRouter.shared
        router.pendingKnowledgeOpen = false
        router.pendingKnowledgeDocumentID = nil

        XCTAssertTrue(router.handle(GameMateDeepLink.knowledgeURL(documentID: "doc-9")))
        XCTAssertTrue(router.pendingKnowledgeOpen)
        XCTAssertEqual(router.pendingKnowledgeDocumentID, "doc-9")

        router.pendingKnowledgeOpen = false
        router.pendingKnowledgeDocumentID = nil
    }

    @MainActor
    func testRouterHelperMethodsSetFlags() {
        let router = AppRouter.shared
        router.pendingKnowledgeOpen = false
        router.pendingBriefingOpen = false

        router.openKnowledgeBase()
        XCTAssertTrue(router.pendingKnowledgeOpen)
        XCTAssertNil(router.pendingKnowledgeDocumentID)

        router.pendingKnowledgeOpen = false
        router.openBriefingInbox()
        XCTAssertTrue(router.pendingBriefingOpen)

        router.pendingBriefingOpen = false
        router.pendingKnowledgeDocumentID = nil
    }

    // MARK: - 分享扩展的「存进资料库」

    func testShareActionKeepInLibraryNeverAutoSends() {
        XCTAssertEqual(ShareAction.keepInLibrary.title, "存进资料库")
        XCTAssertFalse(ShareAction.keepInLibrary.autoSend)
        XCTAssertTrue(ShareAction.keepInLibrary.template.isEmpty, "本地写库不走模型，不该有任务模板")
        XCTAssertTrue(ShareAction.allCases.contains(.keepInLibrary))
    }

    func testSharePayloadWithKeepInLibrarySurvivesEncoding() throws {
        let payload = SharePayload(kind: .url, url: "https://example.com/a", text: "正文", action: .keepInLibrary)
        let link = SharePayloadLink.link(for: payload)
        let decoded = try XCTUnwrap(SharePayloadLink.payload(from: link))
        XCTAssertEqual(decoded.action, .keepInLibrary)
        XCTAssertEqual(decoded.url, "https://example.com/a")
    }
}