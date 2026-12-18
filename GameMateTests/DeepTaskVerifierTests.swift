import XCTest
@testable import GameMate

/// Phase 3.5 · 阶段 4 的代码级硬校验与定向修补
@MainActor
final class DeepTaskVerifierTests: XCTestCase {

    private func report(
        record: DeepTaskRecord,
        payload: DeepTaskReportPayload,
        html: String
    ) -> DeepTaskVerificationReport {
        DeepTaskVerifier.verify(record: record, payload: payload, html: html)
    }

    func testHealthyReportPasses() {
        let record = deepTaskHealthyRecord()
        let payload = DeepTaskReportComposer.baseline(record: record)
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        let verification = report(record: record, payload: payload, html: html)
        XCTAssertTrue(verification.passed, "健康的报告不该被告警：\(verification.issues)")
        XCTAssertEqual(verification.totalResearchSteps, 2)
        XCTAssertEqual(verification.coveredStepCount, 2)
        XCTAssertTrue(verification.issues.isEmpty)
    }

    func testMissingDoctypeIsReported() {
        let record = deepTaskHealthyRecord()
        let payload = DeepTaskReportComposer.baseline(record: record)
        let html = "<html><body><main></main></body></html>"
        let verification = report(record: record, payload: payload, html: html)
        XCTAssertFalse(verification.passed)
        XCTAssertTrue(verification.issues.contains { $0.contains("DOCTYPE") })
    }

    func testUnbalancedTagsAreReported() {
        let record = deepTaskHealthyRecord()
        let payload = DeepTaskReportComposer.baseline(record: record)
        let html = """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head></head><body><main>
        <section><p>没有闭合的段落
        </main></body></html>
        """
        let verification = report(record: record, payload: payload, html: html)
        XCTAssertFalse(verification.passed)
        XCTAssertTrue(verification.issues.contains { $0.contains("未闭合") })
    }

    func testNaNAttributeInsideChartIsReported() {
        let record = deepTaskHealthyRecord()
        let payload = deepTaskPayload(
            sections: [
                DeepTaskReportSection(heading: "官方与权威资料核实", bullets: ["官方文档给出的数据是 12.5 万"]),
                DeepTaskReportSection(heading: "开源与代码侧实据", bullets: ["仓库每周合并 12 个 PR"])
            ]
        )
        let html = DeepTaskHTMLBuilder
            .build(payload: payload, context: deepTaskContext())
            .replacingOccurrences(of: "rx=\"4\"", with: "rx=\"4\" width=\"NaN\"")

        let verification = report(record: record, payload: payload, html: html)
        XCTAssertFalse(verification.passed)
        XCTAssertTrue(verification.issues.contains { $0.contains("图表") || $0.contains("NaN") })
    }

    func testNaNInProseDoesNotFailVerification() {
        let record = deepTaskHealthyRecord()
        let payload = deepTaskPayload(
            sections: [
                DeepTaskReportSection(
                    heading: "官方与权威资料核实",
                    bullets: ["官方文档给出的数据是 12.5 万", "返回 null 时按 NaN 处理"]
                ),
                DeepTaskReportSection(
                    heading: "开源与代码侧实据",
                    bullets: ["仓库每周合并 12 个 PR"]
                )
            ],
            sources: [ChatSourceLink(
                title: "示例来源",
                url: "https://example.com/a",
                snippet: "文档里恰好提到 NaN 与 null 两个词"
            )]
        )
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        let verification = report(record: record, payload: payload, html: html)
        XCTAssertTrue(verification.passed, "正文里的技术词不该被误判成图表损坏：\(verification.issues)")
    }

    func testEmptyChartIsReported() {
        let record = deepTaskHealthyRecord()
        let payload = deepTaskPayload(charts: [
            DeepTaskChartSeries(title: "星数对比", bars: [DeepTaskChartBar(label: "A", value: 1)])
        ])
        let html = """
        <!DOCTYPE html>
        <html lang="zh-CN"><head></head><body><main>
        <section><h2>星数对比</h2><svg class="chart"><title>星数对比</title></svg></section>
        </main></body></html>
        """
        let verification = report(record: record, payload: payload, html: html)
        XCTAssertFalse(verification.passed)
        XCTAssertTrue(verification.issues.contains { $0.contains("空的") || $0.contains("图表") })
    }

    func testInvalidSourceURLIsReported() {
        let record = deepTaskHealthyRecord()
        let payload = deepTaskPayload(sources: [ChatSourceLink(title: "坏链接", url: "javascript:void(0)")])
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        let verification = report(record: record, payload: payload, html: html)
        XCTAssertFalse(verification.passed)
        XCTAssertTrue(verification.issues.contains { $0.contains("不合法") || $0.contains("缺少链接") })
    }

    func testSourceNotClickableIsReported() {
        let record = deepTaskHealthyRecord()
        let payload = deepTaskPayload(sources: [ChatSourceLink(title: "官方页", url: "https://example.com/a")])
        // 故意用不含 href 的 HTML
        let html = """
        <!DOCTYPE html>
        <html lang="zh-CN"><head></head><body><main>
        <section><h2>官方与权威资料核实</h2><ul><li>官方文档给出的数据是 12.5 万</li></ul></section>
        <section><h2>开源与代码侧实据</h2><ul><li>仓库每周合并 12 个 PR</li></ul></section>
        <ol><li>先跑一轮官方样例</li></ol>
        </main></body></html>
        """
        let verification = report(record: record, payload: payload, html: html)
        XCTAssertFalse(verification.passed)
        XCTAssertTrue(verification.issues.contains { $0.contains("可点击直链") })
    }

    func testMissingActionItemsIsReported() {
        let record = deepTaskHealthyRecord()
        let payload = deepTaskPayload(actions: [])
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        let verification = report(record: record, payload: payload, html: html)
        XCTAssertFalse(verification.passed)
        XCTAssertTrue(verification.issues.contains { $0.contains("行动清单") })
    }

    func testUncoveredResearchStepIsReported() {
        let record = deepTaskHealthyRecord()
        // 正文里完全不提两个调研步骤的标题与事实
        let payload = deepTaskPayload(
            sections: [DeepTaskReportSection(heading: "别的结论", bullets: ["完全无关的一段话"])],
            sources: []
        )
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        let verification = report(record: record, payload: payload, html: html)
        XCTAssertFalse(verification.passed)
        XCTAssertTrue(verification.issues.contains { $0.contains("没有出现在报告正文里") })
        XCTAssertLessThan(verification.coveredStepCount, verification.totalResearchSteps)
    }

    func testExternalResourceIsReported() {
        let record = deepTaskHealthyRecord()
        let payload = DeepTaskReportComposer.baseline(record: record)
        var html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        html = html.replacingOccurrences(of: "</head>", with: "<script src=\"x.js\"></script></head>")
        let verification = report(record: record, payload: payload, html: html)
        XCTAssertFalse(verification.passed)
        XCTAssertTrue(verification.issues.contains { $0.contains("外部资源") })
    }

    func testDegradedStepsCountAsCovered() {
        var record = deepTaskHealthyRecord()
        record.plan.steps[0].status = .degraded
        record.stepResults["s1"] = deepTaskNote(stepID: "s1", facts: [], degraded: true, errorNote: "没查到")
        let payload = DeepTaskReportComposer.baseline(record: record)
        let html = DeepTaskHTMLBuilder.build(payload: payload, context: deepTaskContext())
        let verification = report(record: record, payload: payload, html: html)
        XCTAssertTrue(verification.passed, "降级步骤不该被当成「未覆盖」：\(verification.issues)")
        XCTAssertEqual(verification.totalResearchSteps, 1, "只统计非降级的 done 调研步骤")
    }

    func testMergeRepairRecordsFixedIssues() {
        let first = DeepTaskVerificationReport(
            passed: false,
            issues: ["行动清单为空", "图表为空"],
            coveredStepCount: 1,
            totalResearchSteps: 2
        )
        let second = DeepTaskVerificationReport(
            passed: true,
            issues: [],
            coveredStepCount: 2,
            totalResearchSteps: 2
        )
        let merged = DeepTaskVerifier.mergeRepair(first: first, second: second)
        XCTAssertTrue(merged.passed)
        XCTAssertTrue(merged.repaired)
        XCTAssertEqual(merged.fixedIssues.count, 2)
        XCTAssertEqual(merged.coveredStepCount, 2)
    }

    func testMergeRepairKeepsRemainingIssuesWhenNotFixed() {
        let first = DeepTaskVerificationReport(passed: false, issues: ["行动清单为空"])
        let second = DeepTaskVerificationReport(passed: false, issues: ["来源链接格式不合法：x"])
        let merged = DeepTaskVerifier.mergeRepair(first: first, second: second)
        XCTAssertFalse(merged.passed)
        XCTAssertTrue(merged.repaired)
        XCTAssertTrue(merged.fixedIssues.isEmpty)
        XCTAssertEqual(merged.issues, ["来源链接格式不合法：x"])
    }

    func testCountHelper() {
        XCTAssertEqual(DeepTaskVerifier.count("aaa", of: "a"), 3)
        XCTAssertEqual(DeepTaskVerifier.count("abc", of: ""), 0)
        XCTAssertEqual(DeepTaskVerifier.count("", of: "a"), 0)
    }

    func testBlockAndAttributeHelpersDoNotConfuseViewBox() {
        let svg = "<svg viewBox=\"0 0 640 60\"><rect x=\"12\" y=\"7\"></rect></svg>"
        let blocks = DeepTaskVerifier.blocks(in: svg, open: "<svg", close: "</svg>")
        XCTAssertEqual(blocks.count, 1)
        XCTAssertEqual(DeepTaskVerifier.attributeValues(in: svg, attribute: "x"), ["12"])
        XCTAssertEqual(DeepTaskVerifier.attributeValues(in: svg, attribute: "y"), ["7"])
    }
}