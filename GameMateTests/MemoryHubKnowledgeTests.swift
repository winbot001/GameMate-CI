import XCTest
@testable import GameMate

/// `MemoryHub` 的知识库门面：委托一致、空库不崩、筛选口径不变、记忆与知识分层。
@MainActor
final class MemoryHubKnowledgeTests: XCTestCase {
    private var urls: [URL] = []
    private var store: KnowledgeBaseStore!
    private var hub: MemoryHub!

    override func setUp() {
        super.setUp()
        AssistantMemory.clear()

        let rules = UserRuleStore(fileURL: tempURL("rules"))
        let loops = OpenLoopStore(fileURL: tempURL("loops"))
        store = KnowledgeBaseStore.inMemory()
        hub = MemoryHub(
            fileURL: tempURL("hub"),
            rules: rules,
            openLoops: loops,
            knowledge: store
        )
    }

    override func tearDown() {
        store.close()
        store = nil
        hub = nil
        AssistantMemory.clear()
        for url in urls {
            try? FileManager.default.removeItem(at: url)
        }
        urls.removeAll()
        super.tearDown()
    }

    private func tempURL(_ name: String) -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(name)_\(UUID().uuidString).json")
        urls.append(url)
        return url
    }

    // MARK: - 委托一致

    func testSearchKnowledgeMatchesDirectStoreQuery() async throws {
        _ = try await store.insertText("这里的着色器缓存命中率是 92%。", title: "渲染", kind: .note)

        let viaHub = await hub.searchKnowledge(query: "着色器", limit: 5)
        let direct = try await store.search("着色器", limit: 5)

        XCTAssertEqual(viaHub.map(\.chunkID), direct.map(\.chunkID))
        XCTAssertEqual(viaHub.map(\.snippet), direct.map(\.snippet))
        XCTAssertEqual(viaHub.first?.docTitle, "渲染")
    }

    // MARK: - 空库 / 空查询

    func testEmptyStoreReturnsEmptyWithoutCrashing() async {
        let hits = await hub.searchKnowledge(query: "着色器")
        XCTAssertTrue(hits.isEmpty)

        let stats = await hub.knowledgeStatistics()
        XCTAssertTrue(stats.isEmpty)
        XCTAssertEqual(stats.documentCount, 0)
    }

    func testBlankQueryReturnsEmpty() async throws {
        _ = try await store.insertText("这里的着色器很慢。", title: "性能", kind: .note)

        let hits = await hub.searchKnowledge(query: "   ")
        XCTAssertTrue(hits.isEmpty, "空白查询不该把整个库倒出来")
    }

    // MARK: - 筛选口径不变

    func testKindFilterStillAppliesThroughHub() async throws {
        _ = try await store.insertText("PDF 里讲着色器缓存。", title: "手册", kind: .pdf)
        _ = try await store.insertText("笔记里也讲着色器。", title: "笔记", kind: .note)

        let pdfHits = await hub.searchKnowledge(query: "着色器", limit: 10, kinds: [.pdf])
        XCTAssertFalse(pdfHits.isEmpty)
        XCTAssertTrue(pdfHits.allSatisfy { $0.sourceKind == .pdf })
    }

    // MARK: - 分层

    func testKnowledgeNeverEntersPromptContext() async throws {
        let marker = "量子猫着色器唯一标记"
        _ = try await store.insertText(marker, title: "资料", kind: .note)

        let context = hub.memoryPromptContext()
        XCTAssertFalse(context.contains(marker), "资料库是按需检索，不该常驻进提示词")
    }

    func testSearchKnowledgeDoesNotMixInMemoryFacts() async {
        _ = hub.remember("用户在写着色器", layer: .profile, source: "test")

        let hits = await hub.searchKnowledge(query: "着色器")
        XCTAssertTrue(hits.isEmpty, "知识库只查资料库，不混入记忆事实")
    }
}