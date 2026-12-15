import XCTest
@testable import GameMate

/// Phase 2 板块一：分享载荷编解码、无 App Group 时的链接兜底与长度截断。
final class SharePayloadTests: XCTestCase {

    // MARK: - 基本模型

    func testCodableRoundTripKeepsEveryField() throws {
        let payload = SharePayload(
            kind: .url,
            url: "https://github.com/apple/swift",
            text: "顺手加一段说明",
            action: .readRepo,
            imageRelativePath: "images/a.jpg"
        )
        let data = try JSONEncoder().encode(payload)
        let decoded = try JSONDecoder().decode(SharePayload.self, from: data)

        XCTAssertEqual(decoded.id, payload.id)
        XCTAssertEqual(decoded.kind, .url)
        XCTAssertEqual(decoded.url, payload.url)
        XCTAssertEqual(decoded.text, payload.text)
        XCTAssertEqual(decoded.action, .readRepo)
        XCTAssertEqual(decoded.imageRelativePath, "images/a.jpg")
    }

    func testBlankFieldsAreNormalisedToNil() {
        let payload = SharePayload(kind: .text, url: "   ", text: "\n ", action: .chat)
        XCTAssertNil(payload.url)
        XCTAssertNil(payload.text)
        XCTAssertTrue(payload.isEmpty)
    }

    func testDecodingOldPayloadWithoutOptionalKeysDoesNotThrow() throws {
        // 只有 id / kind 的老结构：其余字段必须按默认值补齐，不能整条丢掉
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","kind":"url"}"#
        let decoded = try JSONDecoder().decode(SharePayload.self, from: Data(json.utf8))

        XCTAssertEqual(decoded.kind, .url)
        XCTAssertEqual(decoded.action, .chat)
        XCTAssertNil(decoded.text)
    }

    func testUnknownKindFallsBackToText() throws {
        let json = #"{"kind":"weird","action":"unknown","text":"正文"}"#
        let decoded = try JSONDecoder().decode(SharePayload.self, from: Data(json.utf8))

        XCTAssertEqual(decoded.kind, .text)
        XCTAssertEqual(decoded.action, .chat)
        XCTAssertEqual(decoded.text, "正文")
    }

    // MARK: - 四个快捷动作

    func testActionTitlesAreTheFourDesignedOnes() {
        XCTAssertEqual(ShareAction.summarize.title, "总结要点")
        XCTAssertEqual(ShareAction.readRepo.title, "深读仓库")
        XCTAssertEqual(ShareAction.makeTodos.title, "拆成待办")
        XCTAssertEqual(ShareAction.chat.title, "带入对话")
    }

    func testOnlyChatActionStopsAtInputBox() {
        XCTAssertTrue(ShareAction.summarize.autoSend)
        XCTAssertTrue(ShareAction.readRepo.autoSend)
        XCTAssertTrue(ShareAction.makeTodos.autoSend)
        XCTAssertFalse(ShareAction.chat.autoSend)
    }

    func testPromptMergesTemplateAndSharedContent() {
        let payload = SharePayload(kind: .url, url: "https://example.com/a", action: .summarize)
        XCTAssertTrue(payload.prompt.contains("web_search"))
        XCTAssertTrue(payload.prompt.contains("链接：https://example.com/a"))
    }

    func testChatActionPromptIsJustTheContent() {
        let payload = SharePayload(kind: .text, text: "帮我看下这段", action: .chat)
        XCTAssertEqual(payload.prompt, "正文：\n帮我看下这段")
    }

    func testHeadlinePrefersTextThenURL() {
        let text = SharePayload(kind: .text, text: "一段很长的正文内容")
        XCTAssertEqual(text.headline, "一段很长的正文内容")

        let url = SharePayload(kind: .url, url: "https://www.apple.com/x")
        XCTAssertEqual(url.headline, "https://www.apple.com/x")
        XCTAssertEqual(url.detail, "apple.com")
    }

    // MARK: - 无 App Group 的链接兜底

    func testLinkRoundTripCarriesURLAndText() throws {
        let payload = SharePayload(
            kind: .url,
            url: "https://github.com/apple/swift",
            text: "读一下这个仓库",
            action: .readRepo
        )
        let link = SharePayloadLink.link(for: payload)
        XCTAssertTrue(link.absoluteString.hasPrefix("gamemate://share?"))
        XCTAssertTrue(SharePayloadLink.isShareLink(link))

        let restored = try XCTUnwrap(SharePayloadLink.payload(from: link))
        XCTAssertEqual(restored.id, payload.id)
        XCTAssertEqual(restored.url, payload.url)
        XCTAssertEqual(restored.text, payload.text)
        XCTAssertEqual(restored.action, .readRepo)
    }

    func testLinkEncodesChineseAndPlusSignsSafely() throws {
        let payload = SharePayload(kind: .text, text: "a+b & c=d 中文", action: .chat)
        let link = SharePayloadLink.link(for: payload)
        let restored = try XCTUnwrap(SharePayloadLink.payload(from: link))

        // `+` 不能被当成空格，`&` / `=` 不能截断参数
        XCTAssertEqual(restored.text, "a+b & c=d 中文")
    }

    func testLongTextIsClampedWithMarker() throws {
        let long = String(repeating: "字", count: SharePayloadLink.maxTextLength + 200)
        let payload = SharePayload(kind: .text, text: long, action: .chat)
        let link = SharePayloadLink.link(for: payload)
        let restored = try XCTUnwrap(SharePayloadLink.payload(from: link))

        XCTAssertEqual(restored.text?.count, SharePayloadLink.maxTextLength + 1)
        XCTAssertTrue(restored.text?.hasSuffix("…") == true)
    }

    func testLongURLIsClampedToItsOwnLimit() throws {
        let long = "https://example.com/" + String(repeating: "a", count: SharePayloadLink.maxURLLength + 50)
        let payload = SharePayload(kind: .url, url: long)
        let link = SharePayloadLink.link(for: payload)
        let restored = try XCTUnwrap(SharePayloadLink.payload(from: link))

        XCTAssertLessThanOrEqual(restored.url?.count ?? 0, SharePayloadLink.maxURLLength + 1)
    }

    func testClampIsIdempotent() {
        let once = SharePayloadLink.clamp("abcdef", limit: 3)
        XCTAssertEqual(once, "abc…")
        XCTAssertEqual(SharePayloadLink.clamp(once, limit: 3), once)
    }

    func testForeignAndUnknownLinksAreRejected() {
        XCTAssertNil(SharePayloadLink.payload(from: URL(string: "https://example.com/share?id=1")!))
        XCTAssertNil(SharePayloadLink.payload(from: URL(string: "gamemate://today")!))
        XCTAssertNil(SharePayloadLink.payload(from: URL(string: "gamemate://share")!))
        XCTAssertFalse(SharePayloadLink.isShareLink(URL(string: "gamemate://ask")!))
    }

    func testPayloadIDIsReadFromShortLink() {
        let url = URL(string: "gamemate://share?id=6F9619FF-8B86-D011-B42D-00C04FC964FF")!
        XCTAssertEqual(
            SharePayloadLink.payloadID(from: url)?.uuidString,
            "6F9619FF-8B86-D011-B42D-00C04FC964FF"
        )
        XCTAssertNil(SharePayloadLink.payloadID(from: URL(string: "gamemate://share")!))
    }

    // MARK: - 共享收件箱

    func testInboxWithoutContainerNeverCrashesAndReportsUnavailable() {
        let store = ShareInboxStore(containerURL: nil)
        XCTAssertFalse(store.isAvailable)
        XCTAssertFalse(store.save(SharePayload(kind: .text, text: "x")))
        XCTAssertNil(store.load(id: UUID()))
        XCTAssertNil(store.latest())
        XCTAssertNil(store.saveImage(Data([0xFF])))
        XCTAssertNil(store.imageData(for: "images/a.jpg"))
    }

    func testInboxSaveLoadAndConsume() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = ShareInboxStore(containerURL: root)
        let payload = SharePayload(kind: .text, text: "写周报", action: .makeTodos)
        XCTAssertTrue(store.save(payload))
        XCTAssertEqual(store.load(id: payload.id)?.text, "写周报")
        XCTAssertEqual(store.latest()?.id, payload.id)

        // 一条分享只消费一次
        XCTAssertEqual(store.consume(id: payload.id)?.text, "写周报")
        XCTAssertNil(store.load(id: payload.id))
    }

    func testInboxImageRoundTrip() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = ShareInboxStore(containerURL: root)
        let relative = try XCTUnwrap(store.saveImage(Data([0x01, 0x02, 0x03])))
        XCTAssertTrue(relative.hasPrefix("images/"))
        XCTAssertEqual(store.imageData(for: relative), Data([0x01, 0x02, 0x03]))
        // 路径逃逸必须被拒绝
        XCTAssertNil(store.imageData(for: "../../etc/passwd"))
    }

    func testInboxPruneDropsStalePayloads() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let store = ShareInboxStore(containerURL: root)
        let stale = SharePayload(kind: .text, text: "旧的一条", createdAt: Date(timeIntervalSinceNow: -3600))
        XCTAssertTrue(store.save(stale))

        store.prune(olderThan: 60, now: Date())
        XCTAssertNil(store.load(id: stale.id))
    }

    // MARK: - 主 App 侧的处理计划

    func testSharePlanAutoSendsOnlyWhenReady() {
        let payload = SharePayload(kind: .url, url: "https://example.com/a", action: .summarize)

        XCTAssertEqual(
            AssistantViewModel.sharePlan(for: payload, hasKey: true, hasImage: false),
            .autoSend(payload.prompt)
        )
        // 没 Key 就只填进输入框，不把用户的分享丢掉
        XCTAssertEqual(
            AssistantViewModel.sharePlan(for: payload, hasKey: false, hasImage: false),
            .fill(payload.prompt)
        )
        // 带图片时等附件读完再由用户确认
        XCTAssertEqual(
            AssistantViewModel.sharePlan(for: payload, hasKey: true, hasImage: true),
            .fill(payload.prompt)
        )
    }

    func testSharePlanForChatActionNeverAutoSends() {
        let payload = SharePayload(kind: .text, text: "聊聊这段", action: .chat)
        XCTAssertEqual(
            AssistantViewModel.sharePlan(for: payload, hasKey: true, hasImage: false),
            .fill(payload.prompt)
        )
    }

    func testSharePlanIsNothingWhenThereIsNoContent() {
        let empty = SharePayload(kind: .text)
        XCTAssertEqual(
            AssistantViewModel.sharePlan(for: empty, hasKey: true, hasImage: false),
            .nothing
        )
    }
}