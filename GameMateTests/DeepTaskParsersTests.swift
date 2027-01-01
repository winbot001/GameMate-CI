import XCTest
@testable import GameMate

/// Phase 3.5 · JSON 提取器 / 报告解析 / 中途插话重规划
@MainActor
final class DeepTaskParsersTests: XCTestCase {

    // MARK: - JSON 提取

    func testExtractorPullsObjectOutOfFence() {
        let raw = """
        先说明一下：
        ```json
        {"a": 1, "b": {"c": 2}}
        ```
        完毕。
        """
        let extracted = DeepTaskJSONExtractor.objectString(from: raw)
        XCTAssertEqual(extracted, #"{"a": 1, "b": {"c": 2}}"#)
    }

    func testExtractorReturnsNilForPureProse() {
        XCTAssertNil(DeepTaskJSONExtractor.objectString(from: "这里没有任何 JSON"))
        XCTAssertNil(DeepTaskJSONExtractor.objectString(from: ""))
        XCTAssertNil(DeepTaskJSONExtractor.objectString(from: nil))
    }

    func testExtractorHandlesBraceInsideString() {
        let raw = #"前缀 {"summary": "结果里出现了 } 和 { 也不能提前截断", "steps": []} 后缀"#
        let extracted = DeepTaskJSONExtractor.objectString(from: raw)
        XCTAssertNotNil(extracted)
        XCTAssertTrue(extracted?.hasSuffix("}") ?? false)
        XCTAssertTrue(extracted?.contains("不能提前截断") ?? false)
    }

    func testExtractorHandlesEscapedQuotes() {
        let raw = #"{"summary": "他说 \"好\"，然后走了", "steps": []}"#
        let extracted = DeepTaskJSONExtractor.objectString(from: raw)
        XCTAssertEqual(extracted, raw)
    }

    func testExtractorReturnsNilForUnbalancedObject() {
        XCTAssertNil(DeepTaskJSONExtractor.objectString(from: #"{"a": 1"#))
    }

    // MARK: - 报告解析

    func testReportParserParsesValidDraft() {
        let raw = #"""
        {"title": "对比报告", "executiveSummary": "结论清晰", "comparisonHeaders": ["对象", "价格"],
         "comparisonRows": [["A", "20 美元"]],
         "chartSeries": [{"title": "价格", "unit": "美元", "bars": [{"label": "A", "value": 20}]}],
         "sections": [{"heading": "官方资料", "bullets": ["官方定价 20 美元"]}],
         "actionItems": ["先试官方样例"], "dataGaps": [],
         "sources": [{"title": "官方页", "url": "https://example.com/pricing"}]}
        """#
        let payload = DeepTaskReportParser.parse(raw)
        XCTAssertNotNil(payload)
        XCTAssertEqual(payload?.title, "对比报告")
        XCTAssertEqual(payload?.comparisonRows.count, 1)
        XCTAssertEqual(payload?.chartSeries.first?.bars.first?.value, 20)
        XCTAssertEqual(payload?.validSources.count, 1)
    }

    func testReportParserReturnsNilOnGarbage() {
        XCTAssertNil(DeepTaskReportParser.parse("模型今天不想输出 JSON"))
        XCTAssertNil(DeepTaskReportParser.parse(nil))
        XCTAssertNil(DeepTaskReportParser.parse("{}"), "空对象应该交回兜底，而不是产出空报告")
    }

    func testReportSanitizerDropsInvalidSourcesAndEmptyBars() {
        let payload = deepTaskPayload(
            charts: [
                DeepTaskChartSeries(title: "空图", bars: []),
                DeepTaskChartSeries(title: "有效图", bars: [DeepTaskChartBar(label: "A", value: 1)])
            ],
            sources: [
                ChatSourceLink(title: "好链接", url: "https://example.com/a"),
                ChatSourceLink(title: "坏链接", url: "javascript:alert(1)")
            ]
        )
        let cleaned = DeepTaskReportSanitizer.sanitize(payload)
        XCTAssertEqual(cleaned.chartSeries.count, 1)
        XCTAssertEqual(cleaned.chartSeries.first?.title, "有效图")
        XCTAssertEqual(cleaned.sources.count, 1)
        XCTAssertEqual(cleaned.sources.first?.url, "https://example.com/a")
    }

    func testReportSanitizerFillsFallbackTitle() {
        let payload = deepTaskPayload(title: "   ")
        let cleaned = DeepTaskReportSanitizer.sanitize(payload, fallbackTitle: "兜底标题")
        XCTAssertEqual(cleaned.title, "兜底标题")
    }

    func testReportSanitizerPadsShortRows() {
        let payload = deepTaskPayload(
            headers: ["对象", "价格", "评分"],
            rows: [["A", "20"]]
        )
        let cleaned = DeepTaskReportSanitizer.sanitize(payload)
        XCTAssertEqual(cleaned.comparisonRows.first?.count, 3)
        XCTAssertEqual(cleaned.comparisonRows.first?.last, "—")
    }

    func testReportParserAcceptsNumericChartValuesAsStrings() {
        let raw = #"""
        {"title": "t", "executiveSummary": "s",
         "chartSeries": [{"title": "星数", "unit": "", "bars": [{"label": "A", "value": "8,200"}]}],
         "actionItems": ["做一件事"]}
        """#
        let payload = DeepTaskReportParser.parse(raw)
        XCTAssertEqual(payload?.chartSeries.first?.bars.first?.value, 8200)
    }

    // MARK: - 中途插话重规划

    func testReplanMergeKeepsCompletedStepsAndNotes() {
        let done = deepTaskStep("done", title: "已完成的调研", status: .done)
        let pending = deepTaskStep("p1", title: "待做一", status: .pending)
        let record = deepTaskRecord(
            steps: [done, pending],
            notes: ["done": deepTaskNote(stepID: "done", facts: ["已完成的事实一", "已完成的事实二"])]
        )

        let merged = DeepTaskReplanMerger.merge(
            draft: nil,
            record: record,
            guidance: "把竞品 C 换成 D",
            budget: .standard
        )

        XCTAssertEqual(merged.plan.step(id: "done")?.status, .done)
        XCTAssertEqual(merged.stepResults["done"]?.keyFacts.count, 2)
        XCTAssertFalse(merged.plan.steps.contains { $0.id == "p1" }, "未执行的旧步骤被重排掉")
        XCTAssertTrue(merged.plan.steps.contains { $0.title == "按新指令补充调研" })
        XCTAssertTrue(merged.userGuidance.contains("把竞品 C 换成 D"))
    }

    func testReplanMergeAddsSynthesisWhenModelGivesNone() {
        let record = deepTaskRecord(steps: [deepTaskStep("p1", status: .pending)])
        let merged = DeepTaskReplanMerger.merge(
            draft: nil,
            record: record,
            guidance: "改成对比 D",
            budget: .standard
        )
        let synthesis = merged.plan.steps.filter { $0.toolHint == .synthesis }
        XCTAssertEqual(synthesis.count, 1)
        XCTAssertTrue(synthesis[0].dependsOn.contains { merged.plan.step(id: $0)?.toolHint == .webSearch })
    }

    func testReplanMergeMapsInternalDependencies() {
        let draft = #"""
        {"steps": [
          {"id": "a", "title": "新调研 A", "query": "qa", "toolHint": "webSearch"},
          {"id": "b", "title": "新汇总 B", "query": "qb", "toolHint": "synthesis", "dependsOn": ["a"]}
        ]}
        """#
        let record = deepTaskRecord(steps: [deepTaskStep("p1", status: .pending)])
        let merged = DeepTaskReplanMerger.merge(draft: draft, record: record, guidance: "换方向", budget: .standard)

        guard let first = merged.plan.steps.first(where: { $0.title == "新调研 A" }),
              let second = merged.plan.steps.first(where: { $0.title == "新汇总 B" }) else {
            XCTFail("模型给的两步都应该进计划")
            return
        }
        XCTAssertEqual(second.dependsOn, [first.id], "内部依赖要映射成新 id")
        XCTAssertTrue(first.dependsOn.isEmpty)
    }

    func testReplanMergeRespectsMaxStepsBudget() {
        let budget = DeepTaskBudget(maxSteps: 2)
        let record = deepTaskRecord(
            steps: [
                deepTaskStep("done", status: .done),
                deepTaskStep("p1", status: .pending),
                deepTaskStep("p2", status: .pending)
            ],
            notes: ["done": deepTaskNote(stepID: "done")]
        )
        let merged = DeepTaskReplanMerger.merge(draft: nil, record: record, guidance: "再来一步", budget: budget)
        XCTAssertLessThanOrEqual(merged.plan.steps.count, 2)
        XCTAssertEqual(merged.plan.steps.first?.id, "done", "已完成的步骤永远不会被预算裁掉")
    }

    func testReplanMergeDeduplicatesGuidance() {
        let record = deepTaskRecord(
            steps: [deepTaskStep("p1", status: .pending)],
            guidance: ["把竞品 C 换成 D"]
        )
        let merged = DeepTaskReplanMerger.merge(
            draft: nil,
            record: record,
            guidance: "把竞品 C 换成 D",
            budget: .standard
        )
        XCTAssertEqual(merged.userGuidance.filter { $0 == "把竞品 C 换成 D" }.count, 1)
    }

    func testReplanMergeIgnoresStepsDuplicatingCompletedTitles() {
        let draft = #"""
        {"steps": [{"id": "x", "title": "已完成的调研", "query": "q", "toolHint": "webSearch"}]}
        """#
        let record = deepTaskRecord(
            steps: [deepTaskStep("done", title: "已完成的调研", status: .done)],
            notes: ["done": deepTaskNote(stepID: "done")]
        )
        let merged = DeepTaskReplanMerger.merge(draft: draft, record: record, guidance: "继续", budget: .standard)
        XCTAssertEqual(merged.plan.steps.filter { $0.title == "已完成的调研" }.count, 1)
    }

    func testNormalizedTitleIgnoresPunctuationAndCase() {
        XCTAssertEqual(
            DeepTaskReplanMerger.normalizedTitle("查 GitHub：星数"),
            DeepTaskReplanMerger.normalizedTitle("查 github 星数")
        )
        XCTAssertEqual(DeepTaskReplanMerger.normalizedTitle("A-B_ C"), "ab_c")
    }
}