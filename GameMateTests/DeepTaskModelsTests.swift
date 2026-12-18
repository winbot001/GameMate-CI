import XCTest
@testable import GameMate

/// Phase 3.5 · 数据模型与宽容解析（纯逻辑，不联网）
@MainActor
final class DeepTaskModelsTests: XCTestCase {

    private func decodeRecord(_ json: String) throws -> DeepTaskRecord {
        try JSONDecoder().decode(DeepTaskRecord.self, from: Data(json.utf8))
    }

    // MARK: - 计划解析

    func testPlanParsesFromMarkdownFence() {
        let plan = DeepTaskPlanParser.parse(deepTaskPlanJSONWithFence, goal: "对比 RAG", budget: .standard)
        XCTAssertEqual(plan.steps.count, 3)
        XCTAssertEqual(plan.steps.first?.id, "s1")
        XCTAssertEqual(plan.steps.first?.toolHint, .webSearch)
        XCTAssertEqual(plan.steps.last?.toolHint, .synthesis)
        XCTAssertEqual(plan.steps.last?.dependsOn, ["s1", "s2"])
        XCTAssertFalse(plan.summary.isEmpty)
    }

    func testPlanParsesWithProseAroundJSON() {
        let raw = "好的，这是计划：\n{\"summary\":\"两步\",\"steps\":[{\"id\":\"a\",\"title\":\"查资料\",\"query\":\"q\",\"toolHint\":\"webSearch\"}]}\n以上。"
        let plan = DeepTaskPlanParser.parse(raw, goal: "目标", budget: .standard)
        XCTAssertEqual(plan.steps.count, 1)
        XCTAssertEqual(plan.steps.first?.title, "查资料")
    }

    func testPlanParsesBracesAndQuotesInsideStrings() {
        let raw = #"""
        {"summary": "用 {大括号} 和 \"引号\" 也能解析", "steps": [{"id": "a", "title": "查 {官方} 资料", "query": "q", "toolHint": "webSearch", "dependsOn": []}]}
        """#
        let plan = DeepTaskPlanParser.parse(raw, goal: "目标", budget: .standard)
        XCTAssertEqual(plan.steps.count, 1)
        XCTAssertTrue(plan.summary.contains("大括号"))
        XCTAssertTrue(plan.steps[0].title.contains("{官方}"))
    }

    func testInvalidJSONFallsBackToDeterministicPlan() {
        let plan = DeepTaskPlanParser.parse("完全不是 JSON", goal: "对比 RAG", budget: .standard)
        XCTAssertEqual(plan.steps.count, 5)
        XCTAssertEqual(plan.steps.first?.toolHint, .synthesis)
        XCTAssertEqual(plan.steps.last?.toolHint, .synthesis)
        XCTAssertEqual(plan.steps[1].dependsOn, ["step-1"])
        XCTAssertEqual(plan.steps[4].dependsOn, ["step-2", "step-3", "step-4"])
    }

    func testMissingStepsFallBackInsteadOfEmptyPlan() {
        let raw = #"{"summary": "只有摘要"}"#
        let plan = DeepTaskPlanParser.parse(raw, goal: "目标", budget: .standard)
        XCTAssertFalse(plan.steps.isEmpty)
        XCTAssertGreaterThanOrEqual(plan.steps.count, 1)
    }

    // MARK: - normalize

    func testNormalizeCapsToMaxSteps() {
        var plan = DeepTaskPlan(
            summary: "很多步",
            steps: (1...8).map { deepTaskStep("s\($0)") }
        )
        plan.normalize(goal: "目标", maxSteps: 3)
        XCTAssertEqual(plan.steps.count, 3)
        XCTAssertEqual(plan.steps.map(\.id), ["s1", "s2", "s3"])
    }

    func testNormalizeDropsForwardAndSelfDependencies() {
        var plan = DeepTaskPlan(
            summary: "依赖校正",
            steps: [
                deepTaskStep("a", dependsOn: ["b", "a"]),
                deepTaskStep("b", dependsOn: ["a"])
            ]
        )
        plan.normalize(goal: "目标", maxSteps: 12)
        XCTAssertEqual(plan.steps[0].dependsOn, [], "不能依赖后面的步骤，也不能依赖自己")
        XCTAssertEqual(plan.steps[1].dependsOn, ["a"])
    }

    func testNormalizeDeduplicatesIdentifiers() {
        var plan = DeepTaskPlan(
            summary: "重复 id",
            steps: [
                deepTaskStep("dup"),
                deepTaskStep("dup"),
                deepTaskStep("dup")
            ]
        )
        plan.normalize(goal: "目标", maxSteps: 12)
        let ids = plan.steps.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        XCTAssertEqual(ids.count, 3)
    }

    func testNormalizeGeneratesSummaryWhenEmpty() {
        var plan = DeepTaskPlan(summary: "   ", steps: [deepTaskStep("a")])
        plan.normalize(goal: "对比三款框架", maxSteps: 12)
        XCTAssertTrue(plan.summary.contains("对比三款框架"))
    }

    func testNormalizeFallsBackWhenAllStepsUnusable() {
        var plan = DeepTaskPlan(
            summary: "",
            steps: [
                DeepTaskStep(id: "x", title: "  ", query: ""),
                DeepTaskStep(id: "y", title: "", query: "")
            ]
        )
        plan.normalize(goal: "目标", maxSteps: 12)
        XCTAssertFalse(plan.steps.isEmpty)
        XCTAssertEqual(plan.steps.first?.title, "拆解目标与关键问题")
    }

    func testNormalizeUsesTitleWhenQueryMissingAndViceVersa() {
        var plan = DeepTaskPlan(
            summary: "补全",
            steps: [
                DeepTaskStep(id: "a", title: "只有标题", query: ""),
                DeepTaskStep(id: "b", title: "", query: "只有检索词")
            ]
        )
        plan.normalize(goal: "目标", maxSteps: 12)
        XCTAssertEqual(plan.steps[0].query, "只有标题")
        XCTAssertEqual(plan.steps[1].title, "只有检索词")
    }

    // MARK: - 工具映射

    func testToolKindParsesLooseModelStrings() {
        XCTAssertEqual(DeepTaskToolKind.parsed("webSearch"), .webSearch)
        XCTAssertEqual(DeepTaskToolKind.parsed("web_search"), .webSearch)
        XCTAssertEqual(DeepTaskToolKind.parsed("Web-Search"), .webSearch)
        XCTAssertEqual(DeepTaskToolKind.parsed("github_repo"), .githubRepo)
        XCTAssertEqual(DeepTaskToolKind.parsed("GitHub"), .githubRepo)
        XCTAssertEqual(DeepTaskToolKind.parsed("knowledgeBase"), .knowledgeBase)
        XCTAssertEqual(DeepTaskToolKind.parsed("stock"), .stock)
        XCTAssertEqual(DeepTaskToolKind.parsed("discover"), .discover)
        XCTAssertEqual(DeepTaskToolKind.parsed("synthesis"), .synthesis)
        XCTAssertEqual(DeepTaskToolKind.parsed("随便写点什么"), .webSearch)
    }

    func testToolKindResearchFlag() {
        XCTAssertTrue(DeepTaskToolKind.webSearch.isResearch)
        XCTAssertTrue(DeepTaskToolKind.githubRepo.isResearch)
        XCTAssertFalse(DeepTaskToolKind.synthesis.isResearch)
    }

    // MARK: - 状态

    func testStatusHelpers() {
        XCTAssertTrue(DeepTaskStatus.running.isActive)
        XCTAssertTrue(DeepTaskStatus.awaitingApproval.canResume)
        XCTAssertTrue(DeepTaskStatus.paused.canResume)
        XCTAssertFalse(DeepTaskStatus.completed.canResume)
        XCTAssertTrue(DeepTaskStatus.completed.isFinished)
        XCTAssertFalse(DeepTaskStatus.planning.isFinished)
    }

    func testStepStatusTerminal() {
        XCTAssertTrue(DeepTaskStepStatus.done.isTerminal)
        XCTAssertTrue(DeepTaskStepStatus.degraded.isTerminal)
        XCTAssertTrue(DeepTaskStepStatus.skipped.isTerminal)
        XCTAssertFalse(DeepTaskStepStatus.running.isTerminal)
        XCTAssertFalse(DeepTaskStepStatus.retrying.isTerminal)
        XCTAssertFalse(DeepTaskStepStatus.pending.isTerminal)
    }

    // MARK: - Codable 兼容

    func testRecordRoundTripKeepsEverything() throws {
        let record = deepTaskHealthyRecord()
        let data = try JSONEncoder().encode(record)
        let decoded = try JSONDecoder().decode(DeepTaskRecord.self, from: data)
        XCTAssertEqual(decoded.id, record.id)
        XCTAssertEqual(decoded.goal, record.goal)
        XCTAssertEqual(decoded.status, record.status)
        XCTAssertEqual(decoded.plan.steps.count, record.plan.steps.count)
        XCTAssertEqual(decoded.stepResults.count, record.stepResults.count)
        XCTAssertEqual(decoded.budget, record.budget)
    }

    func testRecordDecodesLegacyFileWithMissingFields() throws {
        let record = try decodeRecord(#"{"id": "legacy-1", "goal": "老任务"}"#)
        XCTAssertEqual(record.id, "legacy-1")
        XCTAssertEqual(record.goal, "老任务")
        XCTAssertEqual(record.status, .paused)
        XCTAssertTrue(record.plan.steps.isEmpty)
        XCTAssertEqual(record.budget, .standard)
        XCTAssertNil(record.report)
        XCTAssertNil(record.verification)
    }

    func testRecordDecodesUnknownStatusAsPaused() throws {
        let record = try decodeRecord(#"{"id": "t", "goal": "g", "status": "who-knows"}"#)
        XCTAssertEqual(record.status, .paused)
    }

    func testBudgetClampsOutOfRangeValues() throws {
        let json = #"{"maxSteps": 0, "maxRetriesPerStep": 99, "maxConcurrency": 9, "stepTimeoutSeconds": 0, "maxTotalDurationSeconds": -1}"#
        let budget = try JSONDecoder().decode(DeepTaskBudget.self, from: Data(json.utf8))
        XCTAssertEqual(budget, .standard)
    }

    func testBudgetNormalizeClampsToHardRange() {
        let budget = DeepTaskBudget(
            maxSteps: 999,
            maxRetriesPerStep: 9,
            maxConcurrency: 9,
            stepTimeoutSeconds: 0,
            maxTotalDurationSeconds: 1
        ).normalized()
        XCTAssertEqual(budget.maxSteps, 24)
        XCTAssertEqual(budget.maxRetriesPerStep, 2)
        XCTAssertEqual(budget.maxConcurrency, 4)
        XCTAssertEqual(budget.stepTimeoutSeconds, 5)
        XCTAssertEqual(budget.maxTotalDurationSeconds, 30)
    }

    func testStepNoteDecodesNumericMetrics() throws {
        let json = #"""
        {"stepId": "s1", "title": "查资料", "keyFacts": ["事实一", "事实二"], "metrics": {"星数": 8200, "增长率": 12.5}, "isDegraded": false}
        """#
        let note = try JSONDecoder().decode(DeepTaskStepNote.self, from: Data(json.utf8))
        XCTAssertEqual(note.metrics["星数"], "8200")
        XCTAssertEqual(note.metrics["增长率"], "12.50")
        XCTAssertEqual(note.keyFacts.count, 2)
        XCTAssertFalse(note.isDegraded)
    }

    func testReportPayloadDecodesNumericCellsAndPadsRows() throws {
        let json = #"""
        {"title": "报告", "executiveSummary": "摘要", "comparisonHeaders": ["对象", "星数"],
         "comparisonRows": [["A", 8200], ["B"]],
         "chartSeries": [{"title": "星数", "unit": "星", "bars": [{"label": "A", "value": "8,200"}, {"label": "B", "value": 12000}]}],
         "sections": [{"heading": "官方资料", "bullets": ["结论一"]}],
         "actionItems": ["做一件事"], "dataGaps": ["缺少价格"], "sources": [{"title": "来源", "url": "https://example.com/x"}]}
        """#
        let payload = try JSONDecoder().decode(DeepTaskReportPayload.self, from: Data(json.utf8))
        XCTAssertEqual(payload.comparisonRows[0][1], "8200")
        XCTAssertEqual(payload.comparisonRows[1][1], "—")
        XCTAssertEqual(payload.comparisonRows[1].count, 2)
        XCTAssertEqual(payload.chartSeries.first?.bars.first?.value, 8200)
        XCTAssertEqual(payload.chartSeries.first?.bars.last?.value, 12000)
        XCTAssertEqual(payload.actionItems, ["做一件事"])
        XCTAssertEqual(payload.dataGaps, ["缺少价格"])
        XCTAssertEqual(payload.validSources.count, 1)
    }

    func testReportPayloadToleratesMissingSections() throws {
        let payload = try JSONDecoder().decode(
            DeepTaskReportPayload.self,
            from: Data(#"{"title": "只有标题"}"#.utf8)
        )
        XCTAssertEqual(payload.title, "只有标题")
        XCTAssertTrue(payload.sections.isEmpty)
        XCTAssertTrue(payload.chartSeries.isEmpty)
        XCTAssertFalse(payload.generatedAt.timeIntervalSince1970 < 0)
    }

    func testChartScaleReferenceNeverZero() {
        let series = DeepTaskChartSeries(
            title: "全零",
            bars: [DeepTaskChartBar(label: "A", value: 0), DeepTaskChartBar(label: "B", value: 0)]
        )
        XCTAssertEqual(series.scaleReference, 1)
        let negative = DeepTaskChartSeries(title: "负值", bars: [DeepTaskChartBar(label: "A", value: -8)])
        XCTAssertEqual(negative.scaleReference, 8)
    }

    func testChartBarClampsNonFiniteValues() {
        XCTAssertEqual(DeepTaskChartBar(label: "A", value: Double.nan).value, 0)
        XCTAssertEqual(DeepTaskChartBar(label: "B", value: Double.infinity).value, 0)
    }

    // MARK: - 派生信息

    func testCollectSourcesDeduplicatesAndDropsInvalidLinks() {
        let notes: [String: DeepTaskStepNote] = [
            "s1": deepTaskNote(
                stepID: "s1",
                sources: [
                    ChatSourceLink(title: "一", url: "https://example.com/a"),
                    ChatSourceLink(title: "重复", url: "https://example.com/a"),
                    ChatSourceLink(title: "坏链接", url: "not-a-url")
                ]
            )
        ]
        let record = deepTaskRecord(steps: [deepTaskStep("s1", status: .done)], notes: notes)
        XCTAssertEqual(record.collectSources().count, 1)
        XCTAssertEqual(record.collectSources().first?.url, "https://example.com/a")
    }

    func testUpstreamNotesOnlyIncludeDeclaredDependencies() {
        let steps = [
            deepTaskStep("a", status: .done),
            deepTaskStep("b", status: .done),
            deepTaskStep("c", dependsOn: ["a"], status: .pending)
        ]
        let notes: [String: DeepTaskStepNote] = [
            "a": deepTaskNote(stepID: "a", title: "A"),
            "b": deepTaskNote(stepID: "b", title: "B")
        ]
        let record = deepTaskRecord(steps: steps, notes: notes)
        let upstream = record.upstreamNotes(for: steps[2])
        XCTAssertEqual(upstream.map(\.stepId), ["a"], "没写进 dependsOn 的步骤不能出现在子上下文里")
    }

    func testRecoverInterruptedStepsResetsRunningAndRetryingOnly() {
        var record = deepTaskRecord(steps: [
            deepTaskStep("a", status: .done),
            deepTaskStep("b", status: .running),
            deepTaskStep("c", status: .retrying),
            deepTaskStep("d", status: .degraded),
            deepTaskStep("e", status: .pending)
        ])
        record.recoverInterruptedSteps()
        XCTAssertEqual(record.plan.steps.map(\.status), [.done, .pending, .pending, .degraded, .pending])
    }

    func testIndexEntryDecodesLegacyPayload() throws {
        let entry = try JSONDecoder().decode(
            DeepTaskIndexEntry.self,
            from: Data(#"{"id": "t1", "goal": "老任务"}"#.utf8)
        )
        XCTAssertEqual(entry.id, "t1")
        XCTAssertEqual(entry.status, .paused)
        XCTAssertEqual(entry.stepCount, 0)
        XCTAssertFalse(entry.hasReport)
    }

    func testProgressTextReflectsState() {
        var record = deepTaskRecord(steps: [
            deepTaskStep("a", status: .running),
            deepTaskStep("b", status: .pending)
        ])
        XCTAssertTrue(record.progressText.contains("正在并发调研"))

        record.status = .awaitingApproval
        XCTAssertTrue(record.progressText.contains("计划已就绪"))

        record.status = .completed
        XCTAssertTrue(record.progressText.contains("报告已生成"))

        record.status = .paused
        XCTAssertTrue(record.progressText.contains("已暂停"))
    }

    func testVerificationSummaryLine() {
        let report = DeepTaskVerificationReport(
            passed: true,
            coveredStepCount: 2,
            totalResearchSteps: 3,
            sourceCount: 14
        )
        XCTAssertTrue(report.summaryLine.contains("已覆盖 2/3 个调研步骤"))
        XCTAssertTrue(report.summaryLine.contains("14 个真实来源"))
        XCTAssertTrue(report.summaryLine.contains("自检通过"))
    }
}