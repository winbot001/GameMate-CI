import XCTest
@testable import GameMate

/// `KnowledgeBaseStore`：`:memory:` SQLite + FTS5 的建表、入库去重、中英文检索、级联删除与统计。
/// 存储 API 已改为 async（读写离开调用线程），测试也全部走 `await`。
final class KnowledgeBaseStoreTests: XCTestCase {

    private var store: KnowledgeBaseStore!
    private var temporaryDirectories: [URL] = []

    override func setUp() {
        super.setUp()
        store = KnowledgeBaseStore.inMemory()
    }

    override func tearDown() {
        store?.close()
        store = nil
        for directory in temporaryDirectories {
            try? FileManager.default.removeItem(at: directory)
        }
        temporaryDirectories.removeAll()
        super.tearDown()
    }

    private func makeChunks(_ texts: [String], page: Int? = nil) -> [KnowledgeChunk] {
        texts.enumerated().map { index, text in
            KnowledgeChunk(index: index, content: text, pageNumber: page, sectionTitle: nil)
        }
    }

    /// 每个用例独占一个临时目录，绝不碰真实资料库。
    private func temporaryDatabaseURL() -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("knowledge-store-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        temporaryDirectories.append(directory)
        return directory.appendingPathComponent(KnowledgeBaseStore.fileName)
    }

    // MARK: - 建表

    func testInMemoryStoreBootstrapsSchema() async throws {
        let stats = try await store.statistics()
        XCTAssertTrue(stats.isEmpty)
        XCTAssertEqual(stats.documentCount, 0)
        XCTAssertEqual(stats.chunkCount, 0)
        XCTAssertEqual(store.currentSchemaVersion, 1)
        XCTAssertEqual(store.recoveryState, .normal)
    }

    func testEmptyContentIsRejected() async {
        do {
            _ = try await store.insertText("   ", title: "空", kind: .note)
            XCTFail("空内容应该抛错")
        } catch {
            XCTAssertEqual(error as? KnowledgeBaseError, .emptyContent)
        }

        do {
            _ = try await store.insert(
                document: KnowledgeDocument(title: "空", sourceKind: .note),
                chunks: []
            )
            XCTFail("空切片应该抛错")
        } catch {
            XCTAssertEqual(error as? KnowledgeBaseError, .emptyContent)
        }
    }

    // MARK: - 入库

    func testInsertTextCreatesDocumentAndChunks() async throws {
        let outcome = try await store.insertText(
            String(repeating: "这一段正文用来验证入库。", count: 40),
            title: "PDF 测试",
            kind: .pdf
        )
        guard case .inserted(let document) = outcome else {
            return XCTFail("第一次入库应该是 inserted")
        }
        XCTAssertEqual(document.title, "PDF 测试")
        XCTAssertEqual(document.sourceKind, .pdf)
        XCTAssertGreaterThan(document.chunkCount, 0)
        XCTAssertGreaterThan(document.charCount, 0)
        XCTAssertFalse(document.summary.isEmpty)

        let stats = try await store.statistics()
        XCTAssertEqual(stats.documentCount, 1)
        XCTAssertEqual(stats.chunkCount, document.chunkCount)
        XCTAssertEqual(stats.count(for: .pdf), 1)
    }

    func testChunksKeepOrderAndTokens() async throws {
        let document = KnowledgeDocument(title: "分片", sourceKind: .note)
        let chunks = makeChunks(["第一段讲着色器", "第二段讲缓存", "第三段讲回收"])
        _ = try await store.insert(document: document, chunks: chunks)

        let stored = try await store.chunks(documentID: document.id)
        XCTAssertEqual(stored.count, 3)
        XCTAssertEqual(stored.map(\.chunkIndex), [0, 1, 2])
        XCTAssertEqual(stored[0].content, "第一段讲着色器")
        XCTAssertTrue(stored[0].tokens.contains("着色"), "入库时必须写入分词结果")
    }

    func testPageNumberIsStoredAndReadBack() async throws {
        let document = KnowledgeDocument(title: "带页码", sourceKind: .pdf)
        _ = try await store.insert(document: document, chunks: makeChunks(["第 4 页的正文内容"], page: 4))

        let stored = try await store.chunks(documentID: document.id)
        XCTAssertEqual(stored.first?.pageNumber, 4)

        let hits = try await store.search("正文内容")
        XCTAssertEqual(hits.first?.pageNumber, 4)
    }

    func testTagsRoundTrip() async throws {
        _ = try await store.insertText("一条带标签的笔记。", title: "标签", kind: .note, tags: ["游戏", "渲染"])
        let documents = try await store.documents()
        XCTAssertEqual(documents.first?.tags, ["游戏", "渲染"])
    }

    // MARK: - 去重

    func testDuplicateBySourceURLIsRejected() async throws {
        let first = try await store.insertText(
            "第一次收进来的网页正文。",
            title: "网页",
            kind: .web,
            sourceURL: "https://example.com/a"
        )
        XCTAssertTrue(first.isNew)

        let second = try await store.insertText(
            "内容其实一样但标题不同。",
            title: "网页（副本）",
            kind: .web,
            sourceURL: "https://example.com/a"
        )
        XCTAssertFalse(second.isNew)
        let stats = try await store.statistics()
        XCTAssertEqual(stats.documentCount, 1)
        XCTAssertEqual(second.document.id, first.document.id, "去重后应该返回已有的那一份")
    }

    func testDifferentAnswersAndOriginalMayShareAnEvidenceURL() async throws {
        let url = "https://example.org/sea"
        let first = try await store.insertText("回答一，先确定海平线。", title: "一", kind: .chatAnswer, sourceURL: url)
        let other = try await store.insertText("回答二，调整高光和倒影。", title: "二", kind: .chatAnswer, sourceURL: url)
        let article = try await store.insertText("光线研究原文。", title: "原文", kind: .web, sourceURL: url)
        let repeatAnswer = try await store.insertText("回答一，先确定海平线。", title: "重复", kind: .chatAnswer, sourceURL: url)
        XCTAssertTrue(first.isNew && other.isNew && article.isNew)
        XCTAssertFalse(repeatAnswer.isNew)
        XCTAssertEqual(repeatAnswer.document.id, first.document.id)
        XCTAssertEqual(other.document.sourceURL, url)
    }

    func testDuplicateByContentHashIsRejectedWhenNoURL() async throws {
        let text = "同一份内容重复收两次，只应该留一份。"
        let first = try await store.insertText(text, title: "甲", kind: .chatAnswer)
        XCTAssertTrue(first.isNew)
        let second = try await store.insertText(text, title: "乙", kind: .chatAnswer)
        XCTAssertFalse(second.isNew)
        let stats = try await store.statistics()
        XCTAssertEqual(stats.documentCount, 1)
    }

    func testDifferentContentIsNotDuplicated() async throws {
        let first = try await store.insertText("内容 A 完全不同。", title: "A", kind: .note)
        XCTAssertTrue(first.isNew)
        let second = try await store.insertText("内容 B 也完全不同。", title: "B", kind: .note)
        XCTAssertTrue(second.isNew)
        let stats = try await store.statistics()
        XCTAssertEqual(stats.documentCount, 2)
    }

    // MARK: - 检索

    func testChineseShortWordIsFound() async throws {
        _ = try await store.insertText("这里的着色器编译花了两秒。", title: "渲染笔记", kind: .note)
        let hits = try await store.search("着色器")
        XCTAssertFalse(hits.isEmpty, "中文短词必须能召回")
        XCTAssertEqual(hits.first?.docTitle, "渲染笔记")
        XCTAssertTrue(hits.first?.snippet.contains("着色器") == true)
    }

    func testChineseSubstringOfThreeCharactersIsFound() async throws {
        _ = try await store.insertText("他习惯早睡，早上六点起。", title: "作息", kind: .note)
        let hits = try await store.search("早睡")
        XCTAssertFalse(hits.isEmpty)
    }

    func testEnglishRepoNameIsFound() async throws {
        _ = try await store.insertText(
            "推荐 awesome-gamedev 这份游戏开发清单。",
            title: "开源清单",
            kind: .web
        )
        let fullHits = try await store.search("awesome-gamedev")
        XCTAssertFalse(fullHits.isEmpty, "完整仓库名必须命中")
        let partialHits = try await store.search("gamedev")
        XCTAssertFalse(partialHits.isEmpty, "仓库名的一段也要命中")
    }

    func testLimitIsRespected() async throws {
        for index in 0..<8 {
            _ = try await store.insertText("第 \(index) 条讲到着色器的内容。", title: "第\(index)份", kind: .note)
        }
        let hits = try await store.search("着色器", limit: 3)
        XCTAssertEqual(hits.count, 3)
    }

    func testSourceKindFilterNarrowsResults() async throws {
        _ = try await store.insertText("这条是笔记里的着色器说明。", title: "笔记", kind: .note)
        _ = try await store.insertText("这条是 PDF 里的着色器说明。", title: "PDF", kind: .pdf)

        let all = try await store.search("着色器")
        XCTAssertEqual(all.count, 2)

        let onlyPDF = try await store.search("着色器", kinds: [.pdf])
        XCTAssertEqual(onlyPDF.count, 1)
        XCTAssertEqual(onlyPDF.first?.sourceKind, .pdf)
    }

    func testEmptyQueryReturnsNoHits() async throws {
        _ = try await store.insertText("随便一段正文。", title: "无关", kind: .note)
        let empty = try await store.search("")
        XCTAssertTrue(empty.isEmpty)
        let blank = try await store.search("   ")
        XCTAssertTrue(blank.isEmpty)
    }

    func testQueryWithoutAnyIndexableTokenReturnsNothing() async throws {
        _ = try await store.insertText("随便一段正文。", title: "无关", kind: .note)
        let hits = try await store.search("，。！？")
        XCTAssertTrue(hits.isEmpty)
    }

    /// FTS 里没有精确词元时（英文子串不在词边界），检索要降级到 LIKE 仍然召回，
    /// 而不是直接空手而归。
    func testLikeFallbackFindsEnglishSubstring() async throws {
        _ = try await store.insertText("the quick brown fox", title: "英文", kind: .note)

        let hits = try await store.search("uick")
        XCTAssertFalse(hits.isEmpty, "FTS 无精确词元时必须走 LIKE 降级")
        XCTAssertEqual(hits.first?.docTitle, "英文")
    }

    // MARK: - 删除与查询

    func testDeleteRemovesDocumentChunksAndIndex() async throws {
        let text = "这条资料等下要被删掉，删掉之后搜不到着色器了。"
        let outcome = try await store.insertText(text, title: "待删", kind: .note)
        let id = outcome.document.id
        let before = try await store.search("着色器")
        XCTAssertFalse(before.isEmpty)

        let deleted = try await store.delete(documentID: id)
        XCTAssertTrue(deleted)

        let after = try await store.search("着色器")
        XCTAssertTrue(after.isEmpty, "删除后 FTS 索引必须一起清掉")
        let chunks = try await store.chunks(documentID: id)
        XCTAssertTrue(chunks.isEmpty)
        let document = try await store.document(id: id)
        XCTAssertNil(document)
        let stats = try await store.statistics()
        XCTAssertEqual(stats.documentCount, 0)
        XCTAssertEqual(stats.chunkCount, 0)
    }

    func testDeletingUnknownDocumentThrows() async {
        do {
            _ = try await store.delete(documentID: "not-exist")
            XCTFail("删除不存在的文档应该抛错")
        } catch {
            guard let base = error as? KnowledgeBaseError,
                  case .documentNotFound = base else {
                return XCTFail("错误类型不对：\(error)")
            }
        }
    }

    func testDeleteAllClearsEverything() async throws {
        _ = try await store.insertText("第一条。", title: "甲", kind: .note)
        _ = try await store.insertText("第二条。", title: "乙", kind: .pdf)
        try await store.deleteAll()
        let documents = try await store.documents()
        XCTAssertTrue(documents.isEmpty)
        let stats = try await store.statistics()
        XCTAssertEqual(stats.chunkCount, 0)
    }

    func testDocumentsAreSortedNewestFirst() async throws {
        let older = Date(timeIntervalSince1970: 1_700_000_000)
        let newer = Date(timeIntervalSince1970: 1_800_000_000)
        _ = try await store.insertText("旧的一份。", title: "旧", kind: .note, createdAt: older)
        _ = try await store.insertText("新的一份。", title: "新", kind: .note, createdAt: newer)

        let documents = try await store.documents()
        XCTAssertEqual(documents.map(\.title), ["新", "旧"])
        XCTAssertEqual(documents[0].createdAt.timeIntervalSince1970, newer.timeIntervalSince1970, accuracy: 0.01)
    }

    func testStatisticsHeadlineIsHumanReadable() async throws {
        _ = try await store.insertText(String(repeating: "字", count: 500), title: "统计", kind: .note)
        let stats = try await store.statistics()
        XCTAssertTrue(stats.headline.contains("1 份资料"))
        XCTAssertFalse(KnowledgeStatistics().headline.contains("份资料"))
    }

    // MARK: - 损坏恢复 / schema 迁移

    func testCorruptDatabaseIsBackedUpAndRebuilt() async throws {
        let url = temporaryDatabaseURL()
        try Data("这不是一个 SQLite 数据库".utf8).write(to: url)

        let recovered = KnowledgeBaseStore(databaseURL: url)
        defer { recovered.close() }

        guard case .recovered(let backupURL) = recovered.recoveryState else {
            return XCTFail("坏库应该进入 recovered 状态，实际是 \(recovered.recoveryState)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: backupURL.path), "损坏现场必须保留")
        XCTAssertTrue(backupURL.lastPathComponent.contains(".corrupt-"))

        _ = try await recovered.insertText("重建之后写入的资料。", title: "新资料", kind: .note)
        let documents = try await recovered.documents()
        XCTAssertEqual(documents.count, 1)
        XCTAssertEqual(recovered.currentSchemaVersion, 1)

        // 恢复后的库照常可删单条（坏库不再永久锁死）。
        let firstID = try XCTUnwrap(documents.first?.id)
        let deleted = try await recovered.delete(documentID: firstID)
        XCTAssertTrue(deleted)
        let remaining = try await recovered.documents()
        XCTAssertTrue(remaining.isEmpty)
    }

    func testSchemaVersionMigrationIsIdempotent() async throws {
        let url = temporaryDatabaseURL()

        let first = KnowledgeBaseStore(databaseURL: url)
        XCTAssertEqual(first.currentSchemaVersion, 1)
        XCTAssertEqual(first.recoveryState, .normal)
        _ = try await first.insertText("迁移前的资料。", title: "迁移", kind: .note)
        first.close()

        let second = KnowledgeBaseStore(databaseURL: url)
        defer { second.close() }
        XCTAssertEqual(second.currentSchemaVersion, 1, "重复打开不应越迁越乱")
        XCTAssertEqual(second.recoveryState, .normal)

        let documents = try await second.documents()
        XCTAssertEqual(documents.count, 1, "迁移只追加，绝不丢旧数据")
    }

    func testRebuildClearsDocumentsAndKeepsStoreUsable() async throws {
        _ = try await store.insertText("重建前的资料。", title: "旧", kind: .note)
        try await store.rebuild()

        let documents = try await store.documents()
        XCTAssertTrue(documents.isEmpty)
        XCTAssertEqual(store.currentSchemaVersion, 1)
        XCTAssertEqual(store.recoveryState, .normal)

        _ = try await store.insertText("重建后的资料。", title: "新", kind: .note)
        let afterRebuild = try await store.documents()
        XCTAssertEqual(afterRebuild.count, 1)
    }

    func testRebuildRecoversWhenDatabasePathCannotBeOpened() async throws {
        let url = temporaryDatabaseURL()
        // 用同名目录冒充数据库文件：sqlite3_open_v2 会直接失败。
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)

        let broken = KnowledgeBaseStore(databaseURL: url)
        defer { broken.close() }
        guard case .failed = broken.recoveryState else {
            return XCTFail("打不开的库应该是 failed，实际是 \(broken.recoveryState)")
        }

        try await broken.rebuild()
        XCTAssertEqual(broken.recoveryState, .normal)
        _ = try await broken.insertText("重建成功的资料。", title: "重建", kind: .note)
        let documents = try await broken.documents()
        XCTAssertEqual(documents.count, 1)
    }

    // MARK: - 并发

    func testConcurrentReadWriteDoesNotCrash() async throws {
        let concurrentStore = KnowledgeBaseStore.inMemory()
        defer { concurrentStore.close() }

        for index in 0..<12 {
            _ = try await concurrentStore.insertText(
                "初始内容 \(index) 讲着色器。",
                title: "初始\(index)",
                kind: .note
            )
        }

        await withTaskGroup(of: Void.self) { group in
            for index in 0..<12 {
                group.addTask {
                    _ = try? await concurrentStore.search("着色器", limit: 5)
                }
                group.addTask {
                    _ = try? await concurrentStore.insertText(
                        "并发写入 \(index) 讲缓存。",
                        title: "并发\(index)",
                        kind: .note
                    )
                }
                group.addTask {
                    _ = try? await concurrentStore.documents()
                }
            }
        }

        let stats = try await concurrentStore.statistics()
        XCTAssertGreaterThanOrEqual(stats.documentCount, 12)
    }

    /// 大文档入库期间，主线程必须还能跑 heartbeat（证明读写真的离开了调用线程）。
    @MainActor
    func testLargeInsertDoesNotBlockMainThread() async throws {
        let asyncStore = KnowledgeBaseStore.inMemory()
        defer { asyncStore.close() }

        let text = String(repeating: "大文档里的着色器缓存段落。", count: 40_000)
        var beats = 0
        let heartbeat = Task { @MainActor in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 5_000_000)
                beats += 1
            }
        }

        try? await Task.sleep(nanoseconds: 20_000_000)
        let before = beats
        _ = try await asyncStore.insertText(text, title: "大文档", kind: .note)
        let during = beats - before

        heartbeat.cancel()
        XCTAssertGreaterThan(during, 0, "入库期间主线程必须还能跑 heartbeat")
    }

    // MARK: - 文档级容错

    func testTagsJSONHandlesBrokenInput() {
        XCTAssertEqual(KnowledgeBaseStore.encodeTags([]), "[]")
        XCTAssertEqual(KnowledgeBaseStore.encodeTags(["  ", ""]), "[]")
        XCTAssertEqual(KnowledgeBaseStore.decodeTags("not json"), [])
    }

    func testDocumentMetaLineIsReadable() {
        let document = KnowledgeDocument(
            title: "样例",
            sourceKind: .pdf,
            charCount: 3200,
            chunkCount: 8
        )
        XCTAssertEqual(document.metaLine, "PDF · 8 个片段 · 3200 字")
    }

    func testCitationTitleContainsPage() {
        let hit = KnowledgeHit(
            chunkID: "c1",
            docID: "d1",
            docTitle: "xxx.pdf",
            pageNumber: 4,
            snippet: "…",
            score: 1,
            sourceURL: nil,
            createdAt: Date(),
            sourceKind: .pdf
        )
        XCTAssertEqual(hit.citationTitle, "资料库 · 《xxx.pdf》第 4 页")
    }
}
