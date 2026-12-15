import XCTest
@testable import GameMate

/// `KnowledgeTokenizer`：入库端与查询端共用同一套规则，中文短词与英文仓库名都要能召回。
final class KnowledgeTokenizerTests: XCTestCase {

    // MARK: - 中文

    func testChineseEmitsSingleCharacters() {
        let tokens = KnowledgeTokenizer.tokens(from: "着色器")
        XCTAssertTrue(tokens.contains("着"))
        XCTAssertTrue(tokens.contains("色"))
        XCTAssertTrue(tokens.contains("器"))
    }

    func testChineseEmitsAdjacentBigrams() {
        let tokens = KnowledgeTokenizer.tokens(from: "着色器")
        XCTAssertTrue(tokens.contains("着色"), "缺少双字 bigram：\(tokens)")
        XCTAssertTrue(tokens.contains("色器"), "缺少双字 bigram：\(tokens)")
    }

    func testChineseShortWordIsAlwaysIndexable() {
        // 用户搜「早睡」必须能召回含「早睡」的正文
        let indexed = KnowledgeTokenizer.tokenString(from: "今晚早点睡，明天早起")
        XCTAssertTrue(indexed.contains("早睡"))
        XCTAssertTrue(indexed.contains("早起"))
    }

    func testChineseSentenceDoesNotCrossPunctuationForBigrams() {
        let tokens = KnowledgeTokenizer.tokens(from: "好。坏")
        XCTAssertFalse(tokens.contains("好坏"), "标点两侧不该生成 bigram：\(tokens)")
    }

    func testQueryAndIngestUseTheSameRule() {
        let text = "这段讲的是渲染管线里的着色器缓存"
        let ingest = KnowledgeTokenizer.tokenString(from: text)
        for token in KnowledgeTokenizer.queryTokens("着色器") {
            XCTAssertTrue(ingest.contains(token), "查询词元 \(token) 不在入库词元里")
        }
    }

    // MARK: - 英文与数字

    func testEnglishIsLowercasedWholeWord() {
        let tokens = KnowledgeTokenizer.tokens(from: "Shader Cache")
        XCTAssertTrue(tokens.contains("shader"))
        XCTAssertTrue(tokens.contains("cache"))
        XCTAssertFalse(tokens.contains("Shader"))
    }

    func testNumbersAreKept() {
        let tokens = KnowledgeTokenizer.tokens(from: "价格 199 元，涨了 12%")
        XCTAssertTrue(tokens.contains("199"))
        XCTAssertTrue(tokens.contains("12"))
    }

    func testCompoundRepoNameKeepsPartsAndJoinedForm() {
        let tokens = KnowledgeTokenizer.tokens(from: "awesome-gamedev 这个仓库")
        XCTAssertTrue(tokens.contains("awesome"))
        XCTAssertTrue(tokens.contains("gamedev"))
        XCTAssertTrue(tokens.contains("awesomegamedev"), "缺少连写词元：\(tokens)")
    }

    func testQueryForFullRepoNameHitsCompoundDocument() {
        let document = KnowledgeTokenizer.tokenString(from: "推荐 awesome-gamedev 这份清单")
        let query = KnowledgeTokenizer.queryTokens("awesome-gamedev")
        XCTAssertFalse(query.isEmpty)
        XCTAssertTrue(query.contains { document.contains($0) })
    }

    func testTokensAreDeduplicatedAndStable() {
        let first = KnowledgeTokenizer.tokens(from: "着色 着色 着色")
        let second = KnowledgeTokenizer.tokens(from: "着色 着色 着色")
        XCTAssertEqual(first, second)
        XCTAssertEqual(Set(first).count, first.count, "词元必须去重")
    }

    // MARK: - FTS 查询串

    func testFTSQueryIsQuotedOrExpression() {
        let query = KnowledgeTokenizer.ftsQuery(from: "着色器")
        XCTAssertNotNil(query)
        XCTAssertTrue(query?.contains(" OR ") == true)
        XCTAssertTrue(query?.hasPrefix("\"") == true)
    }

    func testFTSQueryIsNilForPurePunctuation() {
        XCTAssertNil(KnowledgeTokenizer.ftsQuery(from: "，。！？"))
        XCTAssertNil(KnowledgeTokenizer.ftsQuery(from: "   "))
    }

    // MARK: - 摘要与指纹

    func testSnippetIsCenteredOnMatchAndMarked() {
        let content = String(repeating: "前缀无关内容。", count: 20) + "这里的着色器编译花了很久。" + String(repeating: "后缀。", count: 20)
        let snippet = KnowledgeTokenizer.snippet(from: content, query: "着色器", limit: 60)
        XCTAssertTrue(snippet.contains("着色器"))
        XCTAssertTrue(snippet.hasPrefix("…"))
        XCTAssertLessThanOrEqual(snippet.count, 70)
    }

    func testSnippetFallsBackToHeadWhenNothingMatches() {
        let snippet = KnowledgeTokenizer.snippet(from: "只有这一句没有任何关键词", query: "不存在的词", limit: 8)
        XCTAssertFalse(snippet.isEmpty)
    }

    func testSummaryFlattensNewlinesAndLimits() {
        let summary = KnowledgeTokenizer.summary(from: "第一行\n\n第二行\t第三行", limit: 40)
        XCTAssertFalse(summary.contains("\n"))
        XCTAssertLessThanOrEqual(summary.count, 41)
    }

    func testFingerprintIsDeterministicAndDistinct() {
        XCTAssertEqual(
            KnowledgeTokenizer.fingerprint("同一份内容"),
            KnowledgeTokenizer.fingerprint("同一份内容")
        )
        XCTAssertNotEqual(
            KnowledgeTokenizer.fingerprint("同一份内容"),
            KnowledgeTokenizer.fingerprint("另一份内容")
        )
    }

    func testLikeKeywordsPreferLongerTerms() {
        let keywords = KnowledgeTokenizer.likeKeywords(from: "着色器 与 缓存")
        XCTAssertFalse(keywords.isEmpty)
        XCTAssertEqual(keywords.first?.count, keywords.map(\.count).max())
    }
}