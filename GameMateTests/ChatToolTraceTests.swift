import XCTest
@testable import GameMate

/// 过程卡数据层的契约：新字段编解码、旧会话兼容、折叠文案。
final class ChatToolTraceTests: XCTestCase {

    private func trace(_ status: ChatToolTrace.Status = .success) -> ChatToolTrace {
        ChatToolTrace(
            id: "call_1",
            toolName: "github_repo_brief",
            displayTitle: "读取 GitHub README",
            querySummary: "deepseek-ai/DeepSeek-V3",
            status: status,
            durationMs: 1234,
            resultBrief: "12.3k stars"
        )
    }

    func testToolTraceRoundTrips() throws {
        let original = trace()

        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(ChatToolTrace.self, from: data)

        XCTAssertEqual(decoded.id, "call_1")
        XCTAssertEqual(decoded.toolName, "github_repo_brief")
        XCTAssertEqual(decoded.displayTitle, "读取 GitHub README")
        XCTAssertEqual(decoded.querySummary, "deepseek-ai/DeepSeek-V3")
        XCTAssertEqual(decoded.status, .success)
        XCTAssertEqual(decoded.durationMs, 1234)
        XCTAssertEqual(decoded.resultBrief, "12.3k stars")
        XCTAssertEqual(decoded.durationText, "1.2s")
    }

    /// 旧文件 / 半截 JSON 也不能把整条消息读挂
    func testToolTraceDecodesWithMissingFields() throws {
        let json = #"{"toolName":"web_search"}"#
        let decoded = try JSONDecoder().decode(ChatToolTrace.self, from: Data(json.utf8))

        XCTAssertEqual(decoded.toolName, "web_search")
        XCTAssertEqual(decoded.status, .success)
        XCTAssertEqual(decoded.durationMs, 0)
        XCTAssertEqual(decoded.displayTitle, "")
        XCTAssertFalse(decoded.id.isEmpty)
    }

    func testSourceLinkDerivesDomainAndRejectsBrokenURL() {
        let link = ChatSourceLink(
            title: "GitHub",
            url: "https://www.github.com/deepseek-ai/DeepSeek-V3",
            snippet: "开源模型仓库"
        )
        XCTAssertEqual(link.domain, "github.com")
        XCTAssertNotNil(link.link)

        let broken = ChatSourceLink(title: "坏链接", url: "not a url")
        XCTAssertNil(broken.link)
        XCTAssertEqual(broken.domain, "")
    }

    func testSourceLinkRoundTripsWithoutDomainField() throws {
        // 只存了 title + url 的老数据：域名要从 url 里补出来
        let json = #"{"title":"Apple","url":"https://www.apple.com/news"}"#
        let decoded = try JSONDecoder().decode(ChatSourceLink.self, from: Data(json.utf8))

        XCTAssertEqual(decoded.title, "Apple")
        XCTAssertEqual(decoded.domain, "apple.com")
        XCTAssertEqual(decoded.snippet, "")
        XCTAssertNotNil(decoded.link)
    }

    /// 资料库来源（gamemate://knowledge…）也要可点：走站内路由，而不是当坏链接禁用
    func testKnowledgeSourceLinkIsClickableInApp() throws {
        let source = ChatSourceLink(
            title: "资料库 · 《设计稿.pdf》第 4 页",
            url: "gamemate://knowledge?id=doc-123",
            snippet: "着色器缓存要按帧失效"
        )

        XCTAssertTrue(source.isClickable)
        let url = try XCTUnwrap(source.inAppLink)
        XCTAssertEqual(url.scheme, "gamemate")
        XCTAssertEqual(GameMateDeepLink.route(for: url), .knowledge(documentID: "doc-123"))
        XCTAssertNil(source.link, "站内路由不该走浏览器外链通道")
    }

    func testUnknownOrFileLinksStayDisabled() {
        XCTAssertFalse(ChatSourceLink(title: "本地文件", url: "file:///tmp/a.md").isClickable)
        XCTAssertFalse(ChatSourceLink(title: "坏深链", url: "gamemate://not-a-route").isClickable)
        XCTAssertFalse(ChatSourceLink(title: "坏链接", url: "not a url").isClickable)
    }

    func testMessageKeepsProcessDetailAcrossEncoding() throws {
        let message = ChatMessage(
            role: .assistant,
            parts: [.text("正文在这里")],
            toolTraces: [trace()],
            sourceLinks: [
                ChatSourceLink(title: "GitHub", url: "https://github.com/deepseek-ai/DeepSeek-V3", snippet: "仓库")
            ],
            reasoningContent: "  内部思考：先给结论  ",
            reasoningSeconds: 3.2
        )

        let data = try JSONEncoder().encode(message)
        let decoded = try JSONDecoder().decode(ChatMessage.self, from: data)

        XCTAssertEqual(decoded.text, "正文在这里")
        XCTAssertEqual(decoded.toolTraceList.count, 1)
        XCTAssertEqual(decoded.toolTraceList.first?.displayTitle, "读取 GitHub README")
        XCTAssertEqual(decoded.sourceLinkList.count, 1)
        XCTAssertEqual(decoded.sourceLinkList.first?.domain, "github.com")
        XCTAssertEqual(decoded.reasoningContent, "内部思考：先给结论")
        XCTAssertEqual(decoded.reasoningSeconds ?? 0, 3.2, accuracy: 0.001)
        XCTAssertTrue(decoded.hasProcessDetail)
    }

    /// 老会话：只有 text、id、role、date，一条新字段都没有
    func testLegacyMessageWithoutProcessFieldsDecodes() throws {
        let id = UUID().uuidString
        let json = """
        {"id":"\(id)","role":"assistant","date":0,"text":"旧版本的一条回答"}
        """

        let decoded = try JSONDecoder().decode(ChatMessage.self, from: Data(json.utf8))

        XCTAssertEqual(decoded.text, "旧版本的一条回答")
        XCTAssertNil(decoded.toolTraces)
        XCTAssertNil(decoded.sourceLinks)
        XCTAssertNil(decoded.reasoningContent)
        XCTAssertFalse(decoded.hasProcessDetail)
    }

    /// 空数组不该被写成「有过程卡」
    func testEmptyProcessArraysAreDropped() {
        let message = ChatMessage(
            role: .assistant,
            parts: [.text("只是普通回答")],
            toolTraces: [],
            sourceLinks: [],
            reasoningContent: "   "
        )
        XCTAssertNil(message.toolTraces)
        XCTAssertNil(message.sourceLinks)
        XCTAssertNil(message.reasoningContent)
        XCTAssertFalse(message.hasProcessDetail)
    }

    func testCollapsedLineSummarisesToolsSourcesAndReasoning() {
        let line = ChatToolTraceCopy.collapsedLine(
            traces: [trace(), trace()],
            sourceCount: 5,
            reasoningSeconds: 3.2
        )
        XCTAssertEqual(line, "已查 2 项工具 · 5 个来源 · 思考过程 · 3.2s")

        XCTAssertNil(ChatToolTraceCopy.collapsedLine(traces: [], sourceCount: 0, reasoningSeconds: 0))

        let onlyReasoning = ChatToolTraceCopy.collapsedLine(traces: [], sourceCount: 0, reasoningSeconds: 3.2)
        XCTAssertEqual(onlyReasoning, "思考过程 · 3.2s")

        XCTAssertEqual(ChatToolTraceCopy.reasoningLine(seconds: 0), "思考过程")
    }

    func testRunningLineShowsWhatIsHappening() {
        let running = ChatToolTrace(
            toolName: "github_repo_brief",
            displayTitle: "读取 GitHub README",
            status: .running
        )
        XCTAssertEqual(
            ChatToolTraceCopy.runningLine(traces: [running], sourceCount: 5),
            "正在读取 GitHub README · 5 个来源…"
        )
        XCTAssertEqual(ChatToolTraceCopy.runningLine(traces: [], sourceCount: 0), "正在处理…")
    }

    func testStatusLabelsAreReadable() {
        XCTAssertEqual(ChatToolTrace.Status.running.label, "进行中")
        XCTAssertEqual(ChatToolTrace.Status.success.label, "完成")
        XCTAssertEqual(ChatToolTrace.Status.failed.label, "失败")
        XCTAssertEqual(ChatToolTrace.Status.fallback.label, "降级")
        XCTAssertTrue(ChatToolTrace.Status.failed.isFailure)
        XCTAssertTrue(ChatToolTrace.Status.fallback.isFailure)
        XCTAssertFalse(ChatToolTrace.Status.success.isFailure)
    }
}