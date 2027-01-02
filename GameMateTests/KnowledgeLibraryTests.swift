import XCTest
@testable import GameMate

/// `KnowledgeLibrary`：入库门面的标题规则、去重回报、删除与切片查询。
///
/// 全部用 `:memory:` 库 + `recordReceipt: false`，不碰真实资料库，也不往收据日志里写东西。
@MainActor
final class KnowledgeLibraryTests: XCTestCase {

    private func makeLibrary() -> KnowledgeLibrary {
        KnowledgeLibrary(store: KnowledgeBaseStore.inMemory())
    }

    // MARK: - 标题规则

    func testAnswerTitleUsesFirstLineOfQuestion() {
        let title = KnowledgeLibrary.answerTitle(
            question: "帮我看看这段着色器为什么慢\n顺便说说怎么优化",
            date: Date()
        )
        XCTAssertEqual(title, "帮我看看这段着色器为什么慢")
    }

    func testAnswerTitleFallsBackToDateWhenQuestionIsEmpty() {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let title = KnowledgeLibrary.answerTitle(question: "   \n  ", date: date)
        XCTAssertTrue(title.hasPrefix("鲸的回答 · "))
        XCTAssertGreaterThan(title.count, "鲸的回答".count)
    }

    func testAnswerTitleIsClippedWhenTooLong() {
        let title = KnowledgeLibrary.answerTitle(question: String(repeating: "长", count: 60), date: Date())
        XCTAssertLessThanOrEqual(title.count, 33)
        XCTAssertTrue(title.hasSuffix("…"))
    }

    func testShareTitlePrefersHost() {
        let payload = SharePayload(kind: .url, url: "https://www.apple.com/x", text: "正文")
        XCTAssertEqual(KnowledgeLibrary.shareTitle(payload), "apple.com")
    }

    func testShareTitleUsesTextPreviewForPlainText() {
        let payload = SharePayload(kind: .text, text: "这是一段分享进来的纯文本")
        XCTAssertEqual(KnowledgeLibrary.shareTitle(payload), "这是一段分享进来的纯文本")
    }

    // MARK: - 入库

    func testInsertUpdatesStatisticsAndRevision() async throws {
        let library = makeLibrary()
        // 初始化是异步读盘：先等首屏加载完成，再断言空库。
        await library.reload()
        XCTAssertTrue(library.isEmpty)

        let outcome = await library.insert(
            text: String(repeating: "资料库的一段正文。", count: 30),
            title: "手动导入",
            kind: .file,
            recordReceipt: false
        )
        XCTAssertNotNil(outcome)
        XCTAssertTrue(outcome?.isNew == true)
        XCTAssertEqual(library.documents.count, 1)
        XCTAssertEqual(library.statistics.documentCount, 1)
        XCTAssertGreaterThan(library.revision, 0)
        XCTAssertNil(library.lastError)
    }

    func testDuplicateInsertReportsExisting() async {
        let library = makeLibrary()
        _ = await library.insert(text: "同一份内容。", title: "甲", kind: .note, recordReceipt: false)
        let second = await library.insert(text: "同一份内容。", title: "乙", kind: .note, recordReceipt: false)
        XCTAssertEqual(second?.isNew, false)
        XCTAssertEqual(library.documents.count, 1)
        XCTAssertFalse(second?.receiptSummary.isEmpty ?? true)
    }

    func testEmptyTextIsReportedAsError() async {
        let library = makeLibrary()
        let outcome = await library.insert(text: "   ", title: "空", kind: .note, recordReceipt: false)
        XCTAssertNil(outcome)
        XCTAssertNotNil(library.lastError)
    }

    func testChunksAndDocumentLookup() async {
        let library = makeLibrary()
        guard let outcome = await library.insert(
            text: "第一段。\n\n第二段。",
            title: "查找",
            kind: .note,
            recordReceipt: false
        ) else {
            return XCTFail("入库失败：\(library.lastError ?? "")")
        }
        let found = await library.document(id: outcome.document.id)
        XCTAssertEqual(found?.title, "查找")
        let chunks = await library.chunks(of: outcome.document.id)
        XCTAssertFalse(chunks.isEmpty)
        let missing = await library.document(id: "不存在")
        XCTAssertNil(missing)
    }

    func testRemoveClearsDocument() async {
        let library = makeLibrary()
        guard let outcome = await library.insert(
            text: "要被删掉的一段正文。",
            title: "待删",
            kind: .note,
            recordReceipt: false
        ) else {
            return XCTFail("入库失败")
        }
        let removed = await library.remove(documentID: outcome.document.id)
        XCTAssertTrue(removed)
        XCTAssertTrue(library.isEmpty)
        XCTAssertEqual(library.statistics.documentCount, 0)
    }

    func testRebuildClearsAllDocuments() async {
        let library = makeLibrary()
        _ = await library.insert(text: "重建前的资料。", title: "旧", kind: .note, recordReceipt: false)
        XCTAssertEqual(library.documents.count, 1)

        let rebuilt = await library.rebuild()
        XCTAssertTrue(rebuilt)
        XCTAssertTrue(library.isEmpty)
        XCTAssertEqual(library.statistics.documentCount, 0)
    }

    // 检索已统一收口到 `MemoryHub.searchKnowledge`，见 `MemoryHubKnowledgeTests`。
}