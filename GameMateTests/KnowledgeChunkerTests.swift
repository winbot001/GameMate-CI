import XCTest
@testable import GameMate

/// `KnowledgeChunker`：段落装箱、60 字重叠、页码保留、超长与空文本边界。
final class KnowledgeChunkerTests: XCTestCase {

    private let options = KnowledgeChunkingOptions(targetLength: 400, overlap: 60, maxParagraphLength: 700)

    // MARK: - 基础

    func testEmptyTextProducesNoChunks() {
        XCTAssertTrue(KnowledgeChunker.chunk("").isEmpty)
        XCTAssertTrue(KnowledgeChunker.chunk("   \n\n  ").isEmpty)
    }

    func testShortTextBecomesSingleChunk() {
        let chunks = KnowledgeChunker.chunk("只有一小段文字。", options: options)
        XCTAssertEqual(chunks.count, 1)
        XCTAssertEqual(chunks[0].index, 0)
        XCTAssertEqual(chunks[0].content, "只有一小段文字。")
        XCTAssertNil(chunks[0].pageNumber)
        XCTAssertNil(chunks[0].sectionTitle)
    }

    func testChunkIndexIsContinuous() {
        let text = (0..<12).map { "第 \($0) 段。" + String(repeating: "填充一句话。", count: 12) }
            .joined(separator: "\n\n")
        let chunks = KnowledgeChunker.chunk(text, options: options)
        XCTAssertGreaterThan(chunks.count, 2)
        XCTAssertEqual(chunks.map(\.index), Array(0..<chunks.count))
    }

    // MARK: - 长度与重叠

    func testEveryChunkStaysWithinTargetPlusOverlap() {
        let text = (0..<20).map { "段落\($0)：" + String(repeating: "这是一句用来填充长度的中文内容。", count: 8) }
            .joined(separator: "\n\n")
        let chunks = KnowledgeChunker.chunk(text, options: options)
        XCTAssertFalse(chunks.isEmpty)
        for chunk in chunks {
            XCTAssertLessThanOrEqual(
                chunk.content.count,
                options.targetLength + options.overlap + 2,
                "切片超长：\(chunk.content.count)"
            )
        }
    }

    func testAdjacentChunksOverlap() {
        let text = (0..<16).map { "段落\($0)：" + String(repeating: "内容用来撑满一个切片。", count: 10) }
            .joined(separator: "\n\n")
        let chunks = KnowledgeChunker.chunk(text, options: options)
        guard chunks.count >= 2 else {
            return XCTFail("样本没有切出多个切片：\(chunks.count)")
        }
        // 重叠必须是「上一片的尾巴」：下一片的开头能在上一片里原样找到
        let head = String(chunks[1].content.prefix(24))
        XCTAssertFalse(head.isEmpty)
        XCTAssertTrue(
            chunks[0].content.contains(head),
            "相邻切片没有沿用上一片结尾的重叠上下文"
        )
    }

    func testNoContentIsLost() {
        let paragraphs = (0..<10).map { "第\($0)段。" + String(repeating: "真实内容。", count: 30) }
        let chunks = KnowledgeChunker.chunk(paragraphs.joined(separator: "\n\n"), options: options)
        let joined = chunks.map(\.content).joined(separator: "\n")
        for paragraph in paragraphs {
            let head = String(paragraph.prefix(24))
            XCTAssertTrue(joined.contains(head), "切片里丢了段落：\(head)")
        }
    }

    func testOptionsAreNormalizedIntoASafeRange() {
        let wild = KnowledgeChunkingOptions(targetLength: 5, overlap: 999, maxParagraphLength: 10)
        let normalized = wild.normalized
        XCTAssertGreaterThanOrEqual(normalized.targetLength, 200)
        XCTAssertLessThanOrEqual(normalized.targetLength, 800)
        XCTAssertLessThanOrEqual(normalized.overlap, normalized.targetLength / 2)
    }

    // MARK: - 超长与边界

    func testVeryLongParagraphIsSplitNotTruncated() {
        let long = String(repeating: "没有标点的超长内容", count: 120)
        let chunks = KnowledgeChunker.chunk(long, options: options)
        XCTAssertGreaterThan(chunks.count, 1)
        let totalChars = chunks.map(\.content.count).reduce(0, +)
        XCTAssertGreaterThanOrEqual(totalChars, long.count, "切片总字数不该少于原文")
    }

    func testLongParagraphSplitsOnSentenceBoundaries() {
        let sentence = "这是一句话。"
        let long = String(repeating: sentence, count: 120)
        let chunks = KnowledgeChunker.chunk(long, options: options)
        XCTAssertGreaterThan(chunks.count, 1)
        // 按句切：每一片都以句号收尾（最后一片也是）
        for chunk in chunks {
            XCTAssertTrue(chunk.content.hasSuffix("。"), "没有按句子边界切：\(chunk.content.suffix(6))")
        }
    }

    func testSentencesHelperKeepsEveryFragment() {
        let sentences = KnowledgeChunker.sentences(from: "第一句。第二句！第三句？")
        XCTAssertEqual(sentences.count, 3)
        XCTAssertEqual(sentences[0], "第一句。")
    }

    // MARK: - 页码

    func testPageNumbersArePreservedAndNeverMixed() {
        let pages: [(pageNumber: Int?, text: String)] = [
            (1, "第一页的内容。" + String(repeating: "填充。", count: 60)),
            (2, "第二页的内容。" + String(repeating: "填充。", count: 60))
        ]
        let chunks = KnowledgeChunker.chunk(pages: pages, options: options)
        XCTAssertFalse(chunks.isEmpty)
        let numbers = Set(chunks.compactMap(\.pageNumber))
        XCTAssertEqual(numbers, [1, 2])
        for chunk in chunks where chunk.content.contains("第一页") {
            XCTAssertEqual(chunk.pageNumber, 1)
        }
    }

    func testTranscriptWithPageMarkersIsParsedBack() {
        let transcript = """
        【第 1 页】
        第一页正文

        【第 2 页】
        第二页正文
        """
        let pages = KnowledgeChunker.pages(fromTranscript: transcript)
        XCTAssertEqual(pages.count, 2)
        XCTAssertEqual(pages[0].pageNumber, 1)
        XCTAssertEqual(pages[1].pageNumber, 2)
        XCTAssertTrue(pages[1].text.contains("第二页正文"))
    }

    func testTranscriptWithoutMarkersFallsBackToSinglePage() {
        let pages = KnowledgeChunker.pages(fromTranscript: "没有任何页码标记的一段正文。")
        XCTAssertEqual(pages.count, 1)
        XCTAssertNil(pages[0].pageNumber)
    }

    func testPageMarkerParserRejectsNonMarkerLines() {
        XCTAssertEqual(KnowledgeChunker.pageNumber(fromMarker: "【第 12 页】"), 12)
        XCTAssertNil(KnowledgeChunker.pageNumber(fromMarker: "第 12 页"))
        XCTAssertNil(KnowledgeChunker.pageNumber(fromMarker: "【第 很多 页】"))
    }

    // MARK: - 小节标题

    func testMarkdownHeadingBecomesSectionTitle() {
        let filler = String(repeating: "这一段用来把切片撑开。", count: 30)
        let text = """
        # 渲染管线
        \(filler)

        ## 缓存
        \(filler)
        """
        let chunks = KnowledgeChunker.chunk(text, options: options)
        XCTAssertGreaterThanOrEqual(chunks.count, 2)
        XCTAssertTrue(chunks.contains { $0.sectionTitle == "渲染管线" })
        XCTAssertTrue(chunks.contains { $0.sectionTitle == "缓存" })
    }

    func testExplicitSectionTitleIsUsedAsBase() {
        let chunks = KnowledgeChunker.chunk("正文没有标题。", sectionTitle: "导入的资料", options: options)
        XCTAssertEqual(chunks.first?.sectionTitle, "导入的资料")
    }
}